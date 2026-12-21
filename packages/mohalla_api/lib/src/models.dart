import 'dart:convert';

/// Where the apps talk to by default.
///
/// Override at build time with
/// `flutter build apk --dart-define=MOHALLA_API_BASE=https://example/api`.
const String kApiBaseUrl = String.fromEnvironment(
  'MOHALLA_API_BASE',
  defaultValue: 'https://restrocontrol.new.tg/mohalla-api',
);

/// The three account types this milestone supports.
enum UserRole {
  shop('shop', 'Mohalla Shop'),
  rider('rider', 'Mohalla Rider'),
  customer('customer', 'Mohalla Customer');

  const UserRole(this.wire, this.appTitle);

  final String wire;
  final String appTitle;
}

class AppUser {
  final int id;
  final String role;
  final String name;
  final String phone;
  final String? shopName;
  final String? address;

  const AppUser({
    required this.id,
    required this.role,
    required this.name,
    required this.phone,
    this.shopName,
    this.address,
  });

  factory AppUser.fromJson(Map<String, dynamic> json) => AppUser(
        id: json['id'] as int,
        role: json['role'] as String,
        name: json['name'] as String,
        phone: json['phone'] as String,
        shopName: json['shop_name'] as String?,
        address: json['address'] as String?,
      );

  String get displayName => shopName ?? name;
}

class Product {
  final int id;
  final String name;
  final int pricePaise;
  final int stock;

  const Product({
    required this.id,
    required this.name,
    required this.pricePaise,
    required this.stock,
  });

  factory Product.fromJson(Map<String, dynamic> json) => Product(
        id: json['id'] as int,
        name: json['name'] as String,
        pricePaise: json['price_paise'] as int,
        stock: (json['stock'] as int?) ?? 0,
      );

  String get priceLabel => '₹${(pricePaise / 100).toStringAsFixed(2)}';
}

class ShopSummary {
  final int id;
  final String shopName;
  final String ownerName;
  final String? address;
  final int productCount;

  const ShopSummary({
    required this.id,
    required this.shopName,
    required this.ownerName,
    required this.productCount,
    this.address,
  });

  factory ShopSummary.fromJson(Map<String, dynamic> json) => ShopSummary(
        id: json['id'] as int,
        shopName: (json['shop_name'] as String?) ?? (json['name'] as String),
        ownerName: json['name'] as String,
        address: json['address'] as String?,
        productCount: (json['product_count'] as int?) ?? 0,
      );
}

class DeliveryOrder {
  final int id;
  final String status;
  final int totalPaise;
  final String shopName;
  final String? shopAddress;
  final String customerName;

  const DeliveryOrder({
    required this.id,
    required this.status,
    required this.totalPaise,
    required this.shopName,
    required this.customerName,
    this.shopAddress,
  });

  factory DeliveryOrder.fromJson(Map<String, dynamic> json) => DeliveryOrder(
        id: json['id'] as int,
        status: json['status'] as String,
        totalPaise: (json['total_paise'] as int?) ?? 0,
        shopName: (json['shop_name'] as String?) ?? 'Shop',
        shopAddress: json['shop_address'] as String?,
        customerName: (json['customer_name'] as String?) ?? 'Customer',
      );

  String get totalLabel => '₹${(totalPaise / 100).toStringAsFixed(2)}';
}
