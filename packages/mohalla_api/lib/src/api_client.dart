import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';

/// An error the backend returned, or a network failure worth showing the user.
class ApiException implements Exception {
  final int status;
  final String code;
  final String message;

  const ApiException(this.status, this.code, this.message);

  bool get isNetworkError => status == 0;

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({String? baseUrl, http.Client? client})
      : baseUrl = baseUrl ?? kApiBaseUrl,
        _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;
  String? _token;

  bool get isSignedIn => _token != null;

  void setToken(String? token) => _token = token;

  Map<String, String> get _headers {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    return headers;
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    http.Response response;
    try {
      if (method == 'GET') {
        response = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 20));
      } else {
        response = await _client
            .post(uri, headers: _headers, body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 20));
      }
    } on TimeoutException {
      throw const ApiException(0, 'timeout', 'The server did not answer. Check your internet and try again.');
    } on SocketException {
      throw const ApiException(0, 'offline', 'No internet connection. Check your network and try again.');
    } on http.ClientException {
      throw const ApiException(0, 'offline', 'Could not reach the server. Check your internet and try again.');
    }

    Map<String, dynamic> decoded = <String, dynamic>{};
    if (response.body.isNotEmpty) {
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map<String, dynamic>) {
          decoded = parsed;
        }
      } on FormatException {
        throw ApiException(response.statusCode, 'bad_response', 'The server sent something unexpected.');
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return decoded;
    }
    throw ApiException(
      response.statusCode,
      (decoded['error'] as String?) ?? 'error',
      (decoded['message'] as String?) ?? 'Something went wrong (${response.statusCode}).',
    );
  }

  Future<AuthResult> register({
    required UserRole role,
    required String name,
    required String phone,
    required String password,
    String? shopName,
    String? address,
  }) async {
    final data = await _send('POST', '/api/auth/register', body: {
      'role': role.wire,
      'name': name,
      'phone': phone,
      'password': password,
      if (shopName != null && shopName.isNotEmpty) 'shop_name': shopName,
      if (address != null && address.isNotEmpty) 'address': address,
    });
    return AuthResult.fromJson(data);
  }

  Future<AuthResult> login({required String phone, required String password}) async {
    final data = await _send('POST', '/api/auth/login', body: {
      'phone': phone,
      'password': password,
    });
    return AuthResult.fromJson(data);
  }

  Future<AppUser> me() async {
    final data = await _send('GET', '/api/me');
    return AppUser.fromJson(data['user'] as Map<String, dynamic>);
  }

  Future<void> logout() async {
    await _send('POST', '/api/auth/logout');
    _token = null;
  }

  Future<List<Product>> shopProducts() async {
    final data = await _send('GET', '/api/shop/products');
    return (data['products'] as List<dynamic>)
        .map((item) => Product.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<Product> addProduct({
    required String name,
    required int pricePaise,
    required int stock,
  }) async {
    final data = await _send('POST', '/api/shop/products', body: {
      'name': name,
      'price_paise': pricePaise,
      'stock': stock,
    });
    return Product.fromJson(data['product'] as Map<String, dynamic>);
  }

  Future<List<ShopSummary>> shops() async {
    final data = await _send('GET', '/api/shops');
    return (data['shops'] as List<dynamic>)
        .map((item) => ShopSummary.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<List<Product>> catalog(int shopId) async {
    final data = await _send('GET', '/api/catalog?shop_id=$shopId');
    return (data['products'] as List<dynamic>)
        .map((item) => Product.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<List<DeliveryOrder>> deliveries() async {
    final data = await _send('GET', '/api/orders');
    return (data['orders'] as List<dynamic>)
        .map((item) => DeliveryOrder.fromJson(item as Map<String, dynamic>))
        .toList();
  }
}

class AuthResult {
  final String token;
  final AppUser user;

  const AuthResult({required this.token, required this.user});

  factory AuthResult.fromJson(Map<String, dynamic> json) => AuthResult(
        token: json['token'] as String,
        user: AppUser.fromJson(json['user'] as Map<String, dynamic>),
      );
}
