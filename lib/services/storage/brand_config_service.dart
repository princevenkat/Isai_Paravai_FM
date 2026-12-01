import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/api_config.dart';
import '../../data/models/category_model.dart';

class BrandConfigService extends ChangeNotifier {
  static const String _cacheKey = 'reseller_brand_config_cache_v1';
  static BrandConfigService? _instance;
  static BrandConfigService get instance => _instance ??= BrandConfigService._();

  BrandConfigService._();

  Timer? _syncTimer;
  bool _isSyncing = false;

  // Active Dynamic Branding (Defaults match bundled identity)
  String appName = 'Isai Paravai FM';
  String appSubtitle = 'Tamil Radio';
  String appTagline = 'உங்கள் இசை... உங்கள் வானொலி';
  String appTaglineEn = 'Your Music... Your Radio';
  String author = 'Isai Paravai Media Group';
  String logoUrl = '';
  String launcherIconUrl = '';
  String announcement = '';
  String supportEmail = 'support@tamilradioisai.com';
  String websiteUrl = 'https://tamilradioisai.com';
  String version = '1.0.0';

  // Active Dynamic Theme Colors
  Color midnightPurple = const Color(0xFF18002F);
  Color cardBackground = const Color(0xFF2A084E);
  Color deepViolet = const Color(0xFF4B087A);
  Color electricMagenta = const Color(0xFFE6007E);
  Color sunsetOrange = const Color(0xFFFF5A24);
  Color brightGold = const Color(0xFFFFD21F);
  Color white = const Color(0xFFFFFFFF);
  Color textSecondary = const Color(0xFFD8CBEB);

  // Admin-Controlled Home Screen Sections Layout & Visibility
  List<HomeSectionConfig> homeSections = [];

  bool isSectionVisible(String sectionId) {
    if (homeSections.isEmpty) return true;
    final norm = sectionId.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');
    for (final s in homeSections) {
      if (s.id.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_') == norm) {
        return s.isVisible;
      }
    }
    return true;
  }

  int getSectionOrder(String sectionId, {int fallback = 500}) {
    if (homeSections.isEmpty) return fallback;
    final norm = sectionId.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');
    for (final s in homeSections) {
      if (s.id.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_') == norm) {
        return s.displayOrder;
      }
    }
    return fallback;
  }

  String get appFullName => '$appName - $appSubtitle';

  Future<void> init() async {
    // 1. Load cached branding immediately for instant cold start
    await _loadFromCache();

    // 2. Fetch latest remote config from MySQL backend
    await fetchRemoteConfig();

    // 3. Start instant real-time live sync
    startLiveSync();
  }

  void startLiveSync() {
    _syncTimer?.cancel();
    // Background polling every 2.5 seconds ensures reliable updates
    _syncTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      fetchRemoteConfig();
    });

    _listenToSse();
  }

  void _listenToSse() async {
    try {
      final uri = Uri.parse(ApiConfig.realtimeUrl);
      final request = http.Request('GET', uri);
      final client = http.Client();
      final response = await client.send(request);

      response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.startsWith('data:')) {
          fetchRemoteConfig();
        }
      }, onError: (_) {}, cancelOnError: false);
    } catch (_) {}
  }

  Future<void> fetchRemoteConfig() async {
    if (_isSyncing) return;
    _isSyncing = true;
    try {
      final uri = Uri.parse(ApiConfig.configUrl);
      final response = await http.get(uri).timeout(const Duration(seconds: 2));

      if (response.statusCode == 200) {
        final contentType = response.headers['content-type'] ?? '';
        if (contentType.contains('application/json')) {
          final data = jsonDecode(utf8.decode(response.bodyBytes));
          if (data is Map<String, dynamic>) {
            final changed = _applyConfig(data);
            if (changed) {
              _saveToCache(response.body);
              notifyListeners();
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Notice: Remote branding config fetch: $e');
    } finally {
      _isSyncing = false;
    }
  }

  bool _applyConfig(Map<String, dynamic> data) {
    final b = data['branding'] as Map<String, dynamic>? ?? {};
    final t = data['theme'] as Map<String, dynamic>? ?? {};
    bool changed = false;

    if (b.isNotEmpty) {
      if (b['app_name'] != null && b['app_name'] != appName && (b['app_name'] as String).isNotEmpty) {
        appName = b['app_name'];
        changed = true;
      }
      if (b['app_subtitle'] != null && b['app_subtitle'] != appSubtitle) {
        appSubtitle = b['app_subtitle'];
        changed = true;
      }
      if (b['app_tagline'] != null && b['app_tagline'] != appTagline) {
        appTagline = b['app_tagline'];
        changed = true;
      }
      if (b['app_tagline_en'] != null && b['app_tagline_en'] != appTaglineEn) {
        appTaglineEn = b['app_tagline_en'];
        changed = true;
      }
      if (b['author'] != null && b['author'] != author) {
        author = b['author'];
        changed = true;
      }
      if (b['logo_url'] != null && b['logo_url'] != logoUrl) {
        logoUrl = b['logo_url'];
        changed = true;
      }
      if (b['launcher_icon_url'] != null && b['launcher_icon_url'] != launcherIconUrl) {
        launcherIconUrl = b['launcher_icon_url'];
        changed = true;
      }
      if (b['support_email'] != null && b['support_email'] != supportEmail) {
        supportEmail = b['support_email'];
        changed = true;
      }
      if (b['website_url'] != null && b['website_url'] != websiteUrl) {
        websiteUrl = b['website_url'];
        changed = true;
      }
      if (b['announcement'] != null && b['announcement'] != announcement) {
        announcement = b['announcement'];
        changed = true;
      }
      if (b['version'] != null && b['version'] != version) {
        version = b['version'];
        changed = true;
      }
    }

    if (t.isNotEmpty) {
      final newMid = _parseColor(t['midnight_purple'], midnightPurple);
      final newCard = _parseColor(t['card_background'], cardBackground);
      final newViolet = _parseColor(t['deep_violet'], deepViolet);
      final newMag = _parseColor(t['electric_magenta'], electricMagenta);
      final newOrange = _parseColor(t['sunset_orange'], sunsetOrange);
      final newGold = _parseColor(t['bright_gold'], brightGold);
      final newWhite = _parseColor(t['white'], white);
      final newTextSec = _parseColor(t['text_secondary'], textSecondary);

      if (newMid != midnightPurple || newCard != cardBackground || newViolet != deepViolet ||
          newMag != electricMagenta || newOrange != sunsetOrange || newGold != brightGold ||
          newWhite != white || newTextSec != textSecondary) {
        midnightPurple = newMid;
        cardBackground = newCard;
        deepViolet = newViolet;
        electricMagenta = newMag;
        sunsetOrange = newOrange;
        brightGold = newGold;
        white = newWhite;
        textSecondary = newTextSec;
        changed = true;
      }
    }

    final rawSections = data['homeSections'];
    if (rawSections is List) {
      final parsedSections = rawSections
          .whereType<Map<String, dynamic>>()
          .map((m) => HomeSectionConfig.fromJson(m))
          .toList()
        ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));

      if (_homeSectionsChanged(homeSections, parsedSections)) {
        homeSections = parsedSections;
        changed = true;
      }
    }

    return changed;
  }

  bool _homeSectionsChanged(
      List<HomeSectionConfig> oldList, List<HomeSectionConfig> newList) {
    if (oldList.length != newList.length) return true;
    for (int i = 0; i < oldList.length; i++) {
      final a = oldList[i];
      final b = newList[i];
      if (a.id != b.id ||
          a.isVisible != b.isVisible ||
          a.displayOrder != b.displayOrder ||
          a.title != b.title ||
          a.subtitle != b.subtitle) {
        return true;
      }
    }
    return false;
  }

  Color _parseColor(dynamic val, Color fallback) {
    if (val == null || val is! String || val.isEmpty) return fallback;
    try {
      String hex = val.replaceFirst('#', '');
      if (hex.length == 6) {
        hex = 'FF$hex';
      }
      return Color(int.parse(hex, radix: 16));
    } catch (_) {
      return fallback;
    }
  }

  Future<void> _saveToCache(String raw) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, raw);
    } catch (_) {}
  }

  Future<void> _loadFromCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw);
        if (data is Map<String, dynamic>) {
          _applyConfig(data);
        }
      }
    } catch (_) {}
  }
}
