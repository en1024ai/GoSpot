import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/place.dart';
import '../models/web_import.dart';

class WebImportNotConfiguredException implements Exception {
  final String message;
  const WebImportNotConfiguredException([
    this.message = '尚未填寫 Gemini API key。',
  ]);

  @override
  String toString() => message;
}

class WebImportException implements Exception {
  final String message;
  const WebImportException(this.message);

  @override
  String toString() => message;
}

/// 網路匯入 service 介面。
///
/// App 版用使用者自己填的 Gemini API key，透過 Gemini API 的
/// Google Search grounding 搜尋公開介紹，再整理成候選清單。
/// key 只存在手機本機（見 StorageService），不會寫進程式碼。
abstract class WebImportService {
  Future<List<WebImportCandidate>> collect(
    WebImportRequest request, {
    String apiKey = '',
    void Function(String message)? onProgress,
  });

  /// 最近一次收集的補充說明（例如自動放寬了搜尋條件），沒有則 null
  String? get lastCollectNote => null;
}

/// 用 Gemini API + Google Search grounding 收集公開介紹。
///
/// 依 Google 官方文件（2026-12 查證）：
/// - 端點：POST https://generativelanguage.googleapis.com/v1beta/interactions
/// - 標頭：x-goog-api-key、Api-Revision: 2026-05-20
/// - 工具：tools: [{"type": "google_search"}]
/// - 模型：gemini-4-hydrogen（免費層可用、支援 grounding）
/// 若 Interactions API 回 404/400，自動改用經典 generateContent 格式重試一次。
class GeminiWebImportService implements WebImportService {
  GeminiWebImportService({http.Client? client, this.model = defaultModel})
    : _client = client ?? http.Client();

  static const String defaultModel = 'gemini-4-hydrogen';
  static const String _interactionsUrl =
      'https://generativelanguage.googleapis.com/v1beta/interactions';

  final http.Client _client;
  final String model;

  @override
  String? get lastCollectNote => null;

  @override
  Future<List<WebImportCandidate>> collect(
    WebImportRequest request, {
    String apiKey = '',
    void Function(String message)? onProgress,
  }) async {
    onProgress?.call('AI 模式搜尋中，約需 30 秒到 2 分鐘，請不要關閉 App…');
    final key = apiKey.trim();
    if (key.isEmpty) {
      throw const WebImportNotConfiguredException(
        '還沒填 Gemini API key。請先在上方欄位貼上你的 key 再按開始收集；'
        '還沒有 key 的話，到 Google AI Studio（aistudio.google.com）'
        '登入後點「Get API key」免費申請。',
      );
    }
    final prompt = buildGeminiPrompt(request);
    late final String text;
    try {
      text = await _callInteractions(prompt, key);
    } on _RetryWithGenerateContent {
      text = await _callGenerateContent(prompt, key);
    }
    final candidates = parseGeminiCandidates(text, request);
    if (candidates.isEmpty) {
      throw const WebImportException(
        '這次沒有收集到符合條件的公開介紹（找不到就不會硬湊）。'
        '可以換個縣市、放寬來源類型，或確認指定名稱的寫法再試一次；'
        'Facebook／Instagram 只找得到公開貼文，找不到是正常的。',
      );
    }
    return candidates;
  }

  Future<String> _callInteractions(String prompt, String key) async {
    final response = await _post(
      Uri.parse(_interactionsUrl),
      key,
      {
        'model': model,
        'input': prompt,
        'tools': [
          {'type': 'google_search'},
        ],
      },
      extraHeaders: const {'Api-Revision': '2026-05-20'},
    );
    if (response.statusCode == 404 || response.statusCode == 400) {
      if (_looksLikeInvalidKey(response.body)) {
        throw const WebImportException(_invalidKeyMessage);
      }
      throw const _RetryWithGenerateContent();
    }
    _throwForStatus(response);
    return extractInteractionsText(response.body);
  }

  Future<String> _callGenerateContent(String prompt, String key) async {
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/'
      '$model:generateContent',
    );
    final response = await _post(uri, key, {
      'contents': [
        {
          'parts': [
            {'text': prompt},
          ],
        },
      ],
      'tools': [
        {'google_search': <String, dynamic>{}},
      ],
    });
    _throwForStatus(response);
    return extractGenerateContentText(response.body);
  }

  Future<http.Response> _post(
    Uri uri,
    String key,
    Map<String, dynamic> body, {
    Map<String, String> extraHeaders = const {},
  }) async {
    try {
      return await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': key,
              ...extraHeaders,
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 120));
    } on TimeoutException {
      throw const WebImportException(
        '收集等太久了（超過 2 分鐘）。網路可能不穩，請稍後再試，'
        '或先把收集數量改成 5 間。',
      );
    } on SocketException {
      throw const WebImportException('連不上網路，請確認手機有網路（Wi-Fi 或行動數據）後再試。');
    } on http.ClientException {
      throw const WebImportException('連不上 Gemini 服務，請確認網路後稍後再試。');
    }
  }

  static const String _invalidKeyMessage =
      'API key 無效或填錯了。請確認貼上的是 Google AI Studio 申請的完整 key，'
      '不要多貼空白或少複製一段。';

  bool _looksLikeInvalidKey(String body) {
    final lower = body.toLowerCase();
    return lower.contains('api_key_invalid') ||
        lower.contains('api key not valid') ||
        lower.contains('invalid api key');
  }

  void _throwForStatus(http.Response response) {
    if (response.statusCode == 200) return;
    if (_looksLikeInvalidKey(response.body) ||
        response.statusCode == 401 ||
        response.statusCode == 403) {
      throw const WebImportException(_invalidKeyMessage);
    }
    if (response.statusCode == 429) {
      throw const WebImportException(
        'Gemini 額度用完了，或這個 key 的專案還沒開通搜尋（grounding）額度。'
        '免費層有每分鐘／每日上限，請等一下再試；'
        '若一直出現，可能是 Google 規定搜尋功能需要專案啟用計費'
        '（每月有免費搜尋額度，超過才收費），'
        '可到 Google AI Studio 查看額度與計費設定。',
      );
    }
    if (response.statusCode == 404) {
      throw const WebImportException(
        'Gemini 模型目前無法使用（可能已更新）。請稍後再試，'
        '或把這個訊息截圖回報以便更新 App。',
      );
    }
    if (response.statusCode >= 500) {
      throw const WebImportException('Gemini 服務暫時忙碌，請稍後再試一次。');
    }
    throw WebImportException('收集失敗（Gemini 回應 ${response.statusCode}），請稍後再試。');
  }
}

class _RetryWithGenerateContent implements Exception {
  const _RetryWithGenerateContent();
}

/// 組給 Gemini 的收集指令（純函式，方便測試）
String buildGeminiPrompt(WebImportRequest request) {
  final county = request.county.isEmpty ? '不限縣市（台灣各地都可以）' : request.county;
  final district = request.district.isEmpty ? '不限鄉鎮市區' : request.district;
  final category = request.category.isEmpty
      ? '全部分類（美食／咖啡／景點／其他）'
      : request.category;
  final creator = request.creatorName.trim();
  final keyword = request.keyword.trim();
  return '''
你是一個台灣美食景點收集助手。請用 Google 搜尋找出網路上公開分享的介紹，
整理成候選清單。只用搜尋到的公開內容，不要憑記憶編造店家、地址或連結。

收集條件：
- 縣市：$county
- 鄉鎮市區：$district
- 分類：$category
- 來源類型只收這些：${request.sourceTypes.join('、')}
${creator.isEmpty ? '- 不指定介紹者' : '- 只收「$creator」介紹過的店家，來源名稱必須是「$creator」，其他人介紹的一律不要'}
${keyword.isEmpty ? '' : '- 主題關鍵字：$keyword'}
- 最多 ${request.count} 間，寧缺勿濫，找不到就少給或給空清單，不要硬湊。

規則：
- 只收有明確地點的店家或景點介紹（評論、食記、探店、景點介紹都可以）；
  新聞、活動公告、優惠券、徵才、菜單價格表、彙整懶人包、沒有地點資訊的文章一律不要。
- 每間至少要有完整地址，或縣市＋鄉鎮市區；兩者都沒有的不要給。
- Facebook／Instagram 只收公開、不用登入就看得到的貼文；找不到就不要給。
- 每間都要註明收集來源：來源類型、來源名稱（部落格／粉專／帳號／頻道名）、
  原始介紹連結。連結必須是搜尋結果中實際出現的網址，不要自己拼湊。
- 地址、電話、營業時間只填介紹或搜尋結果中有寫的；沒有寫就留空字串，不要推算。
- county 填縣市（如「高雄市」），district 填鄉鎮市區（如「楠梓區」），
  address 填完整地址；不確定就留空。

只回覆一個 JSON 物件，不要加任何說明文字或 markdown 標記，格式如下：
{"candidates":[{"name":"店名","category":"美食","county":"高雄市","district":"楠梓區","address":"完整地址","phone":"","hours":"","notes":"一句話介紹重點","sourceType":"網頁/部落格","sourceName":"來源名稱","sourceUrl":"https://原始介紹連結"}]}
category 只能是「美食」「咖啡」「景點」「其他」其中之一；
sourceType 只能是「網頁/部落格」「Facebook」「Instagram」「YouTube」其中之一。
''';
}

/// 從 Interactions API 回應抽出模型文字
String extractInteractionsText(String body) {
  final decoded = _decode(body);
  final buffer = StringBuffer();
  final steps = decoded['steps'];
  if (steps is List) {
    for (final step in steps.whereType<Map<String, dynamic>>()) {
      if (step['type'] != 'model_output') continue;
      final content = step['content'];
      if (content is List) {
        for (final block in content.whereType<Map<String, dynamic>>()) {
          if (block['type'] == 'text' && block['text'] is String) {
            buffer.write(block['text']);
          }
        }
      }
    }
  }
  if (buffer.isEmpty && decoded['output_text'] is String) {
    buffer.write(decoded['output_text']);
  }
  if (buffer.isEmpty) {
    throw const WebImportException('Gemini 回覆格式看不懂，請再試一次。');
  }
  return buffer.toString();
}

/// 從經典 generateContent 回應抽出模型文字
String extractGenerateContentText(String body) {
  final decoded = _decode(body);
  final buffer = StringBuffer();
  final candidates = decoded['candidates'];
  if (candidates is List) {
    for (final candidate in candidates.whereType<Map<String, dynamic>>()) {
      final content = candidate['content'];
      if (content is Map<String, dynamic>) {
        final parts = content['parts'];
        if (parts is List) {
          for (final part in parts.whereType<Map<String, dynamic>>()) {
            if (part['text'] is String) buffer.write(part['text']);
          }
        }
      }
    }
  }
  if (buffer.isEmpty) {
    throw const WebImportException('Gemini 回覆格式看不懂，請再試一次。');
  }
  return buffer.toString();
}

Map<String, dynamic> _decode(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) return decoded;
  } catch (_) {
    // 落到下方統一報錯
  }
  throw const WebImportException('Gemini 回覆格式看不懂，請再試一次。');
}

/// 解析模型回覆文字中的候選 JSON，並依條件二次篩選（純函式，方便測試）
///
/// - 容忍 markdown code fence 與 JSON 前後的雜訊文字
/// - 欄位缺漏留白不推算；店名或來源連結缺漏的候選丟棄
/// - 指定名稱時來源不符丟棄；縣市／地區／分類／來源類型不符丟棄
/// - 同名同址去重；最多取 request.count 間
List<WebImportCandidate> parseGeminiCandidates(
  String text,
  WebImportRequest request,
) {
  final jsonText = _extractJsonObject(text);
  if (jsonText == null) return [];
  Object? decoded;
  try {
    decoded = jsonDecode(jsonText);
  } catch (_) {
    return [];
  }
  final list = decoded is Map<String, dynamic>
      ? decoded['candidates']
      : decoded;
  if (list is! List) return [];

  final creator = _normalize(request.creatorName);
  final seen = <String>{};
  final result = <WebImportCandidate>[];
  for (final item in list.whereType<Map<String, dynamic>>()) {
    final candidate = _clean(WebImportCandidate.fromJson(item));
    if (candidate.name.isEmpty) continue;
    final url = Uri.tryParse(candidate.sourceUrl);
    if (url == null ||
        !(url.scheme == 'http' || url.scheme == 'https') ||
        url.host.isEmpty) {
      continue;
    }
    if (!kWebSourceTypes.contains(candidate.sourceType)) continue;
    if (request.sourceTypes.isNotEmpty &&
        !request.sourceTypes.contains(candidate.sourceType)) {
      continue;
    }
    if (creator.isNotEmpty &&
        !_normalize(candidate.sourceName).contains(creator)) {
      continue;
    }
    if (request.category.isNotEmpty && candidate.category != request.category) {
      continue;
    }
    if (request.county.isNotEmpty && candidate.county != request.county) {
      continue;
    }
    if (request.district.isNotEmpty &&
        candidate.district.isNotEmpty &&
        candidate.district != request.district) {
      continue;
    }
    // 地點性把關：名稱本身是非地點內容才丟（備註提到優惠不誤殺）；
    // 沒有地址時至少要有縣市或地區可對應地點。
    if (isNonPlaceText(candidate.name)) continue;
    if (candidate.address.trim().isEmpty &&
        candidate.county.trim().isEmpty &&
        candidate.district.trim().isEmpty) {
      continue;
    }
    final dedupeKey =
        '${_normalize(candidate.name)}|${_normalize(candidate.address)}';
    if (!seen.add(dedupeKey)) continue;
    result.add(candidate);
    if (result.length >= request.count) break;
  }
  return result;
}

String _normalize(String value) =>
    value.replaceAll(RegExp(r'[\s　・·\-_]'), '').toLowerCase();

WebImportCandidate _clean(WebImportCandidate c) {
  String trim(String v) => v.trim();
  var county = trim(c.county);
  var district = trim(c.district);
  final address = trim(c.address);
  if (county.isEmpty && address.isNotEmpty) {
    final match = RegExp(r'^(\d{3,5})?(.+?[市縣])').firstMatch(address);
    if (match != null) county = match.group(2)!;
  }
  if (district.isEmpty && address.isNotEmpty) {
    final match = RegExp(r'[市縣](.+?[區鄉鎮市])').firstMatch(address);
    if (match != null) district = match.group(1)!;
  }
  final category = kCategories.contains(trim(c.category))
      ? trim(c.category)
      : '其他';
  return WebImportCandidate(
    name: trim(c.name),
    category: category,
    county: county,
    district: district,
    address: address,
    phone: trim(c.phone),
    hours: trim(c.hours),
    notes: trim(c.notes),
    sourceType: trim(c.sourceType),
    sourceName: trim(c.sourceName),
    sourceUrl: trim(c.sourceUrl),
    latitude: c.latitude,
    longitude: c.longitude,
  );
}

/// 從文字中抽出第一個完整的 JSON 物件（容忍 code fence 與前後雜訊）
String? _extractJsonObject(String text) {
  final start = text.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = start; i < text.length; i++) {
    final ch = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (ch == '"') {
      inString = true;
    } else if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) return text.substring(start, i + 1);
    }
  }
  return null;
}

/// 串接自架後端的實作（保留給進階使用者，格式同舊版）
class HttpWebImportService implements WebImportService {
  HttpWebImportService({
    required this.endpoint,
    this.apiKey = '',
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String endpoint;
  final String apiKey;
  final http.Client _client;

  @override
  String? get lastCollectNote => null;

  @override
  Future<List<WebImportCandidate>> collect(
    WebImportRequest request, {
    String apiKey = '',
    void Function(String message)? onProgress,
  }) async {
    final uri = Uri.tryParse(endpoint);
    if (uri == null || !uri.hasScheme) {
      throw const WebImportException('網路匯入後端網址格式不正確。');
    }
    final http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              if (this.apiKey.isNotEmpty)
                'Authorization': 'Bearer ${this.apiKey}',
            },
            body: jsonEncode(request.toJson()),
          )
          .timeout(const Duration(seconds: 60));
    } catch (e) {
      throw WebImportException('連不上網路匯入後端：$e');
    }
    if (response.statusCode != 200) {
      throw WebImportException('網路匯入後端回應 ${response.statusCode}，請稍後再試。');
    }
    final decoded = jsonDecode(response.body);
    final list = decoded is Map<String, dynamic>
        ? decoded['candidates']
        : decoded;
    if (list is! List) {
      throw const WebImportException('網路匯入後端回傳格式不正確。');
    }
    var candidates = list
        .whereType<Map<String, dynamic>>()
        .map(WebImportCandidate.fromJson)
        .where((c) => c.name.trim().isNotEmpty)
        .toList();
    final creator = request.creatorName.trim();
    if (creator.isNotEmpty) {
      candidates = candidates
          .where((c) => c.sourceName.contains(creator))
          .toList();
    }
    if (request.county.isNotEmpty) {
      candidates = candidates.where((c) => c.county == request.county).toList();
    }
    return candidates.take(request.count).toList();
  }
}

/// 預設免申請收集（填 API key 才用 Gemini）；有設後端 endpoint 時改用後端
WebImportService createWebImportService() {
  const endpoint = String.fromEnvironment('WEB_IMPORT_ENDPOINT');
  const apiKey = String.fromEnvironment('WEB_IMPORT_API_KEY');
  if (endpoint.isEmpty) return SmartWebImportService();
  return HttpWebImportService(endpoint: endpoint, apiKey: apiKey);
}

/// 一筆公開搜尋結果（免申請模式用）
class FreeSearchResult {
  final String title;
  final String url;
  final String snippet;
  final String siteName;

  /// 是否由彙整頁展開而來（彙整頁裡列的文章多半是單店介紹）
  final bool fromListPage;
  const FreeSearchResult({
    required this.title,
    required this.url,
    this.snippet = '',
    this.siteName = '',
    this.fromListPage = false,
  });
}

/// 免申請、免 API key 的網路匯入：直接用公開搜尋端點收集。
///
/// 依序嘗試 Brave 搜尋、Bing RSS、DuckDuckGo（HTML／Lite），
/// 單一來源被擋或無結果就自動換下一個。不繞過登入牆：
/// Facebook／Instagram 只用搜尋結果中公開可見的標題與摘要，
/// 不開啟需登入的頁面。結果品質比 AI 模式粗，可能抓到
/// 清單文章而非單店，所以會過濾明顯的彙整／分類頁，
/// 地址抓不到就留白，絕不編造店家。
class FreeSearchWebImportService implements WebImportService {
  FreeSearchWebImportService({http.Client? client, this.fetchPages = true})
    : _client = client ?? http.Client();

  final http.Client _client;

  /// 是否開啟公開網頁補抓地址（測試可關閉）
  final bool fetchPages;

  static const _headers = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
    'Accept-Language': 'zh-TW,zh;q=0.9',
  };

  String? _lastCollectNote;

  @override
  String? get lastCollectNote => _lastCollectNote;

  @override
  Future<List<WebImportCandidate>> collect(
    WebImportRequest request, {
    String apiKey = '',
    void Function(String message)? onProgress,
  }) async {
    _lastCollectNote = null;
    final levels = buildFreeSearchQueryLevels(request);
    final accumulated = <WebImportCandidate>[];
    final seenUrls = <String>{};
    var anySourceResponded = false;
    var networkFailed = false;
    var sawAnyResult = false;
    final relaxedLabels = <String>[];
    final seenResults = <FreeSearchResult>[];

    for (var levelIndex = 0; levelIndex < levels.length; levelIndex++) {
      final level = levels[levelIndex];
      if (accumulated.length >= request.count) break;
      onProgress?.call(
        levelIndex == 0
            ? '免申請模式搜尋中（${level.label}），約需 10 到 60 秒，請不要關閉 App…'
            : '符合的還不夠，自動放寬條件再搜（${level.label}）…',
      );
      var levelAdded = 0;
      for (final query in level.queries) {
        if (accumulated.length >= request.count) break;
        for (final source in _sources) {
          List<FreeSearchResult> results;
          try {
            results = await source(query);
            anySourceResponded = true;
          } on SocketException {
            networkFailed = true;
            continue;
          } catch (_) {
            continue; // 來源被擋／格式不符：換下一個來源
          }
          if (results.isEmpty) continue;
          sawAnyResult = true;
          final expanded = await _expandListPages(results, request);
          if (seenResults.length < 200) seenResults.addAll(expanded);
          final batch = candidatesFromSearchResults(expanded, request);
          var addedHere = 0;
          for (final c in batch) {
            final key = c.sourceUrl.replaceAll(RegExp(r'/$'), '').toLowerCase();
            if (seenUrls.add(key)) {
              accumulated.add(c);
              addedHere++;
              levelAdded++;
            }
          }
          // 這個來源有產出候選就不用再試其他來源（省流量、避免被擋）；
          // 若有結果但全被過濾，繼續換來源找。
          if (addedHere > 0) break;
        }
      }
      if (levelIndex > 0 && levelAdded > 0) {
        relaxedLabels.add(level.label);
      }
    }

    if (accumulated.isEmpty && sawAnyResult && seenResults.isNotEmpty) {
      // 全被地點性過濾丟光時，自動放寬一層重試：
      // 不再要求地點詞，但非地點標題（新聞/優惠/彙整等）仍擋下。
      onProgress?.call('嚴格篩選後沒有候選，自動放寬地點條件再整理一次…');
      final retry = candidatesFromSearchResults(
        seenResults,
        request,
        relaxedPlaceFilter: true,
      );
      final seenRetry = <String>{};
      for (final c in retry) {
        final key = c.sourceUrl.replaceAll(RegExp(r'/$'), '').toLowerCase();
        if (seenRetry.add(key)) accumulated.add(c);
        if (accumulated.length >= request.count) break;
      }
      if (accumulated.isNotEmpty) {
        relaxedLabels.add('放寬地點篩選');
      }
    }
    if (accumulated.isEmpty) {
      if (networkFailed && !anySourceResponded) {
        throw const WebImportException('連不上網路，請確認手機有網路（Wi-Fi 或行動數據）後再試。');
      }
      if (!anySourceResponded) {
        throw const WebImportException(
          '公開搜尋來源暫時都被擋下或沒有回應（免申請模式偶爾會這樣）。'
          '請等幾分鐘再試，或換個關鍵字；也可以在下方「AI 精準收集（選填）」填 API key 改用 AI 收集。',
        );
      }
      throw WebImportException(
        sawAnyResult
            ? '搜尋有結果，但整理後沒有符合條件的單店介紹（結果多半是清單文章、其他地區、別人的介紹，或標題看不出地點）。'
                  '已自動放寬查詢與地點篩選重試仍找不到；建議拿掉主題關鍵字、放寬縣市（或選不限縣市）、確認指定名稱寫法，或只勾網頁/部落格再試。'
            : '這次沒有搜尋到符合條件的公開介紹（找不到就不會硬湊）。'
                  '已自動放寬條件重試仍找不到；可以換主題關鍵字、放寬縣市，或確認指定名稱的寫法再試。'
                  'Facebook／Instagram 只找得到公開貼文，找不到是正常的。',
      );
    }
    if (relaxedLabels.isNotEmpty) {
      _lastCollectNote =
          '原本條件找到的不足，已自動放寬搜尋（${relaxedLabels.join('、')}），'
          '候選可能包含該來源其他相關介紹，勾選前請確認。';
    }
    onProgress?.call('找到 ${accumulated.length} 間候選，正在補地址…');
    var candidates = accumulated;
    if (fetchPages) {
      candidates = await _fillAddresses(candidates, request);
    }
    if (candidates.isEmpty) {
      throw const WebImportException(
        '搜尋有結果，但補地址後發現地區不符，已自動過濾。'
        '可以放寬縣市，或換主題關鍵字再試。',
      );
    }
    return candidates.take(request.count).toList();
  }

  /// 彙整／分類頁不是單店，但裡面常列了該來源的單店文章：
  /// 開啟公開彙整頁，把裡面的文章連結展開成搜尋結果再篩選。
  Future<List<FreeSearchResult>> _expandListPages(
    List<FreeSearchResult> results,
    WebImportRequest request,
  ) async {
    if (!fetchPages) return results;
    final expanded = <FreeSearchResult>[...results];
    var fetched = 0;
    for (final r in results) {
      if (fetched >= 2) break;
      final uri = Uri.tryParse(r.url);
      if (uri == null || !_looksLikeListPage(r.title, uri)) continue;
      if (_sourceTypeForHost(uri.host) != '網頁/部落格') continue;
      fetched++;
      try {
        final body = await _get(uri, seconds: 10);
        final creator = request.creatorName.trim();
        final parentMatchesCreator =
            creator.isNotEmpty &&
            _creatorMatches('${r.title} ${r.snippet} ${r.siteName}', creator);
        expanded.addAll(
          parseListPageLinks(
            body,
            r.url,
            // 彙整頁本身符合指定來源時，展開的單店文章要標該來源，
            // 否則標題沒寫網紅名會被指定名稱篩選全丟掉。
            siteName: parentMatchesCreator ? creator : r.siteName,
          ),
        );
      } catch (_) {
        // 彙整頁開不了就略過
      }
    }
    return expanded;
  }

  List<Future<List<FreeSearchResult>> Function(String)> get _sources => [
    _brave,
    _duckDuckGoHtml,
    _duckDuckGoLite,
    _bingHtml,
    _bingRss,
    _mojeek,
  ];

  Future<String> _get(Uri uri, {int seconds = 15}) async {
    final response = await _client
        .get(uri, headers: _headers)
        .timeout(Duration(seconds: seconds));
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const WebImportException('blocked');
    }
    if (response.statusCode != 200) {
      throw WebImportException('status ${response.statusCode}');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  Future<List<FreeSearchResult>> _brave(String query) async {
    final uri = Uri.https('search.brave.com', '/search', {
      'q': query,
      'country': 'TW',
      'search_lang': 'zh-hant',
      'source': 'web',
    });
    return parseBraveResults(await _get(uri));
  }

  Future<List<FreeSearchResult>> _bingRss(String query) async {
    final uri = Uri.https('www.bing.com', '/search', {
      'format': 'rss',
      'cc': 'TW',
      'setlang': 'zh-TW',
      'q': query,
    });
    return parseBingRssResults(await _get(uri));
  }

  Future<List<FreeSearchResult>> _duckDuckGoHtml(String query) async {
    final uri = Uri.https('html.duckduckgo.com', '/html/', {
      'q': query,
      'kl': 'tw-tzh',
    });
    final body = await _get(uri);
    if (body.contains('anomaly') && !body.contains('result__a')) {
      throw const WebImportException('blocked');
    }
    return parseDuckDuckGoResults(body);
  }

  Future<List<FreeSearchResult>> _duckDuckGoLite(String query) async {
    final uri = Uri.https('lite.duckduckgo.com', '/lite/', {
      'q': query,
      'kl': 'tw-tzh',
    });
    final body = await _get(uri);
    if (body.contains('anomaly') && !body.contains('result-link')) {
      throw const WebImportException('blocked');
    }
    return parseDuckDuckGoResults(body);
  }

  Future<List<FreeSearchResult>> _bingHtml(String query) async {
    final uri = Uri.https('www.bing.com', '/search', {
      'q': query,
      'cc': 'TW',
      'setlang': 'zh-TW',
      'mkt': 'zh-TW',
    });
    return parseBingHtmlResults(await _get(uri));
  }

  Future<List<FreeSearchResult>> _mojeek(String query) async {
    final uri = Uri.https('www.mojeek.com', '/search', {'q': query});
    return parseMojeekResults(await _get(uri));
  }

  /// 對沒有地址的網頁／部落格候選，開啟公開頁面補抓台灣地址。
  /// 抓不到留白；補抓後發現縣市不符就丟棄。FB／IG／YouTube 不開頁面。
  Future<List<WebImportCandidate>> _fillAddresses(
    List<WebImportCandidate> candidates,
    WebImportRequest request,
  ) async {
    final result = <WebImportCandidate>[];
    var fetched = 0;
    for (final c in candidates) {
      var candidate = c;
      if (candidate.address.isEmpty &&
          candidate.sourceType == '網頁/部落格' &&
          fetched < 10) {
        fetched++;
        try {
          final body = await _get(Uri.parse(candidate.sourceUrl), seconds: 8);
          final pageText = _stripTags(body);
          final address = extractTaiwanAddress(pageText);
          if (address.isNotEmpty) {
            final extractedCounty =
                RegExp(r'(.+?[市縣])').firstMatch(address)?.group(1) ?? '';
            // 頁尾/側欄常有別的地址；與候選已知縣市不符時不採用，
            // 也不要因此把真店家丟掉。
            if (candidate.county.isEmpty ||
                extractedCounty.isEmpty ||
                extractedCounty == candidate.county) {
              candidate = _withAddress(candidate, address);
            }
          }
          // 補不到地址就留白保留候選（已通過地點性把關），不二次誤殺。
        } catch (_) {
          // 開不了就留白，不影響其他候選
        }
      }
      if (request.county.isNotEmpty &&
          candidate.county.isNotEmpty &&
          candidate.county != request.county) {
        continue;
      }
      if (request.district.isNotEmpty &&
          candidate.district.isNotEmpty &&
          candidate.district != request.district) {
        continue;
      }
      result.add(candidate);
    }
    return result;
  }

  WebImportCandidate _withAddress(WebImportCandidate c, String address) {
    final countyMatch = RegExp(r'(.+?[市縣])').firstMatch(address);
    final districtMatch = RegExp(r'[市縣](.+?[區鄉鎮市])').firstMatch(address);
    return WebImportCandidate(
      name: c.name,
      category: c.category,
      county: countyMatch?.group(1) ?? c.county,
      district: districtMatch?.group(1) ?? c.district,
      address: address,
      phone: c.phone,
      hours: c.hours,
      notes: c.notes,
      sourceType: c.sourceType,
      sourceName: c.sourceName,
      sourceUrl: c.sourceUrl,
      latitude: c.latitude,
      longitude: c.longitude,
    );
  }
}

/// 一層免申請搜尋查詢：label 說明這層條件，queries 為實際查詢字串
class FreeSearchQueryLevel {
  final String label;
  final List<String> queries;
  const FreeSearchQueryLevel(this.label, this.queries);
}

/// 依條件組免申請搜尋查詢階梯（純函式，方便測試）
///
/// 第一層用完整條件；找不到或不足時自動放寬：
/// 拿掉分類詞 → 只留指定名稱＋關鍵字 → 指定名稱＋縣市 → 只留指定名稱。
/// 查詢不加引號（引號＋縣市＋關鍵字全 AND 太嚴，常搜不到），
/// 指定名稱改在結果篩選時把關。
List<FreeSearchQueryLevel> buildFreeSearchQueryLevels(
  WebImportRequest request,
) {
  final creator = request.creatorName.trim();
  final keyword = request.keyword.trim();
  final categoryWord = switch (request.category) {
    '美食' => '美食',
    '咖啡' => '咖啡',
    '景點' => '景點',
    '其他' => '',
    _ => '',
  };
  String join(List<String> parts) =>
      parts.where((e) => e.isNotEmpty).join(' ');
  final bases = <(String, String)>[
    (
      '完整條件',
      join([
        creator,
        request.county,
        request.district,
        keyword,
        categoryWord,
      ]),
    ),
    if (categoryWord.isNotEmpty)
      (
        '拿掉分類詞',
        join([creator, request.county, request.district, keyword]),
      ),
    if (creator.isNotEmpty && keyword.isNotEmpty)
      ('只用名稱＋關鍵字', join([creator, keyword])),
    if (creator.isNotEmpty && request.county.isNotEmpty)
      ('只用名稱＋縣市', join([creator, request.county, categoryWord])),
    if (creator.isNotEmpty) ('只用指定名稱', creator),
    if (creator.isEmpty && keyword.isNotEmpty)
      ('只用縣市＋關鍵字', join([request.county, keyword])),
  ];
  final seen = <String>{};
  final levels = <FreeSearchQueryLevel>[];
  for (final (label, base) in bases) {
    if (base.isEmpty || !seen.add(base)) continue;
    final types = request.sourceTypes;
    final queries = <String>[];
    // 查詢加入地點詞彙，優先找店家評論/食記/景點介紹與地址，
    // 減少新聞、公告、優惠等不是地點的結果；放寬層級也保留地點詞。
    if (types.isEmpty || types.contains('網頁/部落格')) {
      // 先用原條件（召回最高）；地點詞只加一個，
      // 「食記 評論 地址」三詞全 AND 會把真店家也搜不到。
      queries.add(base);
      queries.add('$base 食記');
    }
    // 社群 site: 查詢只在前兩層跑，避免請求太多被搜尋來源擋
    if (levels.length < 2) {
      if (types.contains('Facebook')) {
        queries.add('$base site:facebook.com');
      }
      if (types.contains('Instagram')) {
        queries.add('$base site:instagram.com');
      }
      if (types.contains('YouTube')) queries.add('$base site:youtube.com');
    }
    levels.add(
      FreeSearchQueryLevel(label, queries.isEmpty ? [base] : queries),
    );
  }
  return levels;
}

/// 第一層查詢（相容舊呼叫與測試）
List<String> buildFreeSearchQueries(WebImportRequest request) =>
    buildFreeSearchQueryLevels(request).first.queries;

String _stripTags(String html) {
  var text = html
      .replaceAll(
        RegExp(r'<script[\s\S]*?</script>', caseSensitive: false),
        ' ',
      )
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ');
  text = _decodeEntities(text);
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _decodeEntities(String text) {
  var result = text
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ');
  result = result.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final code = int.tryParse(m.group(1)!);
    return code == null ? '' : String.fromCharCode(code);
  });
  result = result.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m.group(1)!, radix: 16);
    return code == null ? '' : String.fromCharCode(code);
  });
  return result;
}

/// 解析 Brave 搜尋 HTML 結果（純函式，方便測試）
List<FreeSearchResult> parseBraveResults(String html) {
  final results = <FreeSearchResult>[];
  final blocks = html.split('result-content');
  for (final block in blocks.skip(1)) {
    final titleMatch = RegExp(r'search-snippet-title[^>]*title="([^"]*)"')
        .firstMatch(block);
    final titleInner = RegExp(r'search-snippet-title[^>]*>([\s\S]*?)</div>')
        .firstMatch(block);
    final title = _decodeEntities(
      (titleMatch?.group(1) ?? _stripTags(titleInner?.group(1) ?? '')).trim(),
    );
    if (title.isEmpty) continue;
    // cite 顯示如 https://hoolee.tw › category › ...，還原成網址
    final cite = RegExp(r'<cite[^>]*>([\s\S]*?)</cite>')
        .firstMatch(block)
        ?.group(1);
    var url = '';
    if (cite != null) {
      url = _stripTags(cite)
          .replaceAll(' ', '')
          .replaceAll('›', '/')
          .replaceAll(RegExp(r'/+$'), '');
      if (url.startsWith('http') && !url.contains('://')) {
        url = url.replaceFirst('https', 'https://');
      }
      if (!url.startsWith('http')) url = 'https://$url';
    }
    // cite 網址常被截斷（只剩分類路徑），優先用結果連結的真實 href
    final href = RegExp(r'<a[^>]+href="(https?://[^"]+)"')
        .firstMatch(block)
        ?.group(1);
    if (href != null &&
        !href.contains('search.brave.com') &&
        !href.contains('brave.com/')) {
      url = _decodeEntities(href);
    }
    if (url.isEmpty) continue;
    final snippetMatch = RegExp(
      r'generic-snippet[\s\S]*?<div class="content[^>]*>([\s\S]*?)</div>',
    ).firstMatch(block);
    final siteMatch = RegExp(r'desktop-small-semibold[^>]*>([\s\S]*?)</div>')
        .firstMatch(block);
    results.add(
      FreeSearchResult(
        title: title,
        url: url,
        snippet: _stripTags(snippetMatch?.group(1) ?? ''),
        siteName: _stripTags(siteMatch?.group(1) ?? ''),
      ),
    );
  }
  return results;
}

/// 解析 Bing RSS 結果（純函式，方便測試）
List<FreeSearchResult> parseBingRssResults(String xml) {
  final results = <FreeSearchResult>[];
  for (final item in RegExp(
    r'<item>([\s\S]*?)</item>',
  ).allMatches(xml).map((m) => m.group(1)!)) {
    String tag(String name) {
      final match = RegExp(
        '<$name>(?:<!\\[CDATA\\[)?([\\s\\S]*?)(?:\\]\\]>)?</$name>',
      ).firstMatch(item);
      return _decodeEntities(_stripTags(match?.group(1) ?? '')).trim();
    }

    final title = tag('title');
    final link = tag('link');
    if (title.isEmpty || link.isEmpty) continue;
    results.add(
      FreeSearchResult(title: title, url: link, snippet: tag('description')),
    );
  }
  return results;
}

/// 解析 DuckDuckGo HTML／Lite 結果（純函式，方便測試）
List<FreeSearchResult> parseDuckDuckGoResults(String html) {
  final results = <FreeSearchResult>[];
  final linkPattern = RegExp(
    r'<a[^>]+class="[^"]*(?:result__a|result-link)[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>',
  );
  final altPattern = RegExp(
    r'<a[^>]+href="([^"]+)"[^>]*class="[^"]*(?:result__a|result-link)[^"]*"[^>]*>([\s\S]*?)</a>',
  );
  final snippetPattern = RegExp(
    r'class="[^"]*(?:result__snippet|result-snippet)[^"]*"[^>]*>([\s\S]*?)</(?:a|td|div)>',
  );
  final snippets = snippetPattern
      .allMatches(html)
      .map((m) => _stripTags(m.group(1)!))
      .toList();
  final matches = [
    ...linkPattern.allMatches(html),
    if (linkPattern.allMatches(html).isEmpty) ...altPattern.allMatches(html),
  ];
  for (var i = 0; i < matches.length; i++) {
    final match = matches[i];
    var url = _decodeEntities(match.group(1)!);
    final uddg = RegExp(r'uddg=([^&]+)').firstMatch(url);
    if (uddg != null) url = Uri.decodeComponent(uddg.group(1)!);
    if (url.startsWith('//')) url = 'https:$url';
    final title = _stripTags(match.group(2)!);
    if (title.isEmpty || !url.startsWith('http')) continue;
    results.add(
      FreeSearchResult(
        title: title,
        url: url,
        snippet: i < snippets.length ? snippets[i] : '',
      ),
    );
  }
  return results;
}

/// 解析 Bing 搜尋 HTML 結果（純函式，方便測試）
List<FreeSearchResult> parseBingHtmlResults(String html) {
  final results = <FreeSearchResult>[];
  for (final block in RegExp(
    r'<li class="b_algo"[\s\S]*?</li>',
  ).allMatches(html).map((m) => m.group(0)!)) {
    final link = RegExp(
      r'<h2[^>]*>\s*<a[^>]+href="([^"]+)"[^>]*>([\s\S]*?)</a>',
    ).firstMatch(block);
    if (link == null) continue;
    var url = _decodeEntities(link.group(1)!);
    // Bing 轉址連結帶 u= 參數（base64url），還原真實網址
    final u = RegExp(r'[?&]u=a1([^&]+)').firstMatch(url);
    if (u != null) {
      try {
        var encoded = Uri.decodeComponent(u.group(1)!);
        encoded = encoded.padRight(
          encoded.length + (4 - encoded.length % 4) % 4,
          '=',
        );
        url = utf8.decode(base64Url.decode(encoded));
      } catch (_) {}
    }
    final title = _stripTags(link.group(2)!);
    if (title.isEmpty || !url.startsWith('http')) continue;
    final snippet = RegExp(r'<p[^>]*>([\s\S]*?)</p>').firstMatch(block);
    results.add(
      FreeSearchResult(
        title: title,
        url: url,
        snippet: _stripTags(snippet?.group(1) ?? ''),
      ),
    );
  }
  return results;
}

/// 解析 Mojeek 搜尋 HTML 結果（純函式，方便測試）
List<FreeSearchResult> parseMojeekResults(String html) {
  final results = <FreeSearchResult>[];
  for (final block in RegExp(
    r'<li[\s\S]*?</li>',
  ).allMatches(html).map((m) => m.group(0)!)) {
    final link = RegExp(
      r'<a[^>]+class="[^"]*title[^"]*"[^>]+href="([^"]+)"[^>]*>([\s\S]*?)</a>',
    ).firstMatch(block);
    if (link == null) continue;
    final url = _decodeEntities(link.group(1)!);
    final title = _stripTags(link.group(2)!);
    if (title.isEmpty || !url.startsWith('http')) continue;
    final snippet = RegExp(
      r'<p class="s"[^>]*>([\s\S]*?)</p>',
    ).firstMatch(block);
    results.add(
      FreeSearchResult(
        title: title,
        url: url,
        snippet: _stripTags(snippet?.group(1) ?? ''),
      ),
    );
  }
  return results;
}

/// 從彙整／分類頁抽出同站文章連結（純函式，方便測試）
///
/// 只取同網域、標題夠長、不是彙整／分類／標籤／分頁的連結，
/// 讓彙整頁裡列的單店文章也能變成候選。
List<FreeSearchResult> parseListPageLinks(
  String html,
  String baseUrl, {
  String siteName = '',
}) {
  final base = Uri.tryParse(baseUrl);
  if (base == null) return [];
  final results = <FreeSearchResult>[];
  final seen = <String>{};
  for (final m in RegExp(
    r'<a[^>]+href="([^"]+)"[^>]*>([\s\S]*?)</a>',
  ).allMatches(html)) {
    final href = _decodeEntities(m.group(1)!).trim();
    final title = _stripTags(m.group(2)!);
    if (title.length < 6) continue;
    if (RegExp(r'繼續閱讀|閱讀更多|上一頁|下一頁|上一篇|下一篇|首頁|登入|RSS|精選\d+間|\d+間.*(名單|推薦)|推薦\s*\d+間').hasMatch(title)) continue;
    final uri = base.resolve(href);
    if (uri.host != base.host) continue;
    if (_looksLikeListPage(title, uri)) continue;
    final path = uri.path.toLowerCase();
    if (path == '/' ||
        path.contains('/author/') ||
        path.contains('/page/') ||
        path.contains('/feed')) {
      continue;
    }
    final url = uri.toString();
    if (!seen.add(url.replaceAll(RegExp(r'/$'), '').toLowerCase())) continue;
    results.add(
      FreeSearchResult(title: title, url: url, siteName: siteName, fromListPage: true),
    );
    if (results.length >= 20) break;
  }
  return results;
}

final _taiwanAddressPattern = RegExp(
  r'(?:\d{3,5}\s*)?'
  r'([\u4e00-\u9fff]{2,3}[縣市])'
  r'([\u4e00-\u9fff]{1,4}[區鄉鎮市])'
  r'([^\s，。；、：:]{0,24}?(?:路|街|大道))'
  r'([一二三四五六七八九十0-9]+段)?'
  r'([\u4e00-\u9fff0-9]{0,4}巷)?([\u4e00-\u9fff0-9]{0,4}弄)?'
  r'([0-9]+(?:[-之][0-9]+)?號)'
  r'([0-9]+樓)?',
);

/// 從文字擷取台灣地址，擷取不到回傳空字串（不編造）
String extractTaiwanAddress(String text) {
  final match = _taiwanAddressPattern.firstMatch(text);
  if (match == null) return '';
  return match.group(0)!.replaceAll(RegExp(r'^\d{3,5}\s*'), '').trim();
}

String _sourceTypeForHost(String host) {
  if (host.contains('facebook.com') || host.contains('fb.com')) {
    return 'Facebook';
  }
  if (host.contains('instagram.com')) return 'Instagram';
  if (host.contains('youtube.com') || host.contains('youtu.be')) {
    return 'YouTube';
  }
  return '網頁/部落格';
}

String _inferCategory(String text, String requested) {
  if (RegExp(r'咖啡|cafe|Cafe|CAFE').hasMatch(text)) return '咖啡';
  if (RegExp(r'景點|公園|博物館|美術館|老街|步道|觀光工廠').hasMatch(text) &&
      !RegExp(r'美食|餐廳|小吃|料理|火鍋|拉麵').hasMatch(text)) {
    return '景點';
  }
  if (requested.isNotEmpty) return requested;
  return '美食';
}

bool _looksLikeListPage(String title, Uri uri) {
  if (RegExp(r'彙整|懶人包|美食地圖|分類|標籤彙整|首頁|登入|註冊').hasMatch(title)) {
    return true;
  }
  final path = uri.path.toLowerCase();
  if (path.contains('/category/') ||
      path.contains('/tag/') ||
      path.contains('/search')) {
    return true;
  }
  return false;
}

/// 指定名稱比對：全文含完整名稱，或含名稱前段（如「虎麗笑嗨嗨」→「虎麗」，
/// 標題常只寫簡稱）；英文名稱不分大小寫。
bool _creatorMatches(String text, String creator) {
  final normalizedText = _normalize(text);
  final normalizedCreator = _normalize(creator);
  if (normalizedCreator.isEmpty) return true;
  if (normalizedText.contains(normalizedCreator)) return true;
  if (normalizedCreator.length >= 4) {
    return normalizedText.contains(normalizedCreator.substring(0, 2));
  }
  return false;
}

/// 把搜尋結果轉成候選並依條件篩選（純函式，方便測試）
///
/// - 指定名稱時只保留標題／摘要／來源含該名稱的結果
/// - 縣市／地區有指定時，文字須提及或地址相符，否則丟棄
/// - 彙整／懶人包／分類頁丟棄；同連結、同名同址去重
/// - 地址只用摘要中實際出現的，抓不到留白
List<WebImportCandidate> candidatesFromSearchResults(
  List<FreeSearchResult> results,
  WebImportRequest request, {
  bool relaxedPlaceFilter = false,
}) {
  final creator = request.creatorName.trim();
  final seenUrls = <String>{};
  final seenNameAddress = <String>{};
  final candidates = <WebImportCandidate>[];
  for (final r in results) {
    final uri = Uri.tryParse(r.url);
    if (uri == null || uri.host.isEmpty) continue;
    final sourceType = _sourceTypeForHost(uri.host);
    if (request.sourceTypes.isNotEmpty &&
        !request.sourceTypes.contains(sourceType)) {
      continue;
    }
    final text = '${r.title} ${r.snippet} ${r.siteName} ${r.url}';
    if (creator.isNotEmpty && !_creatorMatches(text, creator)) {
      continue;
    }
    if (_looksLikeListPage(r.title, uri)) continue;
    // 不是地點的結果（新聞/公告/優惠/徵才/菜單表/泛文）一律丟棄，
    // 放寬搜尋層級也不能放進來。
    // 非地點把關：標題明顯非地點才直接丟；摘要偶然提到優惠/排行榜
    // 不誤殺有地址或地點訊號的真店家。
    if (isNonPlaceText(r.title)) continue;
    if (isNonPlaceText(r.snippet) &&
        extractTaiwanAddress('${r.title} ${r.snippet}').isEmpty &&
        !hasPlaceSignal(r.title)) {
      continue;
    }
    if (creator.isNotEmpty && _normalize(r.title) == _normalize(creator)) {
      continue;
    }
    // 店名：取標題第一段，去掉來源尾綴
    var name = r.title
        .split(RegExp(r'\s+[-|｜]\s+|\s*[-|｜]\s*(?=[^\s]{2,20}$)'))
        .first
        .trim();
    if (creator.isNotEmpty) {
      name = name.replaceAll(creator, '').trim();
      name = name.replaceAll(RegExp(r'[-|｜・\s]+$'), '').trim();
    }
    if (name.length < 2) continue;
    if (name.length > 60) name = name.substring(0, 60).trim();

    final address = extractTaiwanAddress('${r.title} ${r.snippet}');
    // 地點性把關：須有地址、明確地點訊號，或是彙整頁展開的單店文章；
    // 只有泛稱標題、看不出是哪個地點的，不列入候選。
    // 指定來源且來源吻合的部落格文章，本身就是地點介紹的強訊號；
    // 放寬重試時也不要求地點詞（非地點標題仍在上面擋下）。
    // 指定來源文章還須帶關鍵字/地區/分類脈絡，避免日記泛文混入
    final creatorArticle =
        creator.isNotEmpty &&
        _creatorMatches(text, creator) &&
        ((request.keyword.trim().isNotEmpty &&
                text.contains(request.keyword.trim())) ||
            (request.district.isNotEmpty && text.contains(request.district)) ||
            RegExp(r'美食|咖啡|景點|下午茶|老屋|巷弄|小吃|餐廳|好吃|推薦')
                .hasMatch(text));
    if (address.isEmpty &&
        !r.fromListPage &&
        !creatorArticle &&
        !relaxedPlaceFilter &&
        !hasPlaceSignal('${r.title} ${r.snippet}')) {
      continue;
    }
    var county = '';
    var district = '';
    if (address.isNotEmpty) {
      county = RegExp(r'(.+?[市縣])').firstMatch(address)?.group(1) ?? '';
      district = RegExp(r'[市縣](.+?[區鄉鎮市])').firstMatch(address)?.group(1) ?? '';
    }
    // 縣市／地區軟性判斷：地址明確是別的縣市才丟棄；
    // 標題摘要沒提縣市不代表不在該縣市（例如只寫「駁二」），
    // 先保留、縣市留白，補抓地址時再確認。
    if (request.county.isNotEmpty) {
      final shortCounty = request.county.replaceAll(RegExp(r'[市縣]$'), '');
      if (county.isNotEmpty && county != request.county) continue;
      if (county.isEmpty && text.contains(shortCounty)) {
        county = request.county;
      }
    }
    if (request.district.isNotEmpty) {
      if (district.isNotEmpty && district != request.district) continue;
      if (district.isEmpty && text.contains(request.district)) {
        district = request.district;
      }
    }
    // 分類推斷不誤殺：使用者選了分類就用該分類
    // （咖哩咖啡店同時是美食，不該因標題有「咖啡」被丟掉）
    final category = request.category.isNotEmpty
        ? request.category
        : _inferCategory(text, request.category);
    final normalizedUrl = r.url.replaceAll(RegExp(r'/$'), '').toLowerCase();
    if (!seenUrls.add(normalizedUrl)) continue;
    final nameAddressKey = '${_normalize(name)}|${_normalize(address)}';
    if (address.isNotEmpty && !seenNameAddress.add(nameAddressKey)) continue;

    var sourceName = creator.isNotEmpty ? creator : r.siteName.trim();
    if (sourceName.isEmpty) {
      final parts = r.title.split(RegExp(r'\s+[-|｜]\s+'));
      if (parts.length > 1 && parts.last.trim().length <= 20) {
        sourceName = parts.last.trim();
      } else {
        sourceName = uri.host.replaceFirst('www.', '');
      }
    }
    final notes = r.snippet.length > 120
        ? '${r.snippet.substring(0, 120)}…'
        : r.snippet;
    candidates.add(
      WebImportCandidate(
        name: name,
        category: category,
        county: county,
        district: district,
        address: address,
        notes: notes,
        sourceType: sourceType,
        sourceName: sourceName,
        sourceUrl: r.url,
      ),
    );
    if (candidates.length >= request.count * 2) break;
  }
  return candidates;
}


/// 明顯不是地點介紹的文字（新聞、公告、優惠、徵才、菜單價格表、
/// 活動報名、食譜做法、彙整名單等），匯入時一律丟棄。
bool isNonPlaceText(String text) {
  return RegExp(
    r'新聞|快訊|公告|優惠券|折扣碼|促銷活動|徵才|職缺|徵人|菜單價格|價格表|'
    r'價目表|訂位系統|外送平台|食譜|做法教學|料理教學|活動報名|報名表|'
    r'抽獎活動|得獎名單|排行榜|懶人包|總整理|彙整|精選\d+間|\d+間(必吃|推薦|名單)|'
    r'推薦\s*\d+間|TOP\s*\d+|top\d+|加盟|批發|團購開團',
  ).hasMatch(text);
}

/// 是否有明確地點訊號：地址、營業/位置資訊，或標題明確是
/// 店家/景點介紹（評論、食記、探店、必吃必去、店家景點類名詞）。
bool hasPlaceSignal(String text) {
  if (extractTaiwanAddress(text).isNotEmpty) return true;
  return RegExp(
    r'地址[:：]|營業時間|電話[:：]|捷運.{0,8}站|位於|座落|鄰近|'
    r'食記|評論|評價|探店|必吃|必去|必訪|打卡|造訪|'
    r'餐廳|咖啡店|咖啡廳|小吃|料理|火鍋|拉麵|燒肉|甜點店|麵包店|麵店|拌麵|冰店|食堂|餐館|早餐店|飲料店|烘焙|'
    r'景點|公園|博物館|美術館|老街|夜市|市場|觀光工廠|步道|瀑布|'
    r'海灘|湖畔|溫泉|寺廟|教堂|書店|選物店|餐酒館|居酒屋|茶館|'
    r'美食|好吃|推薦|開箱|人氣|排隊|新開幕|菜單|店家|景點介紹|旅遊|旅行|'
    r'[路街道巷弄][0-9]+號|駁二|商圈|園區|碼頭|車站',
  ).hasMatch(text);
}

/// 預設免申請收集；填了 API key 才改用 Gemini 進階模式
class SmartWebImportService implements WebImportService {
  SmartWebImportService({http.Client? client})
    : _free = FreeSearchWebImportService(client: client),
      _gemini = GeminiWebImportService(client: client);

  final FreeSearchWebImportService _free;
  final GeminiWebImportService _gemini;

  @override
  String? get lastCollectNote => _free.lastCollectNote;

  @override
  Future<List<WebImportCandidate>> collect(
    WebImportRequest request, {
    String apiKey = '',
    void Function(String message)? onProgress,
  }) {
    if (apiKey.trim().isNotEmpty) {
      return _gemini.collect(request, apiKey: apiKey, onProgress: onProgress);
    }
    return _free.collect(request, onProgress: onProgress);
  }
}
