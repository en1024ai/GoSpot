import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/web_import.dart';

class WebImportNotConfiguredException implements Exception {
  final String message;
  const WebImportNotConfiguredException([
    this.message = '網路匯入尚未串接後端服務。',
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
/// 誠實說明：Space 版的「網路匯入」靠的是背景 AI 搜尋任務，
/// 手機 App 內無法直接複製，也不能在 App 裡偷抓 FB/IG
/// （登入牆與平台條款）。要真正收集，需要一個後端服務
/// （或搜尋 API key）來搜尋公開文章並回傳候選清單。
///
/// 串接方式：部署一個接受 POST JSON（WebImportRequest.toJson）
/// 並回傳 `{"candidates": [WebImportCandidate JSON...]}` 的後端，
/// 執行時以 --dart-define 傳入：
///   flutter run \
///     --dart-define=WEB_IMPORT_ENDPOINT=https://你的後端/collect \
///     --dart-define=WEB_IMPORT_API_KEY=你的金鑰
/// 詳見 README「網路匯入的限制與串接」。
abstract class WebImportService {
  Future<List<WebImportCandidate>> collect(WebImportRequest request);
}

/// 未設定後端時的實作：明確告知，不假裝有收集到資料。
class UnconfiguredWebImportService implements WebImportService {
  const UnconfiguredWebImportService();

  @override
  Future<List<WebImportCandidate>> collect(WebImportRequest request) async {
    throw const WebImportNotConfiguredException(
      '網路匯入需要後端服務或搜尋 API key 才能真正收集公開介紹，'
      '目前尚未設定。請看 README 的串接說明；'
      '在串接前，可以先用 Google 地圖連結匯入或手動新增。',
    );
  }
}

/// 串接自架後端的實作（請求/回應格式見上方說明）。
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
  Future<List<WebImportCandidate>> collect(WebImportRequest request) async {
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
              if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
            },
            body: jsonEncode(request.toJson()),
          )
          .timeout(const Duration(seconds: 60));
    } catch (e) {
      throw WebImportException('連不上網路匯入後端：$e');
    }
    if (response.statusCode != 200) {
      throw WebImportException(
        '網路匯入後端回應 ${response.statusCode}，請稍後再試。',
      );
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

    // 指定名稱時，來源名稱不符的剔除，避免混入其他人的推薦
    final creator = request.creatorName.trim();
    if (creator.isNotEmpty) {
      candidates = candidates
          .where((c) => c.sourceName.contains(creator))
          .toList();
    }
    // 指定縣市時，只留該縣市
    if (request.county.isNotEmpty) {
      candidates =
          candidates.where((c) => c.county == request.county).toList();
    }
    return candidates.take(request.count).toList();
  }
}

/// 依 --dart-define 設定選擇實作
WebImportService createWebImportService() {
  const endpoint = String.fromEnvironment('WEB_IMPORT_ENDPOINT');
  const apiKey = String.fromEnvironment('WEB_IMPORT_API_KEY');
  if (endpoint.isEmpty) return const UnconfiguredWebImportService();
  return HttpWebImportService(endpoint: endpoint, apiKey: apiKey);
}
