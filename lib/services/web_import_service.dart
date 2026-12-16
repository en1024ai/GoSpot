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
  });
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
  Future<List<WebImportCandidate>> collect(
    WebImportRequest request, {
    String apiKey = '',
  }) async {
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
  Future<List<WebImportCandidate>> collect(
    WebImportRequest request, {
    String apiKey = '',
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

/// 預設用 Gemini API key 收集；有設後端 endpoint 時改用後端
WebImportService createWebImportService() {
  const endpoint = String.fromEnvironment('WEB_IMPORT_ENDPOINT');
  const apiKey = String.fromEnvironment('WEB_IMPORT_API_KEY');
  if (endpoint.isEmpty) return GeminiWebImportService();
  return HttpWebImportService(endpoint: endpoint, apiKey: apiKey);
}
