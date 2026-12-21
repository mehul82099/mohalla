"""Tests for the Mohalla API (standard library unittest, no extra packages).

Run:  python3 -m unittest discover -s backend/tests -v
"""

import json
import os
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import app  # noqa: E402


class ApiTestCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmpdir = tempfile.TemporaryDirectory()
        app.DB_PATH = os.path.join(cls.tmpdir.name, "test.db")
        app.init_db()
        cls.server = app.make_server(host="127.0.0.1", port=0)
        cls.port = cls.server.server_address[1]
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = "http://127.0.0.1:%d" % cls.port

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.tmpdir.cleanup()

    # -- helpers ---------------------------------------------------------
    def call(self, method, path, body=None, token=None):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, method=method)
        if data:
            req.add_header("Content-Type", "application/json")
        if token:
            req.add_header("Authorization", "Bearer " + token)
        try:
            with urllib.request.urlopen(req, timeout=10) as resp:
                return resp.status, json.loads(resp.read().decode())
        except urllib.error.HTTPError as err:
            raw = err.read().decode()
            return err.code, json.loads(raw) if raw else {}

    def register(self, role, phone, name="Test User", password="password123", **extra):
        body = {"role": role, "name": name, "phone": phone, "password": password}
        body.update(extra)
        return self.call("POST", "/api/auth/register", body)

    def login(self, phone, password="password123"):
        return self.call("POST", "/api/auth/login", {"phone": phone, "password": password})

    # -- health ----------------------------------------------------------
    def test_health(self):
        status, body = self.call("GET", "/api/health")
        self.assertEqual(status, 200)
        self.assertTrue(body["ok"])
        self.assertEqual(body["service"], "mohalla-api")

    def test_unknown_endpoint_is_json_404(self):
        status, body = self.call("GET", "/api/nope")
        self.assertEqual(status, 404)
        self.assertEqual(body["error"], "not_found")

    def test_wrong_method(self):
        status, body = self.call("GET", "/api/auth/login")
        self.assertEqual(status, 405)
        self.assertEqual(body["error"], "method_not_allowed")

    # -- register + login for all three roles ----------------------------
    def test_register_and_login_shop(self):
        status, body = self.register("shop", "9000000001", name="Ravi Kirana", shop_name="Ravi Kirana Store")
        self.assertEqual(status, 201, body)
        self.assertTrue(body["token"])
        self.assertEqual(body["user"]["role"], "shop")
        self.assertEqual(body["user"]["shop_name"], "Ravi Kirana Store")
        self.assertNotIn("password_hash", body["user"])

        status, body = self.login("9000000001")
        self.assertEqual(status, 200, body)
        self.assertTrue(body["token"])
        self.assertEqual(body["user"]["phone"], "9000000001")

    def test_register_and_login_rider(self):
        status, body = self.register("rider", "9000000002", name="Amit Rider")
        self.assertEqual(status, 201, body)
        self.assertEqual(body["user"]["role"], "rider")
        status, body = self.login("9000000002")
        self.assertEqual(status, 200, body)

    def test_register_and_login_customer(self):
        status, body = self.register("customer", "9000000003", name="Neha Customer")
        self.assertEqual(status, 201, body)
        self.assertEqual(body["user"]["role"], "customer")
        status, body = self.login("9000000003")
        self.assertEqual(status, 200, body)

    def test_duplicate_phone_rejected(self):
        self.assertEqual(self.register("customer", "9000000010")[0], 201)
        status, body = self.register("shop", "9000000010", shop_name="Dup Store")
        self.assertEqual(status, 409)
        self.assertEqual(body["error"], "phone_taken")

    def test_bad_role_rejected(self):
        status, body = self.register("admin", "9000000011")
        self.assertEqual(status, 400)
        self.assertEqual(body["error"], "invalid_role")

    def test_short_password_rejected(self):
        status, body = self.register("customer", "9000000012", password="short")
        self.assertEqual(status, 400)
        self.assertEqual(body["error"], "invalid_password")

    def test_bad_phone_rejected(self):
        status, body = self.register("customer", "12ab")
        self.assertEqual(status, 400)
        self.assertEqual(body["error"], "invalid_phone")

    def test_shop_without_shop_name_rejected(self):
        status, body = self.register("shop", "9000000013")
        self.assertEqual(status, 400)
        self.assertEqual(body["error"], "missing_field")

    def test_wrong_password_rejected(self):
        self.register("customer", "9000000014")
        status, body = self.login("9000000014", password="wrongpassword")
        self.assertEqual(status, 401)
        self.assertEqual(body["error"], "bad_credentials")

    def test_unknown_phone_rejected(self):
        status, body = self.login("9111111111")
        self.assertEqual(status, 401)

    # -- tokens ----------------------------------------------------------
    def test_me_requires_token(self):
        status, body = self.call("GET", "/api/me")
        self.assertEqual(status, 401)
        self.assertEqual(body["error"], "missing_token")

    def test_me_rejects_garbage_token(self):
        status, body = self.call("GET", "/api/me", token="not-a-real-token")
        self.assertEqual(status, 401)
        self.assertEqual(body["error"], "invalid_token")

    def test_me_returns_the_signed_in_user(self):
        _, reg = self.register("rider", "9000000020", name="Suresh")
        status, body = self.call("GET", "/api/me", token=reg["token"])
        self.assertEqual(status, 200)
        self.assertEqual(body["user"]["id"], reg["user"]["id"])

    def test_logout_invalidates_token(self):
        _, reg = self.register("customer", "9000000021")
        status, _ = self.call("POST", "/api/auth/logout", {}, token=reg["token"])
        self.assertEqual(status, 200)
        status, _ = self.call("GET", "/api/me", token=reg["token"])
        self.assertEqual(status, 401)

    # -- home screens ----------------------------------------------------
    def test_shop_home_products_start_empty_then_add(self):
        _, reg = self.register("shop", "9000000030", name="Shop Owner", shop_name="Sharma Mobile")
        token = reg["token"]

        status, body = self.call("GET", "/api/shop/products", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(body["products"], [])

        status, body = self.call(
            "POST", "/api/shop/products",
            {"name": "USB-C cable", "price_paise": 14900, "stock": 12},
            token=token,
        )
        self.assertEqual(status, 201, body)
        self.assertEqual(body["product"]["name"], "USB-C cable")
        self.assertEqual(body["product"]["price_paise"], 14900)

        status, body = self.call("GET", "/api/shop/products", token=token)
        self.assertEqual(len(body["products"]), 1)

    def test_shop_product_validation(self):
        _, reg = self.register("shop", "9000000031", shop_name="Validation Store")
        token = reg["token"]
        status, body = self.call("POST", "/api/shop/products", {"name": "x", "price_paise": -5}, token=token)
        self.assertEqual(status, 400)
        self.assertEqual(body["error"], "invalid_price")
        status, body = self.call("POST", "/api/shop/products", {"name": "", "price_paise": 100}, token=token)
        self.assertEqual(status, 400)

    def test_shop_products_are_scoped_to_the_shop(self):
        _, a = self.register("shop", "9000000032", shop_name="Shop A")
        _, b = self.register("shop", "9000000033", shop_name="Shop B")
        self.call("POST", "/api/shop/products", {"name": "A item", "price_paise": 100}, token=a["token"])
        status, body = self.call("GET", "/api/shop/products", token=b["token"])
        self.assertEqual(status, 200)
        self.assertEqual(body["products"], [])

    def test_customer_home_lists_registered_shops(self):
        _, shop = self.register("shop", "9000000040", name="Owner", shop_name="Jio Point Mohalla")
        self.call("POST", "/api/shop/products", {"name": "SIM pack", "price_paise": 4999}, token=shop["token"])
        _, customer = self.register("customer", "9000000041", name="Buyer")

        status, body = self.call("GET", "/api/shops", token=customer["token"])
        self.assertEqual(status, 200)
        names = [s["shop_name"] for s in body["shops"]]
        self.assertIn("Jio Point Mohalla", names)
        entry = [s for s in body["shops"] if s["shop_name"] == "Jio Point Mohalla"][0]
        self.assertEqual(entry["product_count"], 1)

    def test_customer_can_open_one_shop_catalog(self):
        _, shop = self.register("shop", "9000000042", shop_name="Catalog Store")
        self.call("POST", "/api/shop/products", {"name": "Charger", "price_paise": 29900}, token=shop["token"])
        _, customer = self.register("customer", "9000000043")
        status, body = self.call("GET", "/api/catalog?shop_id=%d" % shop["user"]["id"], token=customer["token"])
        self.assertEqual(status, 200)
        self.assertEqual(body["shop"]["shop_name"], "Catalog Store")
        self.assertEqual(len(body["products"]), 1)

    def test_catalog_unknown_shop(self):
        _, customer = self.register("customer", "9000000044")
        status, body = self.call("GET", "/api/catalog?shop_id=999999", token=customer["token"])
        self.assertEqual(status, 404)

    def test_rider_home_delivery_list(self):
        _, rider = self.register("rider", "9000000050", name="Rider One")
        status, body = self.call("GET", "/api/orders", token=rider["token"])
        self.assertEqual(status, 200)
        self.assertEqual(body["orders"], [])

    # -- role separation -------------------------------------------------
    def test_customer_cannot_read_shop_products_endpoint(self):
        _, customer = self.register("customer", "9000000060")
        status, body = self.call("GET", "/api/shop/products", token=customer["token"])
        self.assertEqual(status, 403)
        self.assertEqual(body["error"], "wrong_role")

    def test_shop_cannot_read_rider_orders(self):
        _, shop = self.register("shop", "9000000061", shop_name="Role Store")
        status, body = self.call("GET", "/api/orders", token=shop["token"])
        self.assertEqual(status, 403)

    def test_rider_cannot_list_shops(self):
        _, rider = self.register("rider", "9000000062")
        status, body = self.call("GET", "/api/shops", token=rider["token"])
        self.assertEqual(status, 403)


if __name__ == "__main__":
    unittest.main()
