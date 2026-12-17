import 'dart:convert';

import '../models/place.dart';
import '../utils/coordinates.dart';
import 'backup_service.dart';

/// 個別分享／多筆挑選分享的編碼與解析純邏輯（不需伺服器、不需額外套件）。
///
/// 分享文字分為兩段：
/// 1. 人類可直接閱讀的摘要（店名、地址、電話、營業時間、Google 地圖連結），
///    對方就算沒裝 App 在 LINE 上也能直接看。
/// 2. App 專用的匯入碼（CAIDIANQU_SHARE_V1:<base64url>），
///    有裝 App 的朋友整段複製貼上，即可還原完整欄位與精準座標。
class ShareService {
  static const String payloadPrefix = 'CAIDIANQU_SHARE_V1:';
  static final RegExp _payloadPattern =
      RegExp(r'CAIDIANQU_SHARE_V1:([A-Za-z0-9_\-+/=]+)');

  /// 檢查文字中是否包含「踩點趣」個別分享碼。
  static bool containsSharePayload(String text) =>
      _payloadPattern.hasMatch(text);

  /// 將 1 筆或多筆收藏編成「可讀摘要＋App 匯入碼」的分享文字。
  /// 不包含個人到訪紀錄（visitCount 歸零），也不含任何 API key。
  static String encodeShareText(
    List<Place> places, {
    String senderName = '',
    DateTime? exportedAt,
  }) {
    if (places.isEmpty) {
      throw const ShareException('請至少選擇一間收藏再分享。');
    }
    final cleanSender = senderName.trim();
    final now = exportedAt ?? DateTime.now();

    final compactItems = places.map(_toSharedJson).toList();
    final payloadObj = <String, dynamic>{
      'v': 1,
      if (cleanSender.isNotEmpty) 'by': cleanSender,
      'at': now.toIso8601String(),
      'items': compactItems,
    };
    final encodedPayload =
        base64Url.encode(utf8.encode(jsonEncode(payloadObj)));

    final buffer = StringBuffer();
    if (places.length == 1) {
      final p = places.first;
      buffer.writeln('【踩點趣分享】${p.name}（${p.category}）');
      if (cleanSender.isNotEmpty) buffer.writeln('推薦人：$cleanSender');
      if (p.region.trim().isNotEmpty) buffer.writeln('地區：${p.region.trim()}');
      if (p.address.trim().isNotEmpty) buffer.writeln('地址：${p.address.trim()}');
      if (p.phone.trim().isNotEmpty) buffer.writeln('電話：${p.phone.trim()}');
      if (p.hours.trim().isNotEmpty) buffer.writeln('營業：${p.hours.trim()}');
      if (p.notes.trim().isNotEmpty) buffer.writeln('備註：${p.notes.trim()}');
      buffer.writeln('Google 地圖：${_mapsLinkOf(p)}');
    } else {
      buffer.writeln('【踩點趣分享】共 ${places.length} 間口袋名單');
      if (cleanSender.isNotEmpty) buffer.writeln('推薦人：$cleanSender');
      for (var i = 0; i < places.length; i++) {
        final p = places[i];
        final loc = p.address.trim().isNotEmpty
            ? p.address.trim()
            : p.region.trim();
        buffer.writeln(
          '${i + 1}. ${p.name}（${p.category}）${loc.isEmpty ? '' : ' - $loc'}',
        );
      }
    }
    buffer.writeln();
    buffer.writeln('▼ 有裝「踩點趣」請整段複製，進 App 按「匯入朋友分享」即可匯入：');
    buffer.write('$payloadPrefix$encodedPayload');
    return buffer.toString();
  }

  /// 解析朋友傳來的分享文字（支援夾雜 LINE 聊天文字；也相容貼入整份備份 JSON）。
  static ShareImportData decodeShareText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const ShareException('請先貼上朋友傳來的分享文字。');
    }

    final match = _payloadPattern.firstMatch(trimmed);
    if (match != null) {
      final token = match.group(1)!.trim();
      final decodedMap = _decodeBase64Json(token);
      final rawItems = decodedMap['items'];
      if (rawItems is! List || rawItems.isEmpty) {
        throw const ShareException('這段分享碼裡沒有可匯入的店家資料。');
      }
      final senderName = decodedMap['by']?.toString().trim() ?? '';
      final exportedAt =
          DateTime.tryParse(decodedMap['at']?.toString() ?? '');
      final places = <Place>[];
      var skippedInvalid = 0;
      final now = DateTime.now();

      for (var i = 0; i < rawItems.length; i++) {
        final entry = rawItems[i];
        if (entry is! Map<String, dynamic>) {
          skippedInvalid++;
          continue;
        }
        final place = _fromSharedJson(
          entry,
          index: i,
          now: now,
          senderName: senderName,
        );
        if (place == null) {
          skippedInvalid++;
          continue;
        }
        places.add(place);
      }
      if (places.isEmpty) {
        throw const ShareException('這段分享碼裡的店家資料不完整，無法匯入。');
      }
      return ShareImportData(
        places: places,
        senderName: senderName,
        exportedAt: exportedAt,
        skippedInvalidCount: skippedInvalid,
      );
    }

    // 相容：若使用者直接貼上整份 JSON 備份文字，也能順利解析
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final backup = BackupService.decodeBackup(trimmed);
        if (backup.places.isEmpty) {
          throw const ShareException('這段備份文字裡沒有可匯入的收藏。');
        }
        return ShareImportData(
          places: backup.places,
          senderName: '',
          exportedAt: backup.exportedAt,
          skippedInvalidCount: backup.skippedInvalidCount,
        );
      } on BackupException catch (e) {
        throw ShareException(e.message);
      }
    }

    throw const ShareException(
      '找不到「踩點趣」分享碼（CAIDIANQU_SHARE_V1:...）。'
      '請確認有完整複製朋友傳來的整段分享文字（包含最後一行英文數字碼）。',
    );
  }

  static Map<String, dynamic> _decodeBase64Json(String token) {
    try {
      final normalized = base64Url.normalize(token);
      final jsonText = utf8.decode(base64Url.decode(normalized));
      final decoded = jsonDecode(jsonText);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    throw const ShareException(
      '分享碼似乎被截斷或格式損壞，請向朋友重新複製完整分享文字再試。',
    );
  }

  static Map<String, dynamic> _toSharedJson(Place p) {
    return <String, dynamic>{
      'n': p.name.trim(),
      if (p.category.isNotEmpty) 'c': p.category,
      if (p.region.trim().isNotEmpty) 'r': p.region.trim(),
      if (p.address.trim().isNotEmpty) 'a': p.address.trim(),
      if (p.phone.trim().isNotEmpty) 'p': p.phone.trim(),
      if (p.hours.trim().isNotEmpty) 'h': p.hours.trim(),
      if (p.notes.trim().isNotEmpty) 'no': p.notes.trim(),
      if (p.sourceUrl.trim().isNotEmpty) 'su': p.sourceUrl.trim(),
      if (p.sourceName.trim().isNotEmpty) 'sn': p.sourceName.trim(),
      if (p.sourceType.trim().isNotEmpty) 'st': p.sourceType.trim(),
      if (p.hasCoordinates) 'lat': p.latitude,
      if (p.hasCoordinates) 'lng': p.longitude,
    };
  }

  static Place? _fromSharedJson(
    Map<String, dynamic> json, {
    required int index,
    required DateTime now,
    required String senderName,
  }) {
    final name = (json['n'] ?? json['name'])?.toString().trim() ?? '';
    if (name.isEmpty) return null;
    final rawCategory = (json['c'] ?? json['category'])?.toString() ?? '美食';
    final category = kCategories.contains(rawCategory) ? rawCategory : '其他';
    double? parseNum(Object? v) =>
        v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    final lat = parseNum(json['lat'] ?? json['latitude']);
    final lng = parseNum(json['lng'] ?? json['longitude']);
    final validCoords = hasValidCoordinates(lat, lng);

    var sourceName = (json['sn'] ?? json['sourceName'])?.toString().trim() ?? '';
    var sourceType = (json['st'] ?? json['sourceType'])?.toString().trim() ?? '';
    if (sourceName.isEmpty && senderName.isNotEmpty) {
      sourceName = '$senderName分享';
      if (sourceType.isEmpty) sourceType = '其他';
    }

    return Place(
      id: 'share-${now.microsecondsSinceEpoch}-$index',
      name: name,
      category: category,
      region: (json['r'] ?? json['region'])?.toString().trim() ?? '',
      address: (json['a'] ?? json['address'])?.toString().trim() ?? '',
      phone: (json['p'] ?? json['phone'])?.toString().trim() ?? '',
      hours: (json['h'] ?? json['hours'])?.toString().trim() ?? '',
      notes: (json['no'] ?? json['notes'])?.toString().trim() ?? '',
      sourceUrl: (json['su'] ?? json['sourceUrl'])?.toString().trim() ?? '',
      sourceName: sourceName,
      sourceType: sourceType,
      latitude: validCoords ? lat : null,
      longitude: validCoords ? lng : null,
      visitCount: 0,
      lastVisitedAt: null,
      createdAt: now,
      updatedAt: now,
    );
  }

  static String _mapsLinkOf(Place place) {
    final query = place.hasCoordinates
        ? '${place.latitude},${place.longitude}'
        : '${place.name} ${place.address}'.trim();
    return Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': query,
    }).toString();
  }
}

class ShareImportData {
  const ShareImportData({
    required this.places,
    required this.senderName,
    required this.exportedAt,
    required this.skippedInvalidCount,
  });

  final List<Place> places;
  final String senderName;
  final DateTime? exportedAt;
  final int skippedInvalidCount;
}

class ShareException implements Exception {
  const ShareException(this.message);
  final String message;
  @override
  String toString() => message;
}
