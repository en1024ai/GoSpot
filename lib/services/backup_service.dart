import 'dart:convert';

import '../models/place.dart';
import '../utils/coordinates.dart';

/// 收藏備份／還原的純邏輯（不碰剪貼簿與儲存，方便單元測試）。
///
/// 備份文字是一段 JSON：
/// ```json
/// {
///   "app": "caidianqu",
///   "schema": "caidianqu-backup",
///   "version": 1,
///   "exportedAt": "2026-12-16T13:00:00.000",
///   "places": [ ...收藏（含座標、到訪次數、來源）... ],
///   "recentCenters": [ ...最近用過的雷達中心（選填）... ]
/// }
/// ```
/// 不含 Gemini API key 或任何帳號資料。
class BackupService {
  static const String appId = 'caidianqu';
  static const String schemaId = 'caidianqu-backup';
  static const int currentVersion = 1;

  /// 把目前收藏組成備份文字（JSON 字串）。
  static String encodeBackup({
    required List<Place> places,
    List<RadarCenter> recentCenters = const [],
    DateTime? exportedAt,
  }) {
    return jsonEncode({
      'app': appId,
      'schema': schemaId,
      'version': currentVersion,
      'exportedAt': (exportedAt ?? DateTime.now()).toIso8601String(),
      'places': places.map((p) => p.toJson()).toList(),
      'recentCenters': recentCenters.map((c) => c.toJson()).toList(),
    });
  }

  /// 解析並驗證備份文字。格式不對就丟 [BackupException]，
  /// 呼叫端在成功解析前不可更動任何現有資料。
  ///
  /// 容忍舊格式：直接貼上收藏清單的 JSON 陣列（本機儲存格式），
  /// 或沒有 schema 欄位、但有 places 陣列的物件。
  /// schema／app 明確寫了別的值、或 version 比本版新，一律拒絕。
  static BackupData decodeBackup(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const BackupException('還沒有貼上備份文字，請先貼上再按「檢查備份文字」。');
    }

    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw const BackupException(
        '這段文字不是有效的備份（JSON 格式損壞或被截斷）。'
        '請確認有完整複製整段備份文字，目前收藏沒有被更動。',
      );
    }

    // 舊格式：直接是收藏陣列。
    if (decoded is List) {
      return _parsePlaces(decoded, const [], null);
    }

    if (decoded is! Map<String, dynamic>) {
      throw const BackupException(
        '這段文字不是「踩點趣」的備份格式，目前收藏沒有被更動。',
      );
    }

    final schema = decoded['schema']?.toString();
    if (schema != null && schema.isNotEmpty && schema != schemaId) {
      throw const BackupException(
        '這段文字不是「踩點趣」的備份（格式標記不符），目前收藏沒有被更動。',
      );
    }
    final app = decoded['app']?.toString();
    if (app != null && app.isNotEmpty && app != appId) {
      throw const BackupException(
        '這段文字不是「踩點趣」的備份（App 標記不符），目前收藏沒有被更動。',
      );
    }

    final versionValue = decoded['version'];
    final version = versionValue is num
        ? versionValue.toInt()
        : int.tryParse('${versionValue ?? ''}');
    if (version != null && version > currentVersion) {
      throw const BackupException(
        '這份備份是用較新版的「踩點趣」建立的，請先更新 App 再還原。'
        '目前收藏沒有被更動。',
      );
    }
    if (version != null && version < 1) {
      throw const BackupException(
        '這份備份的版本標記不正確，無法還原。目前收藏沒有被更動。',
      );
    }

    final rawPlaces = decoded['places'];
    if (rawPlaces is! List) {
      throw const BackupException(
        '這段文字裡找不到收藏清單，不是完整的備份。目前收藏沒有被更動。',
      );
    }

    final rawCenters = decoded['recentCenters'];
    final centers = <RadarCenter>[];
    if (rawCenters is List) {
      for (final entry in rawCenters) {
        if (entry is! Map<String, dynamic>) continue;
        final center = RadarCenter.fromJson(entry);
        if (center.label.trim().isEmpty) continue;
        if (!hasValidCoordinates(center.latitude, center.longitude)) {
          continue;
        }
        if (centers.any((c) => c.label == center.label)) continue;
        centers.add(center);
      }
    }

    final exportedAt =
        DateTime.tryParse(decoded['exportedAt']?.toString() ?? '');
    return _parsePlaces(rawPlaces, centers, exportedAt);
  }

  static BackupData _parsePlaces(
    List<dynamic> rawPlaces,
    List<RadarCenter> centers,
    DateTime? exportedAt,
  ) {
    final places = <Place>[];
    final seenIds = <String>{};
    final seenKeys = <String>{};
    var skippedInvalid = 0;
    var skippedDuplicates = 0;

    for (var i = 0; i < rawPlaces.length; i++) {
      final entry = rawPlaces[i];
      if (entry is! Map<String, dynamic>) {
        skippedInvalid++;
        continue;
      }
      final parsed = Place.fromJson(entry);
      if (parsed.name.trim().isEmpty) {
        skippedInvalid++;
        continue;
      }
      final place = _normalize(parsed, i);
      final key = nameAddressKey(place);
      final duplicate = (place.id.isNotEmpty && seenIds.contains(place.id)) ||
          seenKeys.contains(key);
      if (duplicate) {
        skippedDuplicates++;
        continue;
      }
      if (place.id.isNotEmpty) seenIds.add(place.id);
      seenKeys.add(key);
      places.add(place);
    }

    return BackupData(
      places: places,
      recentCenters: centers.take(6).toList(),
      exportedAt: exportedAt,
      skippedInvalidCount: skippedInvalid,
      skippedDuplicateCount: skippedDuplicates,
    );
  }

  /// 修正還原進來的收藏：分類不在清單內歸「其他」；
  /// 沒有 id 的補一個 id（重複還原時另以店名＋地址去重）。
  static Place _normalize(Place place, int index) {
    final category =
        kCategories.contains(place.category) ? place.category : '其他';
    if (place.id.trim().isNotEmpty && category == place.category) {
      return place;
    }
    return Place(
      id: place.id.trim().isNotEmpty ? place.id : 'backup-import-$index',
      name: place.name,
      category: category,
      region: place.region,
      address: place.address,
      phone: place.phone,
      hours: place.hours,
      notes: place.notes,
      sourceUrl: place.sourceUrl,
      sourceName: place.sourceName,
      sourceType: place.sourceType,
      latitude: place.latitude,
      longitude: place.longitude,
      coordinateLookupAt: place.coordinateLookupAt,
      visitCount: place.visitCount,
      lastVisitedAt: place.lastVisitedAt,
      createdAt: place.createdAt,
      updatedAt: place.updatedAt,
    );
  }

  /// 去重鍵：店名＋地址（去頭尾空白）。
  static String nameAddressKey(Place place) =>
      '${place.name.trim()}|${place.address.trim()}';

  /// 合併預覽／結果：備份中與現有收藏重複（同 id，或同店名＋同地址）
  /// 的略過，現有收藏原封不動保留；新增的排在清單前面。
  static BackupMergeResult mergePlaces(
    List<Place> existing,
    List<Place> incoming,
  ) {
    final existingIds =
        existing.map((p) => p.id).where((id) => id.isNotEmpty).toSet();
    final existingKeys = existing.map(nameAddressKey).toSet();
    final added = <Place>[];
    var duplicates = 0;
    for (final place in incoming) {
      final duplicate =
          (place.id.isNotEmpty && existingIds.contains(place.id)) ||
              existingKeys.contains(nameAddressKey(place));
      if (duplicate) {
        duplicates++;
        continue;
      }
      if (place.id.isNotEmpty) existingIds.add(place.id);
      existingKeys.add(nameAddressKey(place));
      added.add(place);
    }
    return BackupMergeResult(
      places: [...added, ...existing],
      addedCount: added.length,
      duplicateCount: duplicates,
    );
  }

  /// 合併最近中心：現有的優先，備份裡新的標籤補在後面，最多 6 個。
  static List<RadarCenter> mergeCenters(
    List<RadarCenter> existing,
    List<RadarCenter> incoming,
  ) {
    final labels = existing.map((c) => c.label).toSet();
    return [
      ...existing,
      for (final center in incoming)
        if (!labels.contains(center.label)) center,
    ].take(6).toList();
  }
}

/// 解析成功的備份內容（尚未套用）。
class BackupData {
  const BackupData({
    required this.places,
    required this.recentCenters,
    required this.exportedAt,
    required this.skippedInvalidCount,
    required this.skippedDuplicateCount,
  });

  final List<Place> places;
  final List<RadarCenter> recentCenters;
  final DateTime? exportedAt;

  /// 備份裡格式壞掉、沒有店名而跳過的筆數。
  final int skippedInvalidCount;

  /// 備份裡彼此重複而跳過的筆數。
  final int skippedDuplicateCount;

  /// 備份日期文字（yyyy/MM/dd HH:mm），沒有紀錄回傳空字串。
  String get exportedAtLabel {
    final date = exportedAt;
    if (date == null) return '';
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}/${two(date.month)}/${two(date.day)} '
        '${two(date.hour)}:${two(date.minute)}';
  }
}

/// 合併結果。
class BackupMergeResult {
  const BackupMergeResult({
    required this.places,
    required this.addedCount,
    required this.duplicateCount,
  });

  final List<Place> places;
  final int addedCount;
  final int duplicateCount;
}

/// 備份文字無效時丟出，訊息可直接顯示給使用者。
class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}
