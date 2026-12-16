import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mei_shi_jing_dian_lei_da/models/web_import.dart';
import 'package:mei_shi_jing_dian_lei_da/services/maps_import_service.dart';
import 'package:mei_shi_jing_dian_lei_da/services/web_import_service.dart';

void main() {
  group('網路匯入 1.2.5 平衡', () {
    test('查詢不再三詞全 AND，原條件優先', () {
      final queries = buildFreeSearchQueries(
        const WebImportRequest(
          county: '高雄市',
          keyword: '駁二',
          category: '美食',
          creatorName: '虎麗笑嗨嗨',
        ),
      );
      expect(queries.first, '虎麗笑嗨嗨 高雄市 駁二 美食');
      expect(queries, contains('虎麗笑嗨嗨 高雄市 駁二 美食 食記'));
      expect(queries.any((q) => q.contains('食記 評論 地址')), isFalse);
    });

    test('摘要提到優惠/排行榜不誤殺有地址真店家', () {
      final candidates = candidatesFromSearchResults(
        const [
          FreeSearchResult(
            title: '溫咖裏駁二店 - 虎麗笑嗨嗨',
            url: 'https://hoolee.tw/warm/',
            snippet: '高雄市鹽埕區大義街2號，優惠活動與排行榜常客',
            siteName: '虎麗笑嗨嗨',
          ),
        ],
        const WebImportRequest(
          county: '高雄市',
          keyword: '駁二',
          category: '美食',
          creatorName: '虎麗笑嗨嗨',
        ),
      );
      expect(candidates.length, 1);
      expect(candidates.first.address, contains('大義街2號'));
    });

    test('指定來源文章標題無地點詞也保留，非地點標題仍丟', () {
      final candidates = candidatesFromSearchResults(
        const [
          FreeSearchResult(
            title: '鹽埕老屋下午茶 - 虎麗笑嗨嗨',
            url: 'https://hoolee.tw/oldhouse/',
            snippet: '駁二附近巷弄，老屋氛圍',
            siteName: '虎麗笑嗨嗨',
          ),
          FreeSearchResult(
            title: '高雄優惠券總整理 - 虎麗笑嗨嗨',
            url: 'https://hoolee.tw/coupon/',
            snippet: '折扣碼整理',
            siteName: '虎麗笑嗨嗨',
          ),
        ],
        const WebImportRequest(county: '高雄市', creatorName: '虎麗笑嗨嗨'),
      );
      expect(candidates.map((c) => c.name), ['鹽埕老屋下午茶']);
    });

    test('Brave 真實 href 優先於截斷 cite', () {
      const html = '''
<div class="result-content"><a href="https://hoolee.tw/noodle-shop/">
<div class="desktop-small-semibold">虎麗笑嗨嗨</div>
<cite class="snippet-url">https://hoolee.tw <span>› category</span></cite>
<div class="title search-snippet-title" title="一川拌麵 - 虎麗笑嗨嗨">x</div></a>
<div class="generic-snippet"><div class="content">高雄拌麵</div></div></div>
''';
      final results = parseBraveResults(html);
      expect(results.first.url, 'https://hoolee.tw/noodle-shop/');
    });

    test('嚴格篩選全丟時自動放寬重試', () async {
      final client = MockClient((req) async {
        if (req.url.host.contains('brave')) {
          return http.Response.bytes(
            utf8.encode(
              '<div class="result-content"><a href="https://example.com/place1/">'
              '<div class="desktop-small-semibold">某部落格</div>'
              '<cite class="snippet-url">https://example.com › place1</cite>'
              '<div class="title search-snippet-title" title="巷弄小店">x</div></a>'
              '<div class="generic-snippet"><div class="content">高雄巷弄裡的小店</div></div></div>',
            ),
            200,
          );
        }
        return http.Response('', 404);
      });
      final service =
          FreeSearchWebImportService(client: client, fetchPages: false);
      final candidates = await service.collect(
        const WebImportRequest(county: '高雄市', category: '美食', count: 5),
      );
      expect(candidates, isNotEmpty);
      expect(service.lastCollectNote, contains('放寬'));
    });
  });

  group('Google 地圖連結 1.2.5', () {
    test('接受各種 Google 地圖網域', () {
      for (final url in [
        'https://maps.app.goo.gl/abc',
        'https://share.google/abc',
        'https://www.google.com/maps/place/x',
        'https://google.com/maps/place/x',
        'https://www.google.com.tw/maps/place/x',
        'https://maps.google.com.tw/maps?q=x',
      ]) {
        expect(MapsImportService.isGoogleMapsUrl(url), isTrue, reason: url);
      }
      expect(
        MapsImportService.isGoogleMapsUrl('https://example.com/maps'),
        isFalse,
      );
    });

    test('place 連結含座標與店名', () {
      final r = MapsImportService.parseMapsUrl(
        Uri.parse(
          'https://www.google.com/maps/place/'
          '%E5%AE%8F%E6%AF%85%E7%B6%B2%E7%90%83%E5%A0%B4/'
          '@22.7225,120.2899,17z/data=!3d22.7225!4d120.2899',
        ),
        sourceUrl: 'x',
      );
      expect(r.name, '宏毅網球場');
      expect(r.latitude, closeTo(22.7225, 0.0001));
      expect(r.longitude, closeTo(120.2899, 0.0001));
    });

    test('q 參數地址店名黏在一起拆分', () {
      final r = MapsImportService.parseMapsUrl(
        Uri.parse(
          'https://www.google.com/maps/search/?api=1&query='
          '811%E9%AB%98%E9%9B%84%E5%B8%82%E6%A5%A0%E6%A2%93%E5%8D%80'
          '%E5%AE%8F%E6%AF%85%E4%BA%8C%E8%B7%AF12%E8%99%9F'
          '%E5%AE%8F%E6%AF%85%E7%B6%B2%E7%90%83%E5%A0%B4',
        ),
        sourceUrl: 'x',
      );
      expect(r.name, '宏毅網球場');
      expect(r.address, contains('宏毅二路12號'));
      expect(r.region, '高雄市楠梓區');
    });

    test('og:title meta 補店名地址座標', () {
      const html = '<html><head>'
          '<meta property="og:title" content="溫咖裏 · 803高雄市鹽埕區大義街2號">'
          '<meta property="og:image" content="https://maps.googleapis.com/maps/api/staticmap?center=22.6203%2C120.2820">'
          '</head></html>';
      final r = MapsImportService.parseMapsHtml(html, sourceUrl: 'x');
      expect(r.name, '溫咖裏');
      expect(r.address, contains('大義街2號'));
      expect(r.latitude, closeTo(22.6203, 0.0001));
    });

    test('iPhone 分享文字含店名地址與短連結，轉址失敗仍填入', () async {
      final client = MockClient((_) async => http.Response('x', 500));
      final service = MapsImportService(client: client);
      final r = await service.importFromText(
        '宏毅網球場\n811高雄市楠梓區宏毅二路12號\nhttps://maps.app.goo.gl/abc123',
      );
      expect(r.name, '宏毅網球場');
      expect(r.address, contains('宏毅二路12號'));
      expect(r.region, '高雄市楠梓區');
    });

    test('短連結中間被空格斷開也能還原（gb7BdQMWNovkpSy48 案例）', () async {
      Uri? requested;
      final client = MockClient((req) async {
        requested = req.url;
        return http.Response.bytes(
          utf8.encode(
            '<html><head><meta property="og:title" '
            'content="某店家 · 800高雄市新興區中正三路1號"></head></html>',
          ),
          200,
        );
      });
      final service = MapsImportService(client: client);
      final r = await service.importFromText(
        'https://maps.app.goo.gl/gb7BdQMWN ovkpSy48?g_st=ac',
      );
      expect(requested.toString(),
          'https://maps.app.goo.gl/gb7BdQMWNovkpSy48?g_st=ac');
      expect(r.name, '某店家');
      expect(r.address, contains('中正三路1號'));
    });

    test('只有 cid 且抓不到資料時給明確手動補法', () async {
      final client = MockClient(
        (_) async => http.Response('<html><head></head></html>', 200),
      );
      final service = MapsImportService(client: client);
      expect(
        () => service.importFromText(
          'https://www.google.com/maps?cid=123456789',
        ),
        throwsA(
          isA<MapsImportException>().having(
            (e) => e.message,
            'message',
            contains('複製貼到表單'),
          ),
        ),
      );
    });
  });
}
