import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mei_shi_jing_dian_lei_da/models/web_import.dart';
import 'package:mei_shi_jing_dian_lei_da/services/web_import_service.dart';

/// 2026-12-16 回歸：虎麗笑嗨嗨＋高雄＋關鍵字駁二＋美食＋網頁/Facebook＋10 間
void main() {
  const request = WebImportRequest(
    county: '高雄市',
    category: '美食',
    sourceTypes: ['網頁/部落格', 'Facebook'],
    creatorName: '虎麗笑嗨嗨',
    keyword: '駁二',
    count: 10,
  );

  test('查詢階梯逐步放寬', () {
    final levels = buildFreeSearchQueryLevels(request);
    expect(levels.first.queries.first, '虎麗笑嗨嗨 高雄市 駁二 美食 食記 評論 地址');
    expect(levels.map((l) => l.label), contains('只用名稱＋關鍵字'));
    expect(levels.last.queries.first, '虎麗笑嗨嗨 食記 評論 地址');
  });

  test('咖哩咖啡店不因分類推斷被誤殺、縣市未提及不丟棄', () {
    final candidates = candidatesFromSearchResults(const [
      FreeSearchResult(
        title: '溫咖裏(高雄)駁二隱藏咖哩咖啡店!必點惡魔脆薯 - 虎麗笑嗨嗨',
        url: 'https://hoolee.tw/wunkalee/',
        snippet: '隱藏在鹽埕駁二藝術特區巷弄裡的咖哩咖啡店',
      ),
      FreeSearchResult(
        title: 'LAB PIER2 駁二店超美餐酒館 - 虎麗笑嗨嗨',
        url: 'https://hoolee.tw/lab-neobistro/',
        snippet: '駁二約會聚餐創意料理',
      ),
    ], request);
    expect(candidates.length, 2);
    expect(candidates.first.category, '美食');
  });

  test('彙整頁展開成單店文章連結', () {
    const html = '''
<a href="https://hoolee.tw/tag/xx/">駁二美食彙整</a>
<a href="https://hoolee.tw/wunkalee/">溫咖裏(高雄)駁二隱藏咖哩咖啡店</a>
<a href="https://hoolee.tw/lab-neobistro/">LAB PIER2 駁二店(高雄)超美城市餐酒館</a>
<a href="https://other.example.com/x/">別站的文章標題很長很長</a>
''';
    final links = parseListPageLinks(
      html,
      'https://hoolee.tw/tag/xx/',
      siteName: '虎麗笑嗨嗨',
    );
    expect(links.length, 2);
    final candidates = candidatesFromSearchResults(links, request);
    expect(candidates.length, 2);
    expect(candidates.first.sourceName, '虎麗笑嗨嗨');
  });

  test('完整條件無結果自動放寬並說明', () async {
    final client = MockClient((req) async {
      final q = req.url.queryParameters['q'] ?? '';
      if (req.url.host.contains('brave') && q == '虎麗笑嗨嗨') {
        return http.Response.bytes(
          utf8.encode(
            '<div class="result-content">'
            '<cite class="snippet-url">https://hoolee.tw › wunkalee</cite>'
            '<div class="title search-snippet-title" '
            'title="溫咖裏駁二咖哩咖啡店 - 虎麗笑嗨嗨">x</div>'
            '<div class="generic-snippet"><div class="content">'
            '高雄市鹽埕區大義街2號</div></div></div>',
          ),
          200,
        );
      }
      if (req.url.host.contains('brave')) {
        return http.Response('<html>no results</html>', 200);
      }
      return http.Response('blocked', 403);
    });
    final service = FreeSearchWebImportService(
      client: client,
      fetchPages: false,
    );
    final candidates = await service.collect(request);
    expect(candidates.length, 1);
    expect(service.lastCollectNote, contains('放寬'));
  });

  test('來源有結果但全被過濾時換下一個來源', () async {
    final client = MockClient((req) async {
      if (req.url.host.contains('brave')) {
        return http.Response.bytes(
          utf8.encode(
            '<div class="result-content">'
            '<cite class="snippet-url">https://example.com › x</cite>'
            '<div class="title search-snippet-title" title="別人的店">x</div>'
            '<div class="generic-snippet"><div class="content">高雄美食</div></div></div>',
          ),
          200,
        );
      }
      if (req.url.host.contains('duckduckgo')) {
        return http.Response.bytes(
          utf8.encode(
            '<a class="result__a" href="//duckduckgo.com/l/?uddg='
            'https%3A%2F%2Fhoolee.tw%2Fwunkalee%2F">'
            '溫咖裏駁二咖哩 - 虎麗笑嗨嗨</a>'
            '<a class="result__snippet">高雄市鹽埕區大義街2號</a>',
          ),
          200,
        );
      }
      return http.Response('blocked', 403);
    });
    final service = FreeSearchWebImportService(
      client: client,
      fetchPages: false,
    );
    final candidates = await service.collect(request);
    expect(candidates.length, 1);
    expect(candidates.first.sourceUrl, contains('hoolee.tw'));
  });
}
