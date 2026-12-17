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

  /// true 表示座標僅來自地圖視角中心（@lat,lng），非店家精準圖釘；
  /// 合併時若有精準圖釘座標（!8m2!3d!4d 或 staticmap）會自動覆蓋。
  final bool isViewportCoordinate;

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
    this.isViewportCoordinate = false,
  });

  bool get hasAnyInfo =>
      name.isNotEmpty ||
      address.isNotEmpty ||
      phone.isNotEmpty ||
      hours.isNotEmpty ||
      hasValidCoordinates(latitude, longitude);
}

class MapsImportException implements Exception {
  final String message;
  const MapsImportException(this.message);
  @override
  String toString() => message;
}

/// Google 地圖分享連結匯入（免 API key：支援 WebView 完整解析、依地址修正與 HTTP 快速備援）。
///
/// 資料來源依序：WebView 完整渲染頁面的最終網址與 Google 地圖店家卡片 DOM
/// （店名、地址、電話、營業時間、精準圖釘座標），
/// 或 HTTP 手動追蹤轉址鏈的每一跳網址、目標頁面 meta/title/單店靜態圖座標、
/// 以及分享文字本身（iPhone/Android 分享常含店名＋地址＋連結）。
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

  /// 從使用者貼上的文字中抽出並驗證 Google 地圖連結與其餘分享文字。
  static ({String url, String shareText}) extractUrlAndShareText(String text) {
    // 僅還原同一行內被水平空白斷開的短連結，避免跨換行誤把下一行郵遞區號/店名黏進網址
    var normalized = text.replaceAllMapped(
      RegExp(r'(maps\.app\.goo\.gl/[A-Za-z0-9_-]+)[ \t]+(\?[^\s]*)'),
      (m) => '${m.group(1)}${m.group(2)}',
    );
    normalized = normalized.replaceAllMapped(
      RegExp(
        r'(maps\.app\.goo\.gl/([A-Za-z0-9_-]{1,14}))[ \t]+([A-Za-z0-9_-]+(?:\?[^\s]*)?)(?=\s|$)',
      ),
      (m) => '${m.group(1)}${m.group(3)}',
    );

    final match = _urlPattern.firstMatch(normalized.trim());
    if (match == null) {
      throw const MapsImportException(
        '找不到連結。請在 Google 地圖打開店家，按「分享」複製連結，'
        '整段貼上（連同店名地址一起貼也可以）。',
      );
    }
    final url = match.group(0)!.replaceAll(RegExp(r'[)\]」』。.,，]+$'), '');
    if (!isGoogleMapsUrl(url)) {
      throw const MapsImportException(
        '這不是 Google 地圖連結。請在 Google 地圖按「分享」複製連結再貼上；'
        '若是店家官網或部落格連結，請改用手動填寫。',
      );
    }
    final shareText = normalized.replaceAll(match.group(0)!, '').trim();
    return (url: url, shareText: shareText);
  }

  /// 建立以地址查詢 Google 地圖的標準網址。
  static String buildAddressSearchUrl(String address) {
    return Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': address.trim(),
    }).toString();
  }

  /// 將 WebView 渲染完成後擷取的網址與頁面 DOM 資料整合清理成標準 MapsImportResult。
  ///
  /// - [allowTitleFallback]：僅在確認位於 Google 地圖單店頁面時才允許用網頁標題補店名，
  ///   避免把搜尋頁或一般網頁的抬頭誤當成店名。
  /// - [searchedAddress]：若為「依地址修正」模式，避免把搜尋地址本身誤認成店名。
  static MapsImportResult buildResultFromWebView({
    required String sourceUrl,
    required String finalUrl,
    String shareText = '',
    String rawName = '',
    String rawAddress = '',
    String rawPhone = '',
    String rawHours = '',
    String pageTitle = '',
    String ogTitle = '',
    String ogImage = '',
    String canonicalUrl = '',
    String pinUrl = '',
    bool allowTitleFallback = true,
    String searchedAddress = '',
  }) {
    MapsImportResult? merged;
    void mergeIn(MapsImportResult candidate) {
      merged = merged == null ? candidate : _mergeStatic(merged!, candidate);
    }

    // 1. 先從 Google 地圖店家卡片 DOM 擷取的結構化欄位建立結果（最可靠，絕非網頁抬頭）
    final domNameRaw = rawName.trim();
    final domAddrRaw = _cleanDomAddress(rawAddress);
    final domNameSplit = _smartSplitNameAddress(domNameRaw);
    final domAddrSplit = _smartSplitNameAddress(domAddrRaw);

    var domName = '';
    if (!_isBoilerplateTitle(domNameSplit.name)) {
      domName = domNameSplit.name;
    } else if (domNameSplit.address.isEmpty &&
        !_isBoilerplateTitle(domNameRaw) &&
        !_looksLikePureAddress(domNameRaw)) {
      // 只有當 domNameRaw 本身不是純地址時才採信，避免把門牌頁的 h1 地址填成店名
      domName = domNameRaw;
    }

    var domAddr = domAddrSplit.address.isNotEmpty
        ? domAddrSplit.address
        : (domAddrRaw.isNotEmpty ? domAddrRaw : domNameSplit.address);
    if (domName.isEmpty &&
        domAddrSplit.name.isNotEmpty &&
        !_looksLikePureAddress(domAddrSplit.name)) {
      domName = domAddrSplit.name;
    }

    if (searchedAddress.trim().isNotEmpty &&
        _isSameAsAddress(domName, searchedAddress)) {
      domName = '';
    }

    final domPhone = _cleanDomPhone(rawPhone);
    final domHours = _cleanDomHours(rawHours);

    mergeIn(
      MapsImportResult(
        name: domName,
        address: domAddr,
        region: _deriveRegionSafe(domAddr),
        phone: domPhone,
        hours: domHours,
        latitude: null,
        longitude: null,
        sourceUrl: sourceUrl,
        warnings: const [],
      ),
    );

    // 2. 解析最終網址與頁面內找到的 pinUrl / canonicalUrl（取得精準 !8m2!3d!4d 座標與補缺）
    for (final candidateUrl in [finalUrl, pinUrl, canonicalUrl, sourceUrl]) {
      final uri = Uri.tryParse(candidateUrl.trim());
      if (uri != null && uri.hasScheme) {
        final parsed = parseMapsUrl(uri, sourceUrl: sourceUrl);
        final filteredName = (searchedAddress.trim().isNotEmpty &&
                _isSameAsAddress(parsed.name, searchedAddress))
            ? ''
            : parsed.name;
        mergeIn(
          MapsImportResult(
            name: filteredName,
            address: parsed.address,
            region: parsed.region,
            latitude: parsed.latitude,
            longitude: parsed.longitude,
            sourceUrl: parsed.sourceUrl,
            warnings: parsed.warnings,
            isViewportCoordinate: parsed.isViewportCoordinate,
          ),
        );
      }
    }

    // 3. 若 og:image 為高倍率 staticmap，可用作座標備援
    if (ogImage.toLowerCase().contains('staticmap')) {
      final coords = _parseStaticMapCoords(ogImage);
      if (coords != null) {
        final lat = double.tryParse(coords.lat);
        final lng = double.tryParse(coords.lng);
        if (_isUsableCoordinates(lat, lng)) {
          mergeIn(
            MapsImportResult(
              name: '',
              address: '',
              region: '',
              latitude: lat,
              longitude: lng,
              sourceUrl: sourceUrl,
              warnings: const [],
            ),
          );
        }
      }
    }

    // 4. 僅在允許時，才用 Google 地圖頁面的 og:title / document.title 補缺（並排除網頁文章抬頭與搜尋頁抬頭）
    if (allowTitleFallback) {
      for (final titleText in [ogTitle, pageTitle]) {
        final cleaned = _stripGoogleSuffix(titleText);
        if (cleaned.isEmpty ||
            _isBoilerplateTitle(cleaned) ||
            _looksLikeWebpageHeadline(cleaned)) {
          continue;
        }
        final parts = cleaned.split(RegExp(r'\s*[·・]\s*'));
        if (parts.length > 1) {
          final first = parts.first.trim();
          final restSplit = _smartSplitNameAddress(parts.sublist(1).join(' '));
          final validFirst = (!_isBoilerplateTitle(first) &&
                  !_looksLikePureAddress(first) &&
                  !(searchedAddress.trim().isNotEmpty &&
                      _isSameAsAddress(first, searchedAddress)))
              ? first
              : '';
          mergeIn(
            MapsImportResult(
              name: validFirst,
              address: restSplit.address,
              region: restSplit.region,
              latitude: null,
              longitude: null,
              sourceUrl: sourceUrl,
              warnings: const [],
            ),
          );
        } else {
          final split = _smartSplitNameAddress(cleaned);
          final validName = (!_isBoilerplateTitle(split.name) &&
                  !_looksLikePureAddress(split.name) &&
                  !(searchedAddress.trim().isNotEmpty &&
                      _isSameAsAddress(split.name, searchedAddress)))
              ? split.name
              : '';
          mergeIn(
            MapsImportResult(
              name: validName,
              address: split.address,
              region: split.region,
              latitude: null,
              longitude: null,
              sourceUrl: sourceUrl,
              warnings: const [],
            ),
          );
        }
      }
    }

    // 5. 再用分享文字補缺
    if (shareText.trim().isNotEmpty) {
      mergeIn(_parseShareTextStatic(shareText, sourceUrl: sourceUrl));
    }

    return _finalizeResultStatic(merged!, searchedAddress: searchedAddress);
  }

  static bool _looksLikePureAddress(String text) {
    final t = text.trim();
    if (t.isEmpty) return false;
    final match = _addrWithNumPattern.firstMatch(t) ??
        _addrNoNumPattern.firstMatch(t);
    if (match == null) return false;
    final rest =
        (t.substring(0, match.start) + t.substring(match.end)).trim();
    final cleanedRest = rest
        .replaceAll(RegExp(r'^[\s,，、;；·・|\-–—:：()（）]+'), '')
        .replaceAll(RegExp(r'[\s,，、;；·・|\-–—:：()（）]+$'), '')
        .replaceAll(RegExp(r'^(?:\d{3,6}|台灣|臺灣)+$'), '')
        .trim();
    return cleanedRest.isEmpty;
  }

  static bool _isSameAsAddress(String candidate, String address) {
    final a = _normalizeForCompare(candidate);
    final b = _normalizeForCompare(address);
    if (a.isEmpty || b.isEmpty) return false;
    return a == b || (a.length >= 6 && b.contains(a));
  }

  static String _normalizeForCompare(String text) {
    var t = text.trim().replaceAll('臺', '台');
    t = t.replaceFirst(RegExp(r'^\d{3,6}\s*'), '');
    t = t.replaceFirst(RegExp(r'^(?:台灣)\s*'), '');
    return t.replaceAll(RegExp(r'[\s,，、;；·・\-–—]+'), '').toLowerCase();
  }

  /// 過濾明顯屬於部落格／媒體文章抬頭而非單店店名的長標題。
  static bool _looksLikeWebpageHeadline(String text) {
    final t = text.trim();
    if (t.length >= 34 &&
        (t.contains('｜') ||
            t.contains('！') ||
            t.contains('必吃') ||
            t.contains('推薦') ||
            t.contains('食記') ||
            t.contains('懶人包') ||
            t.contains('攻略'))) {
      return true;
    }
    return false;
  }

  static String _stripGoogleSuffix(String text) {
    return text
        .replaceAll(
          RegExp(
            r'\s*[-–—|]\s*Google\s*(地圖|Maps|搜尋|Search).*$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  static String _cleanDomAddress(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return '';
    text = text.replaceFirst(
      RegExp(r'^(?:地址|Address)\s*[:：]\s*', caseSensitive: false),
      '',
    );
    text = text.replaceAll(RegExp(r'[\uE000-\uF8FF]'), '').trim();
    text = text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    return text;
  }

  static String _cleanDomPhone(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return '';
    text = text.replaceFirst(
      RegExp(r'^(?:phone:tel:|tel:|電話|Phone)\s*[:：]?\s*', caseSensitive: false),
      '',
    );
    text = text.replaceAll(RegExp(r'[\uE000-\uF8FF]'), '').trim();
    final match = RegExp(
      r'(\+?886[- ]?\d{1,2}[- ]?\d{3,4}[- ]?\d{3,4}|0\d{1,2}[- ]?\d{3,4}[- ]?\d{3,4})',
    ).firstMatch(text);
    if (match != null) {
      return _normalizeTaiwanPhone(match.group(1)!);
    }
    return '';
  }

  static String _cleanDomHours(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return '';
    text = text.replaceAll(RegExp(r'[\uE000-\uF8FF]'), '');
    text = text.replaceFirst(
      RegExp(r'^(?:營業時間|Hours)\s*[:：]\s*', caseSensitive: false),
      '',
    );
    text = text.replaceAll(
      RegExp(
        r'隱藏本週營業時間|查看本週營業時間|建議修改時間|Hide open hours for the week|Suggest new hours',
      ),
      '',
    );
    text = text.replaceAll(RegExp(r'\s*[;；]\s*'), '；');
    text = text.replaceAll(RegExp(r'[\r\n]+'), '；');
    text = text.replaceAll(RegExp(r'\s{2,}'), ' ');
    text = text.replaceAll(RegExp(r'；{2,}'), '；');
    text = text.replaceAll(RegExp(r'^[；、,.\s]+|[；、,.\s]+$'), '');
    if (text.length > 260) {
      text = text.substring(0, 260).trim();
    }
    return text;
  }

  Future<MapsImportResult> importFromText(String text) async {
    final extracted = extractUrlAndShareText(text);
    final url = extracted.url;
    final shareText = extracted.shareText;

    final initialUri = Uri.parse(url);
    final initialParsed = parseMapsUrl(initialUri, sourceUrl: url);

    final isShort = _isShortUrl(initialUri);
    final needsFetch = isShort ||
        initialUri.queryParameters.containsKey('cid') ||
        initialUri.queryParameters.containsKey('query_place_id') ||
        initialUri.queryParameters.containsKey('ftid') ||
        initialParsed.name.isEmpty ||
        initialParsed.address.isEmpty ||
        !_isUsableCoordinates(
          initialParsed.latitude,
          initialParsed.longitude,
        ) ||
        initialParsed.isViewportCoordinate;

    MapsImportResult? merged;
    void mergeIn(MapsImportResult candidate) {
      merged = merged == null ? candidate : _mergeStatic(merged!, candidate);
    }

    var resolvedBody = '';
    if (needsFetch) {
      final resolved = await _resolve(initialUri);
      resolvedBody = resolved.body;
      for (final uri in resolved.uris.reversed) {
        mergeIn(parseMapsUrl(uri, sourceUrl: url));
      }
    }
    mergeIn(initialParsed);

    var result = merged!;

    if (resolvedBody.isNotEmpty) {
      for (final extra in _extractExtraUrls(resolvedBody)) {
        final extraUri = Uri.tryParse(_decodeEntities(extra));
        if (extraUri != null) {
          result = _mergeStatic(result, parseMapsUrl(extraUri, sourceUrl: url));
        }
      }
      result = _mergeStatic(result, parseMapsHtml(resolvedBody, sourceUrl: url));
    }

    if (shareText.isNotEmpty &&
        (result.name.isEmpty || result.address.isEmpty)) {
      result = _mergeStatic(
        result,
        _parseShareTextStatic(shareText, sourceUrl: url),
      );
    }

    result = _finalizeResultStatic(result);

    if (result.name.isEmpty &&
        result.address.isEmpty &&
        !_isUsableCoordinates(result.latitude, result.longitude)) {
      throw const MapsImportException(
        '這個連結裡抓不到店名、地址或座標（有些分享連結只帶地點編號，'
        '手機網路也可能擋下轉址）。請改這樣做：在 Google 地圖打開店家，'
        '把店名和地址複製貼到表單，或長按地圖複製座標貼到座標欄位。',
      );
    }
    return result;
  }

  static bool _isUsableCoordinates(double? lat, double? lng) {
    if (!hasValidCoordinates(lat, lng)) return false;
    if (lat!.abs() < 0.0001 && lng!.abs() < 0.0001) return false;
    return true;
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
    final isGoogle = host == 'google.com' ||
        host.startsWith('google.') ||
        host.startsWith('www.google.');
    return isGoogle && uri.path.startsWith('/maps');
  }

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
    final wrapped =
        RegExp(r'^[（(【\[]([^（）()【\]]+)[）)\]】]$').firstMatch(result);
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
    cleaned =
        cleaned.replaceFirst(RegExp(r'^(?:\d{3,6}\s*)?(?:台灣|臺灣)\s*'), '');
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

  static MapsImportResult _mergeStatic(MapsImportResult a, MapsImportResult b) {
    final aValidName = a.name.isNotEmpty && !_isBoilerplateTitle(a.name);
    final bValidName = b.name.isNotEmpty && !_isBoilerplateTitle(b.name);
    String name;
    if (!aValidName) {
      name = bValidName ? b.name : '';
    } else if (bValidName &&
        (_looksLikeContainsAddress(a.name) || _looksLikeWebpageHeadline(a.name)) &&
        !_looksLikeContainsAddress(b.name) &&
        !_looksLikeWebpageHeadline(b.name)) {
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

    final aHasCoords = _isUsableCoordinates(a.latitude, a.longitude);
    final bHasCoords = _isUsableCoordinates(b.latitude, b.longitude);
    double? lat;
    double? lng;
    var isViewport = false;
    if (aHasCoords && !a.isViewportCoordinate) {
      lat = a.latitude;
      lng = a.longitude;
      isViewport = false;
    } else if (bHasCoords && !b.isViewportCoordinate) {
      lat = b.latitude;
      lng = b.longitude;
      isViewport = false;
    } else if (aHasCoords) {
      lat = a.latitude;
      lng = a.longitude;
      isViewport = a.isViewportCoordinate;
    } else if (bHasCoords) {
      lat = b.latitude;
      lng = b.longitude;
      isViewport = b.isViewportCoordinate;
    }

    return MapsImportResult(
      name: name,
      address: address,
      region: region,
      phone: phone,
      hours: hours,
      latitude: lat,
      longitude: lng,
      sourceUrl: a.sourceUrl,
      isViewportCoordinate: isViewport,
      warnings: _warnings(
        name: name,
        address: address,
        phone: phone,
        hours: hours,
        lat: lat,
        lng: lng,
        isViewport: isViewport,
      ),
    );
  }

  static MapsImportResult _finalizeResultStatic(
    MapsImportResult raw, {
    String searchedAddress = '',
  }) {
    var name = _stripGoogleSuffix(raw.name.trim());
    var address = raw.address.trim();
    var region = raw.region.trim();

    if (_isBoilerplateTitle(name)) name = '';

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

    if (_isBoilerplateTitle(name) ||
        _looksLikePureAddress(name) ||
        (searchedAddress.trim().isNotEmpty &&
            _isSameAsAddress(name, searchedAddress))) {
      name = '';
    }

    final usableCoords = _isUsableCoordinates(raw.latitude, raw.longitude);
    final lat = usableCoords ? raw.latitude : null;
    final lng = usableCoords ? raw.longitude : null;
    final isViewport = usableCoords && raw.isViewportCoordinate;

    return MapsImportResult(
      name: name,
      address: address,
      region: region,
      phone: raw.phone.trim(),
      hours: raw.hours.trim(),
      latitude: lat,
      longitude: lng,
      sourceUrl: raw.sourceUrl,
      isViewportCoordinate: isViewport,
      warnings: _warnings(
        name: name,
        address: address,
        phone: raw.phone.trim(),
        hours: raw.hours.trim(),
        lat: lat,
        lng: lng,
        isViewport: isViewport,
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
    bool isViewport = false,
  }) {
    final warnings = <String>[];
    if (name.isEmpty) warnings.add('連結裡找不到店名，請手動填寫。');
    if (address.isEmpty) {
      warnings.add('連結裡找不到地址，請手動補地址，儲存時有地址會自動定位。');
    }
    if (_isUsableCoordinates(lat, lng)) {
      warnings.add(
        isViewport
            ? '已填入地圖視角座標（可能略有偏差），儲存後建議核對位置。'
            : '已填入精準座標（緯度／經度）。',
      );
    } else {
      warnings.add('連結裡沒有可用座標，儲存時會依地址自動定位，定位不到可手動填座標。');
    }
    final filledExtras = <String>[
      if (phone.isNotEmpty) '電話',
      if (hours.isNotEmpty) '營業時間',
    ];
    if (filledExtras.isNotEmpty) {
      warnings.add('已帶入${filledExtras.join('、')}，請確認無誤。');
    }
    final missingExtras = <String>[
      if (phone.isEmpty) '電話',
      if (hours.isEmpty) '營業時間',
      '分類',
    ];
    warnings.add('${missingExtras.join('、')}請確認或手動補上。');
    return warnings;
  }

  static MapsImportResult _parseShareTextStatic(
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
      name: _isBoilerplateTitle(name) ? '' : name,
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
    final isDirUrl = uri.pathSegments.contains('dir');
    double? lat;
    double? lng;
    var isViewport = false;

    void setCoords(String? a, String? b, {bool viewport = false}) {
      if (lat != null && lng != null) return;
      final parsedLat = double.tryParse(a ?? '');
      final parsedLng = double.tryParse(b ?? '');
      if (_isUsableCoordinates(parsedLat, parsedLng)) {
        lat = parsedLat;
        lng = parsedLng;
        isViewport = viewport;
      }
    }

    final exactPinMatches = RegExp(
      r'(?:!|%21)8m2(?:!|%21)3d(-?[0-9.]+)(?:!|%21)4d(-?[0-9.]+)',
      caseSensitive: false,
    ).allMatches(text).toList();
    if (exactPinMatches.isNotEmpty) {
      final m = isDirUrl ? exactPinMatches.last : exactPinMatches.first;
      setCoords(m.group(1), m.group(2));
    }

    if (lat == null) {
      final pinMatches = RegExp(
        r'(?:!|%21)3d(-?[0-9.]+)(?:!|%21)4d(-?[0-9.]+)',
        caseSensitive: false,
      ).allMatches(text).toList();
      if (pinMatches.isNotEmpty) {
        final m = isDirUrl ? pinMatches.last : pinMatches.first;
        setCoords(m.group(1), m.group(2));
      }
    }

    if (lat == null) {
      final m = RegExp(
        r'(?:!|%21)2d(-?[0-9.]+)(?:!|%21)3d(-?[0-9.]+)',
        caseSensitive: false,
      ).firstMatch(text);
      if (m != null) setCoords(m.group(2), m.group(1));
    }

    for (final key in ['ll', 'center', 'coordinates']) {
      if (lat != null) break;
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
    final coordQuery = RegExp(
      r'^(?:loc:)?(-?[0-9.]+),\s*(-?[0-9.]+)(?:\s*\(([^)]+)\))?$',
    ).firstMatch(rawText);
    if (coordQuery != null) {
      setCoords(coordQuery.group(1), coordQuery.group(2));
      rawText = coordQuery.group(3)?.trim() ?? '';
    }

    if (lat == null) {
      final m = RegExp(r'@(-?[0-9.]+),(-?[0-9.]+)').firstMatch(text);
      if (m != null) setCoords(m.group(1), m.group(2), viewport: true);
    }

    final split = _smartSplitNameAddress(rawText);
    final name = _isBoilerplateTitle(split.name) ? '' : split.name;
    final valid = _isUsableCoordinates(lat, lng);
    return MapsImportResult(
      name: name,
      address: split.address,
      region: split.region,
      latitude: valid ? lat : null,
      longitude: valid ? lng : null,
      sourceUrl: sourceUrl,
      isViewportCoordinate: valid && isViewport,
      warnings: _warnings(
        name: name,
        address: split.address,
        lat: valid ? lat : null,
        lng: valid ? lng : null,
        isViewport: valid && isViewport,
      ),
    );
  }

  /// 解析轉址頁面 meta / title / 單店靜態圖座標（絕不拿 description 當店名，也不亂抓頁面雜訊座標）
  static MapsImportResult parseMapsHtml(
    String html, {
    required String sourceUrl,
  }) {
    final pageTitle = RegExp(
      r'<title[^>]*>([^<]+)</title>',
      caseSensitive: false,
    ).firstMatch(html)?.group(1);

    final titleCandidates = <String>[
      _extractMetaContent(html, 'itemprop', 'name') ?? '',
      _extractMetaContent(html, 'property', 'og:title') ?? '',
      _extractMetaContent(html, 'name', 'twitter:title') ?? '',
      if (pageTitle != null) _decodeEntities(pageTitle.trim()),
    ];

    final descriptionCandidates = <String>[
      _extractMetaContent(html, 'itemprop', 'description') ?? '',
      _extractMetaContent(html, 'property', 'og:description') ?? '',
      _extractMetaContent(html, 'name', 'description') ?? '',
    ];

    var name = '';
    var address = '';
    for (final text in titleCandidates) {
      if (text.isEmpty) continue;
      final cleaned = _stripGoogleSuffix(text);
      if (_isBoilerplateTitle(cleaned) || _looksLikeWebpageHeadline(cleaned)) {
        continue;
      }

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

    if (address.isEmpty) {
      for (final desc in descriptionCandidates) {
        if (desc.isEmpty || _isBoilerplateTitle(desc)) continue;
        final addrMatch = _addrWithNumPattern.firstMatch(desc);
        if (addrMatch != null) {
          address = _cleanAddress(addrMatch.group(0)!);
          break;
        }
      }
    }

    if (address.isNotEmpty) {
      name = _stripAddressFromName(name, address);
    }
    if (_isBoilerplateTitle(name) || _looksLikePureAddress(name)) name = '';

    double? lat;
    double? lng;
    void setCoords(String? a, String? b) {
      if (lat != null && lng != null) return;
      final parsedLat = double.tryParse(a ?? '');
      final parsedLng = double.tryParse(b ?? '');
      if (_isUsableCoordinates(parsedLat, parsedLng)) {
        lat = parsedLat;
        lng = parsedLng;
      }
    }

    for (final imgUrl in [
      _extractMetaContent(html, 'itemprop', 'image'),
      _extractMetaContent(html, 'property', 'og:image'),
    ]) {
      if (lat != null) break;
      if (imgUrl == null || !imgUrl.toLowerCase().contains('staticmap')) {
        continue;
      }
      final coords = _parseStaticMapCoords(imgUrl);
      if (coords != null) setCoords(coords.lat, coords.lng);
    }

    if (lat == null) {
      final m = RegExp(
        r'(?:!|%21)8m2(?:!|%21)3d(-?[0-9.]+)(?:!|%21)4d(-?[0-9.]+)',
        caseSensitive: false,
      ).firstMatch(html);
      if (m != null) setCoords(m.group(1), m.group(2));
    }

    if (lat == null) {
      final staticMatch = RegExp(
        r'https?://[^"\x27\s<>]*staticmap[^"\x27\s<>]*',
        caseSensitive: false,
      ).firstMatch(html);
      if (staticMatch != null) {
        final coords = _parseStaticMapCoords(
          _decodeEntities(staticMatch.group(0)!),
        );
        if (coords != null) setCoords(coords.lat, coords.lng);
      }
    }

    final phone = _extractPhoneFromHtml(html);
    final hours = _extractHoursFromHtml(html);

    final valid = _isUsableCoordinates(lat, lng);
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

  static ({String lat, String lng})? _parseStaticMapCoords(String url) {
    final zoomMatch =
        RegExp(r'[?&]zoom=(\d+)', caseSensitive: false).firstMatch(url);
    if (zoomMatch != null) {
      final zoom = int.tryParse(zoomMatch.group(1)!);
      if (zoom != null && zoom <= 8) return null;
    }
    final markerMatch = RegExp(
      r'markers=[^&]*?(?:%7C|\|)(-?[0-9.]+)(?:%2C|,)(-?[0-9.]+)',
      caseSensitive: false,
    ).firstMatch(url);
    if (markerMatch != null) {
      return (lat: markerMatch.group(1)!, lng: markerMatch.group(2)!);
    }
    final centerMatch = RegExp(
      r'center=(-?[0-9.]+)(?:%2C|,)(-?[0-9.]+)',
      caseSensitive: false,
    ).firstMatch(url);
    if (centerMatch != null) {
      return (lat: centerMatch.group(1)!, lng: centerMatch.group(2)!);
    }
    return null;
  }

  static String _extractPhoneFromHtml(String html) {
    final telMatch = RegExp(
      r'tel:(\+?886[- ]?\d{1,2}[- ]?\d{3,4}[- ]?\d{3,4}|0\d{1,2}[- ]?\d{3,4}[- ]?\d{3,4})',
    ).firstMatch(html);
    if (telMatch != null) {
      return _normalizeTaiwanPhone(telMatch.group(1)!);
    }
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

  static String _extractHoursFromHtml(String html) {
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
    const exact = {
      'google',
      'google 地圖',
      'google maps',
      'google 搜尋',
      'google search',
      'maps',
      '結果',
      '搜尋結果',
      'results',
      'search results',
      '無障礙連結',
      'accessibility links',
      'redirecting',
      'moved temporarily',
      'before you continue',
    };
    if (exact.contains(lower)) return true;
    const prefixes = [
      'before you continue',
      '繼續使用 google',
      'sign in',
      '登入',
      'find local businesses',
      '探索在地商家',
      '利用 google 地圖',
      '在 google 地圖上',
    ];
    for (final p in prefixes) {
      if (lower.startsWith(p)) return true;
    }
    const substrings = [
      'find local businesses',
      'view maps and get driving directions',
      'get driving directions in google maps',
      '探索在地商家、查看地圖或規劃行車路線',
      '查看地圖或規劃行車路線',
    ];
    for (final s in substrings) {
      if (lower.contains(s)) return true;
    }
    return false;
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
