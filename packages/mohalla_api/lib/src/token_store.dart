import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the session token between app launches.
///
/// This is plain app-private storage, not encrypted storage: anyone with root
/// access to the phone can read it. Milestone 1 accepts that; a later milestone
/// should move it to the platform keystore.
class TokenStore {
  static const String _key = 'mohalla.token';

  Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_key);
    if (value == null || value.isEmpty) {
      return null;
    }
    return value;
  }

  Future<void> write(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, token);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
