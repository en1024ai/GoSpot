import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mei_shi_jing_dian_lei_da/models/web_import.dart';
import 'package:mei_shi_jing_dian_lei_da/services/web_import_service.dart';

void main() {
  group('buildFreeSearchQueries', () {
    test('指定名稱＋縣市＋分類組查詢', () {
      final queries = buildFreeSearchQueries(
        const WebImportRequest(
          county: '高雄市',
          category: '美食',
          creatorName: '虎麗笑嗨嗨',
        ),
      );
      expect(queries.first, '虎麗笑嗨嗨 高雄市 美食 食記 評論 地址');
      expect(queries, contains('虎麗笑嗨嗨 高雄市 美食'));
    });

    test('社群來源加 site 限定', () {
      final queries = buildFreeSearchQueries(
        const WebImportRequest(
          county: '高雄市',
          sourceTypes: ['網頁/部落格', 'Facebook', 'YouTube'],
        ),
      );
      expect(queries.length, 4);
      expect(queries[2], contains('site:facebook.com'));
      expect(queries[3], contains('site:youtube.com'));
    });
  });

  group('parseBraveResults', () {
    test('解析標題、cite 網址與摘要', () {
      const html = '''
<div class="result-content"><a href="/go/v1/abc">
<div class="site-name-content"><div class="desktop-small-semibold">虎麗笑嗨嗨</div>
<cite class="snippet-url">https://hoolee.tw <span>› kaohsiung-food</span></cite></div>
<div class="title search-snippet-title" title="一川拌麵高雄文化中心旁 - 虎麗笑嗨嗨">一川拌麵</div></a>
<div class="generic-snippet"><div class="content">主打五種風味拌麵，地址：高雄市苓雅區中正二路100號</div></div></div>
''';
      final results = parseBraveResults(html);
      expect(results.length, 1);
      expect(results.first.title, contains('一川拌麵'));
      expect(results.first.url, 'https://hoolee.tw/kaohsiung-food');
      expect(results.first.snippet, contains('中正二路100號'));
      expect(results.first.siteName, '虎麗笑嗨嗨');
    });
  });

  group('parseBingRssResults / parseDuckDuckGoResults', () {
    test('Bing RSS', () {
      const xml = '''<?xml version="1.0"?><rss><channel>
<item><title>阿婆冰店 - 虎麗笑嗨嗨</title><link>https://hoolee.tw/ice/</link>
<description>高雄市鹽埕區七賢三路98號，古早味冰品</description></item>
</channel></rss>''';
      final results = parseBingRssResults(xml);
      expect(results.length, 1);
      expect(results.first.url, 'https://hoolee.tw/ice/');
    });

    test('DuckDuckGo uddg 解碼', () {
      const html = '''
<a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fhoolee.tw%2Fice%2F&rut=x">阿婆冰店</a>
<a class="result__snippet">高雄市鹽埕區七賢三路98號</a>
''';
      final results = parseDuckDuckGoResults(html);
      expect(results.length, 1);
      expect(results.first.url, 'https://hoolee.tw/ice/');
      expect(results.first.snippet, contains('七賢三路'));
    });
  });

  group('candidatesFromSearchResults', () {
    const request = WebImportRequest(
      county: '高雄市',
      category: '美食',
      creatorName: '虎麗笑嗨嗨',
      count: 5,
    );

    test('保留指定來源單店、擷取地址、過濾彙整與他縣市', () {
      final candidates = candidatesFromSearchResults(const [
        FreeSearchResult(
          title: '一川拌麵文化中心旁 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/noodle/',
          snippet: '地址：高雄市苓雅區中正二路100號，拌麵好吃',
          siteName: '虎麗笑嗨嗨',
        ),
        FreeSearchResult(
          title: '高雄美食 彙整 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/category/kaohsiung-food/',
          snippet: '高雄美食清單',
        ),
        FreeSearchResult(
          title: '台南牛肉湯 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/tainan/',
          snippet: '台南市中西區民族路二段10號',
        ),
        FreeSearchResult(
          title: '別人的高雄拉麵推薦',
          url: 'https://example.com/ramen/',
          snippet: '高雄市左營區博愛二路5號',
        ),
      ], request);
      expect(candidates.length, 1);
      expect(candidates.first.name, '一川拌麵文化中心旁');
      expect(candidates.first.address, '高雄市苓雅區中正二路100號');
      expect(candidates.first.district, '苓雅區');
      expect(candidates.first.sourceName, '虎麗笑嗨嗨');
    });

    test('同連結去重、地址抓不到留白', () {
      final candidates = candidatesFromSearchResults(const [
        FreeSearchResult(
          title: '某咖啡店 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/cafe/',
          snippet: '高雄巷弄咖啡，氣氛好',
        ),
        FreeSearchResult(
          title: '某咖啡店 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/cafe',
          snippet: '高雄巷弄咖啡',
        ),
      ], const WebImportRequest(county: '高雄市', creatorName: '虎麗笑嗨嗨'));
      expect(candidates.length, 1);
      expect(candidates.first.address, '');
    });
  });

  group('FreeSearchWebImportService', () {
    test('第一來源被擋自動換下一個', () async {
      final client = MockClient((req) async {
        if (req.url.host.contains('brave')) {
          return http.Response('blocked', 403);
        }
        if (req.url.host.contains('bing')) {
          return http.Response(
            '<rss><channel><item><title>一川拌麵 - 虎麗笑嗨嗨</title>'
            '<link>https://hoolee.tw/noodle/</link>'
            '<description>高雄市苓雅區中正二路100號</description></item>'
            '</channel></rss>',
            200,
            headers: {'content-type': 'text/xml; charset=utf-8'},
          );
        }
        return http.Response('', 404);
      });
      final service = FreeSearchWebImportService(
        client: client,
        fetchPages: false,
      );
      final candidates = await service.collect(
        const WebImportRequest(county: '高雄市', creatorName: '虎麗笑嗨嗨'),
      );
      expect(candidates.length, 1);
      expect(candidates.first.name, '一川拌麵');
    });

    test('全部來源被擋給白話訊息', () async {
      final client = MockClient((_) async => http.Response('x', 403));
      final service = FreeSearchWebImportService(
        client: client,
        fetchPages: false,
      );
      expect(
        () => service.collect(const WebImportRequest(county: '高雄市')),
        throwsA(
          isA<WebImportException>().having(
            (e) => e.message,
            'message',
            contains('被擋'),
          ),
        ),
      );
    });

    test('開啟公開頁面補抓地址', () async {
      final client = MockClient((req) async {
        if (req.url.host.contains('brave')) {
          return http.Response.bytes(
            utf8.encode(
              '<div class="result-content">'
            '<cite class="snippet-url">https://hoolee.tw › noodle</cite>'
            '<div class="title search-snippet-title" title="一川拌麵 - 虎麗笑嗨嗨">x</div>'
              '<div class="generic-snippet"><div class="content">高雄拌麵推薦</div></div></div>',
            ),
            200,
          );
        }
        if (req.url.host == 'hoolee.tw') {
          return http.Response.bytes(
            utf8.encode('<html><body>店家地址：高雄市苓雅區中正二路100號</body></html>'),
            200,
          );
        }
        return http.Response('', 404);
      });
      final service = FreeSearchWebImportService(client: client);
      final candidates = await service.collect(
        const WebImportRequest(county: '高雄市', creatorName: '虎麗笑嗨嗨'),
      );
      expect(candidates.first.address, '高雄市苓雅區中正二路100號');
    });
  });

  test('extractTaiwanAddress 抓不到回空字串', () {
    expect(extractTaiwanAddress('高雄美食推薦，沒有地址'), '');
    expect(
      extractTaiwanAddress('地址 811高雄市楠梓區宏毅二路南四巷12號 好吃'),
      '高雄市楠梓區宏毅二路南四巷12號',
    );
  });
}
