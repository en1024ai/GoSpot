import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/place.dart';

/// 本機儲存（shared_preferences，JSON 字串）
class StorageService {
  static const _placesKey = 'places_v1';
  static const _centersKey = 'radar_centers_v1';
  static const _geminiApiKeyKey = 'gemini_api_key_v1';

  Future<List<Place>> loadPlaces() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_placesKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(Place.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePlaces(List<Place> places) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _placesKey,
      jsonEncode(places.map((p) => p.toJson()).toList()),
    );
  }

  Future<List<RadarCenter>> loadCenters() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_centersKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(RadarCenter.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Gemini API key（使用者自己填，只存手機本機，不上傳、不寫進程式碼）
  Future<String> loadGeminiApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_geminiApiKeyKey) ?? '';
  }

  Future<void> saveGeminiApiKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    if (key.trim().isEmpty) {
      await prefs.remove(_geminiApiKeyKey);
    } else {
      await prefs.setString(_geminiApiKeyKey, key.trim());
    }
  }

  Future<void> saveCenters(List<RadarCenter> centers) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _centersKey,
      jsonEncode(centers.map((c) => c.toJson()).toList()),
    );
  }
}
