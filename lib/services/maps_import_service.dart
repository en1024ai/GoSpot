import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/coordinates.dart';
import '../utils/taiwan_address.dart';

class MapsImportResult {
  final String name;
  final String address;
  final String region;
  final String phone;
  final String hours;
  final double? latitude;
  final double? longitude;
  final String sourceUrl;
  final List<String> warnings;

  const MapsImportResult({
    required this.name,
    required this.address,
    required this.region,
    this.phone = '',
    this.hours = '',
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
/// 資料來源依序：手動追蹤轉址鏈的每一跳網址、目標頁面的 meta/title/內嵌資料、
/// 以及分享文字本身（iPhone/Android 分享常含店名＋地址＋連結）。
/// 電話與營業時間會盡力從 Google 地圖頁面內嵌資料擷取，若 Google 頁面未提供則留白不捏造。
class MapsImportService {
  MapsImportService({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  static final RegExp _urlPattern = RegExp(r'https?://[^\s]+');
  static const _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
    'Accept':
        'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8',
  };

  static const String _twCountiesPattern =
      r'(?:台北市|臺北市|新北市|桃園市|台中市|臺中市|台南市|臺南市|高雄市|'
      r'基隆市|新竹市|嘉義市|新竹縣|苗栗縣|彰化縣|南投縣|雲林縣|嘉義縣|'
      r'屏東縣|宜蘭縣|花蓮縣|台東縣|臺東縣|澎湖縣|金門縣|連江縣)';

  static final RegExp _addrWithNumPattern = RegExp(
    r'(?:(?:\d{3,6})[ \t]*)?'
    r'(?:(?:台灣|臺灣)[ \t]*)?'
    '$_twCountiesPattern'
    r'[ \t]*(?:[\u4e00-\u9fff]{1,4}[區鄉鎮市])?'
    r'[ \t]*(?:[\u4e00-\u9fff]{1,4}[里村](?:\d+鄰)?)?'
    r'[^\n\r,，;；·・|()（）]{1,40}?'
    r'[0-9０-９]+(?:(?:之|-|－)[0-9０-９]+)?號'
    r'(?:(?:之|-|－)[0-9０-９]+(?![樓Ff]))?'
    r'(?:[ \t]*(?:(?:地下)?(?:[BＢ]?[0-9０-９]+|[一二三四五六七八九十]+)(?:樓|F|f)(?:(?:之|-|－)[0-9０-９]+)?|[BＢ][0-9０-９]+(?![0-9０-９A-Za-z])))?'
    r'(?:[ \t]*[0-9０-９A-Za-z]+室)?',
  );

  static final RegExp _addrNoNumPattern = RegExp(
    r'(?:(?:\d{3,6})[ \t]*)?'
    r'(?:(?:台灣|臺灣)[ \t]*)?'
    '$_twCountiesPattern'
    r'[ \t]*(?:[\u4e00-\u9fff]{1,4}[區鄉鎮市])'
    r'(?:[\u4e00-\u9fff]{1,4}[里村])?'
    r'(?:[\u4e00-\u9fffA-Za-z0-9]{1,14}?(?:路|街|大道)(?:[一二三四五六七八九十0-9]+段)?)?'
    r'(?=$|[\s,，·・|])',
  );

  static final RegExp _regionPattern = RegExp(
    '$_twCountiesPattern'
    r'(?:[\u4e00-\u9fff]{1,4}[區鄉鎮市])?',
  );

  Future<MapsImportResult> importFromText(String text) async {
    // 僅還原同一行內被水平空白斷開的短連結，避免跨換行誤把下一行郵遞區號/店名黏進網址
    text = text.replaceAllMapped(
      RegExp(r'(maps\.app\.goo\.gl/[A-Za-z0-9_-]+)[ \t]+(\?[^\s]*)'),
      (m) => '${m.group(1)}${m.group(2)}',
    );
    text = text.replaceAllMapped(
      RegExp(
        r'(maps\.app\.goo\.gl/([A-Za-z0-9_-]{1,14}))[ \t]+([A-Za-z0-9_-]+(?:\?[^\s]*)?)(?=\s|$)',
      ),
      (m) => '${m.group(1)}${m.group(3)}',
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

    final initialUri = Uri.parse(url);
    final initialParsed = parseMapsUrl(initialUri, sourceUrl: url);

    final isShort = _isShortUrl(initialUri);
    final needsFetch = isShort ||
        initialUri.queryParameters.containsKey('cid') ||
        initialUri.queryParameters.containsKey('query_place_id') ||
        initialUri.queryParameters.containsKey('ftid') ||
        initialParsed.name.isEmpty ||
        initialParsed.address.isEmpty ||
        initialParsed.phone.isEmpty ||
        initialParsed.hours.isEmpty ||
        !hasValidCoordinates(
          initialParsed.latitude,
          initialParsed.longitude,
        );

    MapsImportResult? merged;
    void mergeIn(MapsImportResult candidate) {
      merged = merged == null ? candidate : _merge(merged!, candidate);
    }

    var resolvedBody = '';
    if (needsFetch) {
      final resolved = await _resolve(initialUri);
      resolvedBody = resolved.body;
      // 優先從轉址鏈末端往回合併，最精準的 /place/ 與 !3d!4d 會最先套用
      for (final uri in resolved.uris.reversed) {
        mergeIn(parseMapsUrl(uri, sourceUrl: url));
      }
    }
    mergeIn(initialParsed);

    var result = merged!;

    // 用轉址頁面 HTML / meta / canonical 補齊店名、地址、座標、電話、營業時間
    if (resolvedBody.isNotEmpty) {
      result = _merge(result, parseMapsHtml(resolvedBody, sourceUrl: url));
      for (final extra in _extractExtraUrls(resolvedBody)) {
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

    // 最終清理：確保店名不會夾帶地址，且有地址就一定推導出地區
    result = _finalizeResult(result);

    if (result.name.isEmpty &&
        result.address.isEmpty &&
        !hasValidCoordinates(result.latitude, result.longitude)) {
      throw const MapsImportException(
        '這個連結裡抓不到店名、地址或座標（有些分享連結只帶地點編號，'
        '手機網路也可能擋下轉址）。請改這樣做：在 Google 地圖打開店家，'
        '把店名和地址複製貼到表單，或長按地圖複製座標貼到座標欄位。',
      );
    }
    return result;
  }

  static bool _isShortUrl(Uri uri) {
    final host = uri.host.toLowerCase();
    return host == 'maps.app.goo.gl' ||
        host == 'goo.gl' ||
        host == 'share.google' ||
        host == 'share.google.com' ||
        host == 'g.co';
  }

  static bool isGoogleMapsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    if (host == 'maps.app.goo.gl' ||
        host == 'goo.gl' ||
        host == 'share.google' ||
        host == 'share.google.com' ||
        host.startsWith('maps.google.')) {
      return true;
    }
    if (host == 'g.co' && uri.path.startsWith('/kgs/')) {
      return true;
    }
    // google.com / www.google.com.tw / google.com.tw 等的 /maps 路徑
    final isGoogle = host == 'google.com' ||
        host.startsWith('google.') ||
        host.startsWith('www.google.');
    return isGoogle && uri.path.startsWith('/maps');
  }

  /// 手動逐跳追蹤轉址，避免 Dart http.Client 隱藏轉址後的真實 URL。
  Future<({List<Uri> uris, String body})> _resolve(Uri startUri) async {
    final visitedUris = <Uri>[startUri];
    final seen = <String>{startUri.toString()};
    void recordUri(Uri u) {
      if (seen.add(u.toString())) visitedUris.add(u);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      var current = startUri;
      final fetchedInAttempt = <String>{};
      var body = '';
      var progressed = false;
      try {
        for (var hop = 0; hop < 8; hop++) {
          // 遇到 Google 同意頁，直接抽出 continue 裡的真實目標網址繼續查
          if (current.host.toLowerCase().contains('consent.google.')) {
            final cont = current.queryParameters['continue'];
            final contUri = cont != null ? Uri.tryParse(cont) : null;
            if (contUri != null && contUri.hasScheme) {
              recordUri(contUri);
              if (fetchedInAttempt.contains(contUri.toString())) break;
              current = contUri;
              progressed = true;
              continue;
            }
          }
          // Firebase Dynamic Link fallback 的 link 參數
          final nestedLink = current.queryParameters['link'];
          if (nestedLink != null) {
            final linkUri = Uri.tryParse(nestedLink);
            if (linkUri != null && linkUri.hasScheme) {
              recordUri(linkUri);
            }
          }

          if (!fetchedInAttempt.add(current.toString())) break;

          final request = http.Request('GET', current)
            ..followRedirects = false
            ..headers.addAll(_headers);
          final streamed = await _client
              .send(request)
              .timeout(const Duration(seconds: 15));

          final reqUrl = streamed.request?.url;
          if (reqUrl != null && reqUrl != current) {
            recordUri(reqUrl);
            progressed = true;
          }

          final status = streamed.statusCode;
          if (status == 301 ||
              status == 302 ||
              status == 303 ||
              status == 307 ||
              status == 308) {
            final location = _headerValue(streamed.headers, 'location');
            await streamed.stream.drain<void>();
            if (location == null || location.trim().isEmpty) break;
            Uri? next;
            try {
              next = current.resolve(location.trim());
            } catch (_) {
              next = Uri.tryParse(location.trim());
            }
            if (next == null || !next.hasScheme) break;
            recordUri(next);
            progressed = true;
            if (next == current) break;
            current = next;
            continue;
          }

          final bytes = await streamed.stream.toBytes();
          if (status == 200) {
            body = utf8.decode(bytes, allowMalformed: true);
            progressed = true;
          }
          break;
        }
        if (body.isNotEmpty || progressed || attempt == 1) {
          return (uris: visitedUris, body: body);
        }
      } catch (_) {
        if (attempt == 1 || visitedUris.length > 1) {
          return (uris: visitedUris, body: body);
        }
      }
    }
    return (uris: visitedUris, body: '');
  }

  static String? _headerValue(Map<String, String> headers, String name) {
    final target = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) return entry.value;
    }
    return null;
  }

  static String? _extractMetaContent(
    String html,
    String attrName,
    String attrValue,
  ) {
    final tagPattern = RegExp(r'<meta\b[^>]*>', caseSensitive: false);
    final escapedAttr = RegExp.escape(attrName);
    final escapedValue = RegExp.escape(attrValue);
    final targetAttr = RegExp(
      '(?:^|\\s)$escapedAttr\\s*=\\s*(?:"$escapedValue"|\'$escapedValue\')',
      caseSensitive: false,
    );
    final contentAttr = RegExp(
      r'''(?:^|\s)content\s*=\s*(?:"([^"]*)"|'([^']*)')''',
      caseSensitive: false,
    );
    for (final tagMatch in tagPattern.allMatches(html)) {
      final tag = tagMatch.group(0)!;
      if (!targetAttr.hasMatch(tag)) continue;
      final contentMatch = contentAttr.firstMatch(tag);
      final value = contentMatch?.group(1) ?? contentMatch?.group(2);
      if (value != null && value.trim().isNotEmpty) {
        return _decodeEntities(value.trim());
      }
    }
    return null;
  }

  static List<String> _extractExtraUrls(String html) {
    final urls = <String>[];
    final linkPattern = RegExp(r'<link\b[^>]*>', caseSensitive: false);
    final relCanonical = RegExp(
      r'''(?:^|\s)rel\s*=\s*(?:"canonical"|'canonical')''',
      caseSensitive: false,
    );
    final hrefAttr = RegExp(
      r'''(?:^|\s)href\s*=\s*(?:"([^"]*)"|'([^']*)')''',
      caseSensitive: false,
    );
    for (final tagMatch in linkPattern.allMatches(html)) {
      final tag = tagMatch.group(0)!;
      if (!relCanonical.hasMatch(tag)) continue;
      final hrefMatch = hrefAttr.firstMatch(tag);
      final value = hrefMatch?.group(1) ?? hrefMatch?.group(2);
      if (value != null && value.trim().isNotEmpty) {
        urls.add(value.trim());
      }
    }
    final ogUrl = _extractMetaContent(html, 'property', 'og:url');
    if (ogUrl != null && ogUrl.isNotEmpty) {
      urls.add(ogUrl);
    }
    return urls;
  }

  /// 強化版店名／地址拆分：先用原本的 splitNameAddress，
  /// 若仍殘留「郵遞區號／台灣／縣市地址＋店名」未拆開，再補用台灣地址規則拆開。
  static ({String name, String address, String region}) _smartSplitNameAddress(
    String raw,
  ) {
    final cleanedRaw = raw.trim();
    if (cleanedRaw.isEmpty) return (name: '', address: '', region: '');

    final base = splitNameAddress(cleanedRaw);
    var name = base.name.trim();
    var address = base.address.trim();
    var region = base.region.trim();

    if (address.isEmpty || _looksLikeContainsAddress(name)) {
      final target = address.isEmpty ? cleanedRaw : name;
      final match = _addrWithNumPattern.firstMatch(target) ??
          _addrNoNumPattern.firstMatch(target);
      if (match != null) {
        final extractedAddr = _cleanAddress(match.group(0)!);
        final before = _cleanNameFragment(target.substring(0, match.start))
            .replaceAll(RegExp(r'^\d{3,6}$'), '')
            .trim();
        final after = _cleanNameFragment(target.substring(match.end));
        if (address.isEmpty) {
          address = extractedAddr;
        }
        if (before.isNotEmpty && after.isNotEmpty) {
          name = (before == '台灣' || before == '臺灣')
              ? after
              : '$before $after'.trim();
        } else {
          name = before.isNotEmpty ? before : after;
        }
      }
    }

    if (address.isNotEmpty) {
      address = _cleanAddress(address);
      name = _stripAddressFromName(name, address);
      if (region.isEmpty) {
        region = _deriveRegionSafe(address);
      }
    }

    if (_isBoilerplateTitle(name)) name = '';
    return (name: name, address: address, region: region);
  }

  static bool _looksLikeContainsAddress(String text) {
    final t = text.trim();
    if (t.isEmpty) return false;
    return _addrWithNumPattern.hasMatch(t) || _addrNoNumPattern.hasMatch(t);
  }

  static String _cleanAddress(String address) {
    var result = address.trim();
    result = result.replaceFirstMapped(
      RegExp(r'^(\d{3,6})?\s*(?:台灣|臺灣)\s*'),
      (m) => m.group(1) ?? '',
    );
    result = result.replaceAll(RegExp(r'[ \t]+'), '');
    return result.trim();
  }

  static String _cleanNameFragment(String text) {
    var result = text.trim();
    result = result.replaceAll(RegExp(r'^[\s,，、;；·・|\-–—:：]+'), '');
    result = result.replaceAll(RegExp(r'[\s,，、;；·・|\-–—:：]+$'), '');
    final wrapped = RegExp(r'^[（(【\[]([^（）()【\]]+)[）)\]】]$').firstMatch(result);
    if (wrapped != null) {
      result = wrapped.group(1)!.trim();
    }
    return result;
  }

  static String _stripAddressFromName(String name, String address) {
    if (name.isEmpty || address.isEmpty) return name;
    var cleaned = name;
    final noZip = address.replaceFirst(RegExp(r'^\d{3,6}'), '').trim();
    for (final piece in [address, noZip]) {
      if (piece.length >= 6 && cleaned.contains(piece)) {
        cleaned = cleaned.replaceAll(piece, ' ');
      }
    }
    // 也移除前面可能殘留的郵遞區號或「台灣」
    cleaned = cleaned.replaceFirst(RegExp(r'^(?:\d{3,6}\s*)?(?:台灣|臺灣)\s*'), '');
    return _cleanNameFragment(cleaned);
  }

  static String _deriveRegionSafe(String address) {
    if (address.trim().isEmpty) return '';
    final normalized = _cleanAddress(address).replaceAll('臺', '台');
    final derived = deriveRegion(normalized).trim();
    if (derived.isNotEmpty) return derived;
    final derivedOrig = deriveRegion(address).trim();
    if (derivedOrig.isNotEmpty) return derivedOrig;
    final m = _regionPattern.firstMatch(normalized);
    return m?.group(0) ?? '';
  }

  MapsImportResult _merge(MapsImportResult a, MapsImportResult b) {
    // 若 a.name 夾帶地址而 b.name 是乾淨店名，優先採用乾淨的 b.name
    String name;
    if (a.name.isEmpty) {
      name = b.name;
    } else if (b.name.isNotEmpty &&
        _looksLikeContainsAddress(a.name) &&
        !_looksLikeContainsAddress(b.name)) {
      name = b.name;
    } else {
      name = a.name;
    }

    final address = a.address.isNotEmpty ? a.address : b.address;
    final region = a.region.isNotEmpty
        ? a.region
        : (b.region.isNotEmpty ? b.region : _deriveRegionSafe(address));
    final phone = a.phone.isNotEmpty ? a.phone : b.phone;
    final hours = a.hours.isNotEmpty ? a.hours : b.hours;
    final lat = a.latitude ?? b.latitude;
    final lng = a.longitude ?? b.longitude;

    return MapsImportResult(
      name: name,
      address: address,
      region: region,
      phone: phone,
      hours: hours,
      latitude: lat,
      longitude: lng,
      sourceUrl: a.sourceUrl,
      warnings: _warnings(
        name: name,
        address: address,
        phone: phone,
        hours: hours,
        lat: lat,
        lng: lng,
      ),
    );
  }

  MapsImportResult _finalizeResult(MapsImportResult raw) {
    var name = raw.name.trim();
    var address = raw.address.trim();
    var region = raw.region.trim();

    if (address.isEmpty && _looksLikeContainsAddress(name)) {
      final split = _smartSplitNameAddress(name);
      name = split.name;
      address = split.address;
      if (region.isEmpty) region = split.region;
    } else if (address.isNotEmpty) {
      address = _cleanAddress(address);
      name = _stripAddressFromName(name, address);
      if (region.isEmpty) region = _deriveRegionSafe(address);
    }

    if (_isBoilerplateTitle(name)) name = '';

    return MapsImportResult(
      name: name,
      address: address,
      region: region,
      phone: raw.phone.trim(),
      hours: raw.hours.trim(),
      latitude: raw.latitude,
      longitude: raw.longitude,
      sourceUrl: raw.sourceUrl,
      warnings: _warnings(
        name: name,
        address: address,
        phone: raw.phone.trim(),
        hours: raw.hours.trim(),
        lat: raw.latitude,
        lng: raw.longitude,
      ),
    );
  }

  static List<String> _warnings({
    required String name,
    required String address,
    String phone = '',
    String hours = '',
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
    final missingExtras = <String>[
      if (phone.isEmpty) '電話',
      if (hours.isEmpty) '營業時間',
      '分類',
    ];
    warnings.add('${missingExtras.join('、')}無法從連結可靠取得，請確認後補上。');
    return warnings;
  }

  MapsImportResult _parseShareText(
    String shareText, {
    required String sourceUrl,
  }) {
    final lines = shareText
        .split(RegExp(r'[\n\r]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && !e.startsWith('http'))
        .toList();
    var name = '';
    var address = '';
    for (final line in lines) {
      final split = _smartSplitNameAddress(line);
      if (split.address.isNotEmpty && address.isEmpty) {
        address = split.address;
        if (name.isEmpty && split.name.isNotEmpty) name = split.name;
      } else if (name.isEmpty && split.name.isNotEmpty) {
        name = split.name;
      }
    }
    // 「店名 · 地址」一行格式
    if (address.isEmpty && lines.isNotEmpty) {
      final parts = lines.first.split(RegExp(r'\s*[·・|]\s*'));
      if (parts.length > 1) {
        final split = _smartSplitNameAddress(parts.sublist(1).join(' '));
        if (split.address.isNotEmpty) {
          address = split.address;
          if (name.isEmpty || name == lines.first) name = parts.first.trim();
        }
      }
    }
    return MapsImportResult(
      name: name,
      address: address,
      region: _deriveRegionSafe(address),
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
      if (lat != null && lng != null) return;
      final parsedLat = double.tryParse(a ?? '');
      final parsedLng = double.tryParse(b ?? '');
      if (hasValidCoordinates(parsedLat, parsedLng)) {
        lat = parsedLat;
        lng = parsedLng;
      }
    }

    // !8m2!3d<lat>!4d<lng> 或 !3d<lat>!4d<lng>（同時相容 %21 編碼），取最後一組最準
    final pinMatches = RegExp(
      r'(?:!|%21)3d(-?[0-9.]+)(?:!|%21)4d(-?[0-9.]+)',
      caseSensitive: false,
    ).allMatches(text).toList();
    if (pinMatches.isNotEmpty) {
      final m = pinMatches.last;
      setCoords(m.group(1), m.group(2));
    }
    // pb 參數 !2d<lng>!3d<lat>
    if (lat == null) {
      final m = RegExp(
        r'(?:!|%21)2d(-?[0-9.]+)(?:!|%21)3d(-?[0-9.]+)',
        caseSensitive: false,
      ).firstMatch(text);
      if (m != null) setCoords(m.group(2), m.group(1));
    }
    // @<lat>,<lng>
    if (lat == null) {
      final m = RegExp(r'@(-?[0-9.]+),(-?[0-9.]+)').firstMatch(text);
      if (m != null) setCoords(m.group(1), m.group(2));
    }
    // ll / center / coordinates 參數
    for (final key in ['ll', 'center', 'coordinates']) {
      final v = uri.queryParameters[key];
      if (v != null && v.contains(',')) {
        final parts = v.split(',');
        if (parts.length >= 2) {
          setCoords(parts[0].trim(), parts[1].trim());
        }
      }
    }

    var rawText = uri.queryParameters['q'] ??
        uri.queryParameters['query'] ??
        uri.queryParameters['destination'] ??
        uri.queryParameters['daddr'] ??
        '';
    if (rawText.isEmpty) {
      final segments = uri.pathSegments;
      final dirIndex = segments.indexOf('dir');
      if (dirIndex >= 0 && dirIndex + 2 < segments.length) {
        // /maps/dir/起點/終點：優先取終點
        final dest = segments[dirIndex + 2].replaceAll('+', ' ').trim();
        if (dest.isNotEmpty &&
            !dest.startsWith('@') &&
            !dest.startsWith('data=')) {
          rawText = dest;
        }
      }
      if (rawText.isEmpty) {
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
    }
    rawText = _safeDecode(rawText).replaceAll('+', ' ').trim();
    // 支援「loc:22.62,120.31」或「22.62,120.31 (店名)」
    final coordQuery = RegExp(
      r'^(?:loc:)?(-?[0-9.]+),\s*(-?[0-9.]+)(?:\s*\(([^)]+)\))?$',
    ).firstMatch(rawText);
    if (coordQuery != null) {
      setCoords(coordQuery.group(1), coordQuery.group(2));
      rawText = coordQuery.group(3)?.trim() ?? '';
    }

    final split = _smartSplitNameAddress(rawText);
    final name = _isBoilerplateTitle(split.name) ? '' : split.name;
    final valid = hasValidCoordinates(lat, lng);
    return MapsImportResult(
      name: name,
      address: split.address,
      region: split.region,
      latitude: valid ? lat : null,
      longitude: valid ? lng : null,
      sourceUrl: sourceUrl,
      warnings: _warnings(
        name: name,
        address: split.address,
        lat: valid ? lat : null,
        lng: valid ? lng : null,
      ),
    );
  }

  /// 解析轉址頁面 meta / title / 內嵌資料（座標、電話、營業時間）
  static MapsImportResult parseMapsHtml(
    String html, {
    required String sourceUrl,
  }) {
    final pageTitle = RegExp(
      r'<title[^>]*>([^<]+)</title>',
      caseSensitive: false,
    ).firstMatch(html)?.group(1);

    final candidates = <String>[
      _extractMetaContent(html, 'itemprop', 'name') ?? '',
      _extractMetaContent(html, 'property', 'og:title') ?? '',
      _extractMetaContent(html, 'name', 'twitter:title') ?? '',
      if (pageTitle != null) _decodeEntities(pageTitle.trim()),
      _extractMetaContent(html, 'itemprop', 'description') ?? '',
      _extractMetaContent(html, 'property', 'og:description') ?? '',
      _extractMetaContent(html, 'name', 'description') ?? '',
    ];

    var name = '';
    var address = '';
    for (final text in candidates) {
      if (text.isEmpty) continue;
      // 「店名 · 811高雄市...」或「店名 - Google 地圖」
      final cleaned = text
          .replaceAll(RegExp(r'\s*[-–—|]\s*Google\s*(地圖|Maps).*$'), '')
          .trim();
      if (_isBoilerplateTitle(cleaned)) continue;

      final parts = cleaned.split(RegExp(r'\s*[·・]\s*'));
      if (parts.length > 1) {
        final first = parts.first.trim();
        final rest = parts.sublist(1).join(' ').trim();
        final restSplit = _smartSplitNameAddress(rest);
        if (name.isEmpty &&
            !_isBoilerplateTitle(first) &&
            !first.startsWith('★') &&
            !_looksLikeContainsAddress(first)) {
          name = first;
        }
        if (address.isEmpty && restSplit.address.isNotEmpty) {
          address = restSplit.address;
        }
        if (name.isEmpty && _looksLikeContainsAddress(first)) {
          final firstSplit = _smartSplitNameAddress(first);
          if (firstSplit.name.isNotEmpty) name = firstSplit.name;
          if (address.isEmpty && firstSplit.address.isNotEmpty) {
            address = firstSplit.address;
          }
        }
      } else {
        final split = _smartSplitNameAddress(cleaned);
        if (split.address.isNotEmpty) {
          if (address.isEmpty) address = split.address;
          if (name.isEmpty && !_isBoilerplateTitle(split.name)) {
            name = split.name;
          }
        } else if (name.isEmpty &&
            cleaned.isNotEmpty &&
            !cleaned.startsWith('★')) {
          name = cleaned;
        }
      }
      if (address.isEmpty) {
        final addrMatch = _addrWithNumPattern.firstMatch(text);
        if (addrMatch != null) {
          address = _cleanAddress(addrMatch.group(0)!);
        }
      }
    }
    if (address.isNotEmpty) {
      name = _stripAddressFromName(name, address);
    }
    if (_isBoilerplateTitle(name)) name = '';

    double? lat;
    double? lng;
    void setCoords(String? a, String? b) {
      if (lat != null && lng != null) return;
      final parsedLat = double.tryParse(a ?? '');
      final parsedLng = double.tryParse(b ?? '');
      if (hasValidCoordinates(parsedLat, parsedLng)) {
        lat = parsedLat;
        lng = parsedLng;
      }
    }

    final pinMatches = RegExp(
      r'(?:!|%21)3d(-?[0-9.]+)(?:!|%21)4d(-?[0-9.]+)',
      caseSensitive: false,
    ).allMatches(html).toList();
    if (pinMatches.isNotEmpty) {
      setCoords(pinMatches.last.group(1), pinMatches.last.group(2));
    }
    if (lat == null) {
      final m = RegExp(r'center=(-?[0-9.]+)%2C(-?[0-9.]+)', caseSensitive: false)
              .firstMatch(html) ??
          RegExp(r'center=(-?[0-9.]+),(-?[0-9.]+)').firstMatch(html);
      if (m != null) setCoords(m.group(1), m.group(2));
    }
    // Google Maps 內嵌 JSON 常見格式：[null,null,22.623456,120.312345]
    if (lat == null) {
      final m = RegExp(
        r'\[null,null,(-?[0-9]{1,2}\.[0-9]{4,}),(-?[0-9]{1,3}\.[0-9]{4,})\]',
      ).firstMatch(html);
      if (m != null) setCoords(m.group(1), m.group(2));
    }

    final phone = _extractPhoneFromHtml(html);
    final hours = _extractHoursFromHtml(html);

    final valid = hasValidCoordinates(lat, lng);
    return MapsImportResult(
      name: name,
      address: address,
      region: _deriveRegionSafe(address),
      phone: phone,
      hours: hours,
      latitude: valid ? lat : null,
      longitude: valid ? lng : null,
      sourceUrl: sourceUrl,
      warnings: const [],
    );
  }

  /// 盡力從 Google Maps HTML 內嵌資料抓台灣市話／手機（嚴格比對，找不到留空）
  static String _extractPhoneFromHtml(String html) {
    // 1. tel: 連結（最可靠）
    final telMatch = RegExp(
      r'tel:(\+?886[- ]?\d{1,2}[- ]?\d{3,4}[- ]?\d{3,4}|0\d{1,2}[- ]?\d{3,4}[- ]?\d{3,4})',
    ).firstMatch(html);
    if (telMatch != null) {
      return _normalizeTaiwanPhone(telMatch.group(1)!);
    }
    // 2. 內嵌 JSON 字串中的標準台灣電話格式，例如 "07 746 1234"、"07-746-1234"、"0912 345 678"
    final jsonPhoneMatch = RegExp(
      r'''(?:\\"|")(09\d{2}[ -]\d{3}[ -]\d{3}|0[2-8][ -]\d{3,4}[ -]\d{4}|0[3-8]\d[ -]\d{3}[ -]\d{3,4}|\+886[ -]\d{1,2}[ -]\d{3,4}[ -]\d{3,4})(?:\\"|")''',
    ).firstMatch(html);
    if (jsonPhoneMatch != null) {
      return _normalizeTaiwanPhone(jsonPhoneMatch.group(1)!);
    }
    return '';
  }

  static String _normalizeTaiwanPhone(String raw) {
    var text = raw.trim().replaceAll(RegExp(r'\s+'), '-');
    if (text.startsWith('+886-')) {
      text = '0${text.substring(5)}';
    } else if (text.startsWith('+886')) {
      text = '0${text.substring(4)}';
    } else if (text.startsWith('886-')) {
      text = '0${text.substring(4)}';
    }
    return text.replaceAll(RegExp(r'-+'), '-');
  }

  /// 盡力從 Google Maps 內嵌資料抓營業時間（找不到留空不猜測）
  static String _extractHoursFromHtml(String html) {
    // 常見格式：["星期一",1,[...],["11:00–21:00"]] 或 轉義引號版本
    final unescaped = html.replaceAll(r'\"', '"');
    final dayMatches = RegExp(
      r'"(星期[一二三四五六日])"\s*,\s*\d\s*,\s*\[[^\]]*\]\s*,\s*\[\s*"([^"]{2,40})"',
    ).allMatches(unescaped);
    final entries = <String>[];
    final seenDays = <String>{};
    for (final m in dayMatches) {
      final day = m.group(1)!;
      final time = _decodeEntities(m.group(2)!.trim());
      if (seenDays.add(day)) {
        entries.add('$day $time');
      }
    }
    if (entries.isNotEmpty) {
      return entries.join('；');
    }
    return '';
  }

  static bool _isBoilerplateTitle(String text) {
    final lower = text.trim().toLowerCase();
    if (lower.isEmpty) return true;
    return lower == 'google' ||
        lower == 'google 地圖' ||
        lower == 'google maps' ||
        lower.startsWith('before you continue') ||
        lower.startsWith('繼續使用 google') ||
        lower.startsWith('sign in') ||
        lower.startsWith('登入') ||
        lower == 'redirecting' ||
        lower == 'moved temporarily';
  }

  static String _safeDecode(String value) {
    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  static String _decodeEntities(String text) {
    var decoded = text
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&middot;', '·')
        .replaceAll('&#183;', '·')
        .replaceAll(r'\u2013', '–')
        .replaceAll(r'\u2014', '—');
    decoded = decoded.replaceAllMapped(
      RegExp(r'&#x([0-9a-fA-F]+);'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );
    decoded = decoded.replaceAllMapped(
      RegExp(r'&#([0-9]+);'),
      (m) => String.fromCharCode(int.parse(m.group(1)!)),
    );
    return decoded;
  }
}
