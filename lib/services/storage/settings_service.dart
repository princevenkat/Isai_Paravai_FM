import 'package:shared_preferences/shared_preferences.dart';

enum AppLanguage { tamil, english }

class SettingsService {
  static const String _languageKey = 'app_user_language';
  static const String _notificationsKey = 'app_notifications_enabled';
  static const String _streamQualityKey = 'app_stream_quality';

  final SharedPreferences _prefs;

  SettingsService(this._prefs);

  static Future<SettingsService> init() async {
    final prefs = await SharedPreferences.getInstance();
    return SettingsService(prefs);
  }

  AppLanguage getLanguage() {
    final langStr = _prefs.getString(_languageKey) ?? 'tamil';
    return langStr == 'english' ? AppLanguage.english : AppLanguage.tamil;
  }

  Future<void> setLanguage(AppLanguage language) async {
    await _prefs.setString(
      _languageKey,
      language == AppLanguage.english ? 'english' : 'tamil',
    );
  }

  bool getNotificationsEnabled() {
    return _prefs.getBool(_notificationsKey) ?? true;
  }

  Future<void> setNotificationsEnabled(bool enabled) async {
    await _prefs.setBool(_notificationsKey, enabled);
  }

  String getStreamQuality() {
    return _prefs.getString(_streamQualityKey) ?? 'High (128 kbps)';
  }

  Future<void> setStreamQuality(String quality) async {
    await _prefs.setString(_streamQualityKey, quality);
  }
}
