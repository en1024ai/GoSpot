import 'package:http/http.dart' as http;

import '../utils/coordinates.dart';
import '../utils/taiwan_address.dart';

class MapsImportResult {
  final String name;
  final String address;
  final String region;
  final double? latitude;
  final double? longitude;
  final String sourceUrl;

  /// 匯入時需要提醒使用者的事項（查不到的欄位等）
  final List<String> warnings;

  const MapsImportResult({
    required this.name,
    required this.address,
    required this.region,
    required this.latitude,
    required this.longitude,
    required this.sourceUrl,
    required this.warnings,
  });
}

class MapsImportException implements Exception {
  final String message;
  const MapsImportException(this.message);

  @override
  String toString() => message;
}

/// Google 地圖分享連結匯入。
///
/// 解析連結本身帶的資訊（店名、地址、座標）；
/// 電話、營業時間、分類無法從連結可靠取得，留白由使用者確認補上，
/// 不猜測、不捏造。
class MapsImportService {
  MapsImportService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static final RegExp _urlPattern = RegExp(r'https?://[^\s]+');

  Future<MapsImportResult> importFromText(String text) async {
    final match = _urlPattern.firstMatch(text.trim());
    if (match == null) {
      throw const MapsImportException('找不到連結，請貼上 Google 地圖分享連結。');
    }
    var url = match.group(0)!;
    // 去掉貼上時可能黏到的結尾標點
    url = url.replaceAll(RegExp(r'[)\]」』。.,，]+$'), '');
    if (!_isGoogleMapsUrl(url)) {
      throw const MapsImportException(
        '這不是 Google 地圖連結。請在 Google 地圖按「分享」複製連結再貼上。',
      );
    }

    final resolved = await _resolveRedirect(url);
    return _parse(resolved, sourceUrl: url);
  }

  bool _isGoogleMapsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == 'maps.app.goo.gl' ||
        host == 'goo.gl' ||
        host.startsWith('maps.google.') ||
        ((host == 'www.google.com' || host.startsWith('www.google.')) &&
            uri.path.startsWith('/maps'));
  }

  /// 短連結（maps.app.goo.gl）需要跟隨轉址才看得到內容。
  Future<Uri> _resolveRedirect(String url) async {
    final uri = Uri.parse(url);
    if (uri.host != 'maps.app.goo.gl' && uri.host != 'goo.gl') return uri;
    try {
      final response = await _client.get(
        uri,
        headers: const {'User-Agent': 'Mozilla/5.0'},
      ).timeout(const Duration(seconds: 12));
      final finalUrl = response.request?.url;
      if (finalUrl != null) return finalUrl;
    } catch (_) {
      // 解析失敗時退回用原連結解析，至少可能拿到 q 參數
    }
    return uri;
  }

  MapsImportResult _parse(Uri uri, {required String sourceUrl}) {
    final warnings = <String>[];

    // 座標：!3d<lat>!4d<lng> 最準，其次 @<lat>,<lng>
    double? lat;
    double? lng;
    final dataMatch =
        RegExp(r'!3d(-?[0-9.]+)!4d(-?[0-9.]+)').firstMatch(uri.toString());
    if (dataMatch != null) {
      lat = double.tryParse(dataMatch.group(1)!);
      lng = double.tryParse(dataMatch.group(2)!);
    }
    if (lat == null || lng == null) {
      final atMatch = RegExp(r'@(-?[0-9.]+),(-?[0-9.]+)').firstMatch(uri.path);
      if (atMatch != null) {
        lat = double.tryParse(atMatch.group(1)!);
        lng = double.tryParse(atMatch.group(2)!);
      }
    }

    // 店名／地址來源：q 參數優先，其次 /maps/place/<名稱>/
    var rawText =
        uri.queryParameters['q'] ?? uri.queryParameters['query'] ?? '';
    if (rawText.isEmpty) {
      final segments = uri.pathSegments;
      final placeIndex = segments.indexOf('place');
      if (placeIndex >= 0 && placeIndex + 1 < segments.length) {
        rawText = segments[placeIndex + 1].replaceAll('+', ' ');
      }
    }
    // q 若是純座標字串，不要當店名
    if (RegExp(r'^-?[0-9.]+,-?[0-9.]+$').hasMatch(rawText.trim())) {
      final parts = rawText.split(',');
      lat ??= double.tryParse(parts[0]);
      lng ??= double.tryParse(parts[1]);
      rawText = '';
    }

    final split = splitNameAddress(Uri.decodeComponent(rawText));
    if (split.name.isEmpty) warnings.add('連結裡找不到店名，請手動填寫。');
    if (split.address.isEmpty) {
      warnings.add('連結裡找不到地址，請手動補地址或座標，儲存時有地址會自動定位。');
    }
    if (!hasValidCoordinates(lat, lng)) {
      lat = null;
      lng = null;
      warnings.add('連結裡沒有可用座標，儲存時會依地址自動定位，定位不到可手動填座標。');
    } else {
      warnings.add('連結含座標，已填入緯度／經度欄位。');
    }
    warnings.add('電話、營業時間與分類無法從連結取得，請確認後補上。');

    return MapsImportResult(
      name: split.name,
      address: split.address,
      region: split.region,
      latitude: lat,
      longitude: lng,
      sourceUrl: sourceUrl,
      warnings: warnings,
    );
  }
}
