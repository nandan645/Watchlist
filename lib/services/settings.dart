import 'package:shared_preferences/shared_preferences.dart';

/// Settings for TMDB API configuration.
/// This class provides getters and setters for the API key and URLs.
/// The values are persisted using SharedPreferences, allowing the user
/// to modify the API key at runtime via a Settings screen.
class Settings {
  // Keys for SharedPreferences storage.
  static const _apiKeyPref = 'tmdb_api_key';

  // Default values – used when no custom key has been saved.
  static const String _defaultApiKey = 'a27751dec0837fe77d58d0e3977b2cd9';
  static const String baseUrl = 'https://api.themoviedb.org/3';
  static const String imgBase = 'https://image.tmdb.org/t/p/w500';

  /// Retrieves the current API key. If a custom key has been saved it is returned,
  /// otherwise the default placeholder is used.
  static Future<String> get apiKey async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_apiKeyPref) ?? _defaultApiKey;
  }

  /// Saves a new API key entered by the user. If the key is empty, removes it to fallback to default.
  static Future<void> setApiKey(String newKey) async {
    final prefs = await SharedPreferences.getInstance();
    if (newKey.trim().isEmpty) {
      await prefs.remove(_apiKeyPref);
    } else {
      await prefs.setString(_apiKeyPref, newKey.trim());
    }
  }
}
