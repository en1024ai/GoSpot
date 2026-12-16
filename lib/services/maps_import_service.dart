import 'dart:convert';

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
/// 資料來源依序：分享文字本身（iPhone 分享常含店名＋地址＋連結）、
/// 連結轉址後的網址參數、轉址頁面的 meta 資訊（og:title 等）。
/// 電話、營業時間、分類無法可靠取得，留白由使用者補，不猜測。
class MapsImportService {
  MapsImportService({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  static final RegExp _urlPattern = RegExp(r'https?://[^\s]+');
  static const _headers = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
    'Accept-Language': 'zh-TW,zh;q=0.9',
  };

  Future<MapsImportResult> importFromText(String text) async {
    // 分享/複製時短連結中間可能被空格或換行斷開，先還原
    text = text.replaceAllMapped(
      RegExp(r'(maps\.app\.goo\.gl/[A-Za-z0-9_-]+)\s+([A-Za-z0-9_-]+(?:\?[^\s]*)?)'),
      (m) => '${m.group(1)}${m.group(2)}',
    );
    final match = _urlPattern.firstMatch(text.trim());
    if (match == null) {
      throw const MapsImportException(
        '找不到連結。請在 Google 地圖打開店家，按「分享」複製連結，'
        '整段貼上（連同店名地址一起貼也可以）。',
      );
    }
    var url = match.group(0)!.replaceAll(RegExp(r'[)\]」』。.,，]+$'), '');
    if (!isGoogleMapsUrl(url)) {
      throw const MapsImportException(
        '這不是 Google 地圖連結。請在 Google 地圖按「分享」複製連結再貼上；'
        '若是店家官網或部落格連結，請改用手動填寫。',
      );
    }
    // 分享文字裡的店名/地址（連結以外的行）
    final shareText = text.replaceAll(match.group(0)!, '').trim();

    final resolved = await _resolve(url);
    var result = parseMapsUrl(resolved.uri, sourceUrl: url);
    // 網址本身資料不足時，用轉址頁面 meta 補
    if ((result.name.isEmpty || result.address.isEmpty) &&
        resolved.body.isNotEmpty) {
      result = _merge(result, parseMapsHtml(resolved.body, sourceUrl: url));
      final canonical = RegExp(
        r'<link[^>]+rel=["\x27]canonical["\x27][^>]+href=["\x27]([^"\x27]+)["\x27]',
        caseSensitive: false,
      ).firstMatch(resolved.body)?.group(1);
      final ogUrl = RegExp(
        r'<meta[^>]+property=["\x27]og:url["\x27][^>]+content=["\x27]([^"\x27]+)["\x27]',
        caseSensitive: false,
      ).firstMatch(resolved.body)?.group(1);
      for (final extra in [canonical, ogUrl]) {
        if (extra == null) continue;
        final extraUri = Uri.tryParse(_decodeEntities(extra));
        if (extraUri != null) {
          result = _merge(result, parseMapsUrl(extraUri, sourceUrl: url));
        }
      }
    }
    // 再用分享文字補缺
    if (shareText.isNotEmpty &&
        (result.name.isEmpty || result.address.isEmpty)) {
      result = _merge(result, _parseShareText(shareText, sourceUrl: url));
    }
    if (result.name.isEmpty &&
        result.address.isEmpty &&
        !hasValidCoordinates(result.latitude, result.longitude)) {
      throw const MapsImportException(
        '這個連結裡抓不到店名、地址或座標（有些分享連結只帶地點編號，'
        '手機網路也可能擋下轉址）。請改這樣做：在 Google 地圖打開店家，'
        '把店名和地址複製貼到表單，或長按地圖複製座標貼到座標欄位；'
        '也可以把失敗的連結傳給小豬檢查。',
      );
    }
    return result;
  }

  static bool isGoogleMapsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    if (host == 'maps.app.goo.gl' ||
        host == 'goo.gl' ||
        host == 'share.google' ||
        host.startsWith('maps.google.')) {
      return true;
    }
    // google.com / www.google.com.tw / google.com.tw 等的 /maps 路徑
    final isGoogle = host == 'google.com' ||
        host.startsWith('google.') ||
        host.startsWith('www.google.');
    return isGoogle && uri.path.startsWith('/maps');
  }

  Future<({Uri uri, String body})> _resolve(String url) async {
    final uri = Uri.parse(url);
    final isShort = uri.host == 'maps.app.goo.gl' ||
        uri.host == 'goo.gl' ||
        uri.host == 'share.google';
    final needsFetch = isShort ||
        uri.queryParameters.containsKey('cid') ||
        uri.queryParameters.containsKey('query_place_id') ||
        uri.queryParameters.containsKey('ftid');
    if (!needsFetch) return (uri: uri, body: '');
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 15));
      final finalUrl = response.request?.url ?? uri;
        final body = response.statusCode == 200
            ? utf8.decode(response.bodyBytes, allowMalformed: true)
            : '';
        if (body.isNotEmpty || finalUrl != uri || attempt == 1) {
          return (uri: finalUrl, body: body);
        }
      } catch (_) {
        if (attempt == 1) return (uri: uri, body: '');
      }
    }
    return (uri: uri, body: '');
  }

  MapsImportResult _merge(MapsImportResult a, MapsImportResult b) {
    return MapsImportResult(
      name: a.name.isNotEmpty ? a.name : b.name,
      address: a.address.isNotEmpty ? a.address : b.address,
      region: a.region.isNotEmpty ? a.region : b.region,
      latitude: a.latitude ?? b.latitude,
      longitude: a.longitude ?? b.longitude,
      sourceUrl: a.sourceUrl,
      warnings: _warnings(
        name: a.name.isNotEmpty ? a.name : b.name,
        address: a.address.isNotEmpty ? a.address : b.address,
        lat: a.latitude ?? b.latitude,
        lng: a.longitude ?? b.longitude,
      ),
    );
  }

  static List<String> _warnings({
    required String name,
    required String address,
    double? lat,
    double? lng,
  }) {
    final warnings = <String>[];
    if (name.isEmpty) warnings.add('連結裡找不到店名，請手動填寫。');
    if (address.isEmpty) {
      warnings.add('連結裡找不到地址，請手動補地址，儲存時有地址會自動定位。');
    }
    if (hasValidCoordinates(lat, lng)) {
      warnings.add('已填入座標（緯度／經度）。');
    } else {
      warnings.add('連結裡沒有可用座標，儲存時會依地址自動定位，定位不到可手動填座標。');
    }
    warnings.add('電話、營業時間與分類無法從連結取得，請確認後補上。');
    return warnings;
  }

  MapsImportResult _parseShareText(String shareText,
      {required String sourceUrl}) {
    final lines = shareText
        .split(RegExp(r'[\n\r]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && !e.startsWith('http'))
        .toList();
    var name = '';
    var address = '';
    for (final line in lines) {
      final split = splitNameAddress(line);
      if (split.address.isNotEmpty && address.isEmpty) {
        address = split.address;
        if (name.isEmpty) name = split.name;
      } else if (name.isEmpty && split.name.isNotEmpty) {
        name = split.name;
      }
    }
    // 「店名 · 地址」一行格式
    if (address.isEmpty && lines.isNotEmpty) {
      final parts = lines.first.split(RegExp(r'\s*[·・|]\s*'));
      if (parts.length > 1) {
        final split = splitNameAddress(parts.sublist(1).join(' '));
        if (split.address.isNotEmpty) {
          address = split.address;
          if (name.isEmpty || name == lines.first) name = parts.first.trim();
        }
      }
    }
    return MapsImportResult(
      name: name,
      address: address,
      region: deriveRegion(address),
      latitude: null,
      longitude: null,
      sourceUrl: sourceUrl,
      warnings: const [],
    );
  }

  /// 解析轉址後網址（純函式，方便測試）
  static MapsImportResult parseMapsUrl(Uri uri, {required String sourceUrl}) {
    final text = uri.toString();
    double? lat;
    double? lng;
    void setCoords(String? a, String? b) {
      lat ??= double.tryParse(a ?? '');
      lng ??= double.tryParse(b ?? '');
    }

    // !3d<lat>!4d<lng> 最準
    var m = RegExp(r'!3d(-?[0-9.]+)!4d(-?[0-9.]+)').firstMatch(text);
    if (m != null) setCoords(m.group(1), m.group(2));
    // pb 參數 !2d<lng>!3d<lat>
    m ??= RegExp(r'!2d(-?[0-9.]+)!3d(-?[0-9.]+)').firstMatch(text);
    if (m != null && lat == null) setCoords(m.group(2), m.group(1));
    // @<lat>,<lng>
    if (lat == null) {
      m = RegExp(r'@(-?[0-9.]+),(-?[0-9.]+)').firstMatch(uri.path);
      if (m != null) setCoords(m.group(1), m.group(2));
    }
    // ll / center / coordinates 參數
    for (final key in ['ll', 'center', 'coordinates']) {
      final v = uri.queryParameters[key];
      if (v != null && v.contains(',')) {
        final parts = v.split(',');
        setCoords(parts[0].trim(), parts[1].trim());
      }
    }

    var rawText = uri.queryParameters['q'] ??
        uri.queryParameters['query'] ??
        uri.queryParameters['destination'] ??
        uri.queryParameters['daddr'] ??
        '';
    if (rawText.isEmpty) {
      final segments = uri.pathSegments;
      for (final marker in ['place', 'search', 'dir']) {
        final i = segments.indexOf(marker);
        if (i >= 0 && i + 1 < segments.length) {
          final seg = segments[i + 1].replaceAll('+', ' ').trim();
          if (seg.isNotEmpty && !seg.startsWith('@')) {
            rawText = seg;
            break;
          }
        }
      }
    }
    rawText = _safeDecode(rawText).replaceAll('+', ' ').trim();
    if (RegExp(r'^-?[0-9.]+,\s*-?[0-9.]+$').hasMatch(rawText)) {
      final parts = rawText.split(',');
      setCoords(parts[0].trim(), parts[1].trim());
      rawText = '';
    }
    final split = splitNameAddress(rawText);
    final valid = hasValidCoordinates(lat, lng);
    return MapsImportResult(
      name: split.name,
      address: split.address,
      region: split.region,
      latitude: valid ? lat : null,
      longitude: valid ? lng : null,
      sourceUrl: sourceUrl,
      warnings: _warnings(
        name: split.name,
        address: split.address,
        lat: valid ? lat : null,
        lng: valid ? lng : null,
      ),
    );
  }

  /// 解析轉址頁面 meta（og:title 常為「店名 · 地址」或含地址）
  static MapsImportResult parseMapsHtml(String html,
      {required String sourceUrl}) {
    String? meta(String property) {
      final patterns = [
        RegExp(
            '<meta[^>]+property=["\x27]$property["\x27][^>]+content=["\x27]([^"\x27]*)["\x27]',
            caseSensitive: false),
        RegExp(
            '<meta[^>]+content=["\x27]([^"\x27]*)["\x27][^>]+property=["\x27]$property["\x27]',
            caseSensitive: false),
        RegExp(
            '<meta[^>]+name=["\x27]$property["\x27][^>]+content=["\x27]([^"\x27]*)["\x27]',
            caseSensitive: false),
      ];
      for (final p in patterns) {
        final m = p.firstMatch(html);
        if (m != null && m.group(1)!.trim().isNotEmpty) {
          return _decodeEntities(m.group(1)!.trim());
        }
      }
      return null;
    }

    final title = meta('og:title') ?? meta('twitter:title') ?? '';
    final description =
        meta('og:description') ?? meta('description') ?? '';
    var name = '';
    var address = '';
    for (final text in [title, description]) {
      if (text.isEmpty) continue;
      // 「店名 · 811高雄市...」或「店名 - Google 地圖」
      final cleaned = text
          .replaceAll(RegExp(r'\s*[-|]\s*Google\s*(地圖|Maps).*$'), '')
          .trim();
      final parts = cleaned.split(RegExp(r'\s*[·・]\s*'));
      if (parts.length > 1) {
        if (name.isEmpty) name = parts.first.trim();
        final split = splitNameAddress(parts.sublist(1).join(' '));
        if (address.isEmpty && split.address.isNotEmpty) {
          address = split.address;
        }
      } else {
        final split = splitNameAddress(cleaned);
        if (split.address.isNotEmpty) {
          if (address.isEmpty) address = split.address;
          if (name.isEmpty) name = split.name;
        } else if (name.isEmpty && cleaned.isNotEmpty) {
          name = cleaned;
        }
      }
      if (address.isEmpty) {
        final addrMatch = RegExp(
          r'(?:\d{3,5}\s*)?[\u4e00-\u9fff]{2,3}[縣市][\u4e00-\u9fff]{1,4}[區鄉鎮市][^\s，。]{0,30}?(?:路|街|大道)[^\s，。]{0,20}?號',
        ).firstMatch(text);
        if (addrMatch != null) {
          address = splitNameAddress(addrMatch.group(0)!).address;
        }
      }
    }
    if (name == 'Google 地圖' || name == 'Google Maps') name = '';

    double? lat;
    double? lng;
    var m = RegExp(r'!3d(-?[0-9.]+)!4d(-?[0-9.]+)').firstMatch(html);
    if (m != null) {
      lat = double.tryParse(m.group(1)!);
      lng = double.tryParse(m.group(2)!);
    }
    if (lat == null) {
      m = RegExp(r'center=(-?[0-9.]+)%2C(-?[0-9.]+)').firstMatch(html) ??
          RegExp(r'center=(-?[0-9.]+),(-?[0-9.]+)').firstMatch(html);
      if (m != null) {
        lat = double.tryParse(m.group(1)!);
        lng = double.tryParse(m.group(2)!);
      }
    }
    final valid = hasValidCoordinates(lat, lng);
    return MapsImportResult(
      name: name,
      address: address,
      region: deriveRegion(address),
      latitude: valid ? lat : null,
      longitude: valid ? lng : null,
      sourceUrl: sourceUrl,
      warnings: const [],
    );
  }

  static String _safeDecode(String value) {
    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  static String _decodeEntities(String text) => text
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}
