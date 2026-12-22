# Mohalla

A hyperlocal marketplace, built as three Android apps on one backend.

| App | Who uses it | What milestone 1 shows |
| --- | --- | --- |
| **Mohalla Shop** (`apps/shop`) | a shopkeeper | their own item list, read from the backend; they can add items |
| **Mohalla Rider** (`apps/rider`) | a delivery partner | the delivery list, read from the backend (empty until orders exist) |
| **Mohalla Customer** (`apps/customer`) | a buyer | the shops registered in the app, and each shop's items |

All three apps register and sign in against the same backend with a phone
number and password. Each role sees only its own home screen.

This is **milestone 1**: accounts, sign-in and the three home screens. It is not
a working marketplace yet, and the README says plainly what is missing at the
bottom.

## How it is put together

```
backend/            the API: Python 3 standard library + SQLite, no dependencies
packages/mohalla_api/   shared Dart package: API client, models, theme and screens
apps/shop/          three thin Flutter apps, one line of Dart each plus pubspec
apps/rider/
apps/customer/
.github/workflows/build.yml   runs the backend tests and builds the three APKs
```

The three apps share one set of screens from `packages/mohalla_api`, so they
differ only in the role they sign in as. That keeps milestone 1 small and means
the three apps cannot drift apart.

### Backend

- Python 3.12 standard library only (`http.server` + `sqlite3`), so it runs on
  the existing Oracle VM with nothing to install.
- One SQLite database file, separate from every other project on that server.
- Passwords: PBKDF2-HMAC-SHA256, 200,000 iterations, per-user random salt.
- Sessions: random 32-byte bearer tokens; the database stores only the SHA-256
  of each token, so a database leak does not hand out working sessions.
- Tokens expire after 30 days.
- Rate limiting per IP on sign-in and registration, and a hard cap of 500
  accounts on this demo build so a public endpoint cannot fill the disk.

Endpoints:

| Method | Path | Who | Purpose |
| --- | --- | --- | --- |
| GET | `/api/health` | anyone | service status |
| POST | `/api/auth/register` | anyone | create a shop, rider or customer account |
| POST | `/api/auth/login` | anyone | sign in, returns a token |
| POST | `/api/auth/logout` | signed in | drop the token |
| GET | `/api/me` | signed in | the signed-in account |
| GET | `/api/shop/products` | shop | that shop's items |
| POST | `/api/shop/products` | shop | add an item |
| GET | `/api/shops` | customer | every registered shop, with item counts |
| GET | `/api/catalog?shop_id=` | customer | one shop's items |
| GET | `/api/orders` | rider | deliveries waiting |

### Where it is hosted

Milestone 1 runs on the existing Oracle VM as a container with its own
database, answering on its own hostname, `mohalla.cc.cd`. The domain is a free
subdomain, the certificate is Let's Encrypt, and the API is not served from any
other project's domain. Build and deploy steps: `backend/deploy.md`.

### Running the backend locally

```bash
cd backend
MOHALLA_DB=/tmp/mohalla.db MOHALLA_PORT=8098 python3 app.py
# then
curl -s localhost:8098/api/health
```

Tests (27 of them, standard library only):

```bash
python3 -m unittest discover -s backend/tests -v
```

### Building the apps

The APKs are built by GitHub Actions on every push to `main` and attached to a
release, so nobody needs an Android SDK on their own machine. To build one by
hand:

```bash
cd apps/shop
flutter pub get
flutter build apk --release
```

The apps talk to `https://mohalla.cc.cd` by default. Point
them somewhere else at build time:

```bash
flutter build apk --release --dart-define=MOHALLA_API_BASE=http://10.0.2.2:8098
```

## What works end to end

- Registering a shop, a rider and a customer account against the live backend.
- Signing in with the same phone number and password afterwards; the session
  survives closing the app.
- The shop app lists that shop's own items, and adding an item shows up on the
  next refresh.
- The customer app lists every registered shop with its item count, and opens
  one shop's items.
- The rider app reads the delivery list; there are no orders yet, so it shows
  an empty state.
- Signing out, and a rejected or expired session falling back to the sign-in
  screen.

## What is not built yet

- Placing an order. There is no order table writing yet, so the rider's list
  stays empty. That is milestone 2.
- Nothing else exists for riders or shops beyond the lists above: no delivery
  acceptance, no status updates, no payments, no maps, no addresses or
  distances, no photos, no search.
- The session token sits in ordinary app storage, not the Android keystore.
- The APKs are debug-signed sideload builds, not Play Store releases.
- The backend is a small single-file service with SQLite: fine for a demo with
  a handful of test accounts, not sized for real traffic.
- No password reset, no phone verification (any number can be typed in).

## Licence

MIT. See `LICENSE`.
