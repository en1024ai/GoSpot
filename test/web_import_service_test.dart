import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mei_shi_jing_dian_lei_da/models/web_import.dart';
import 'package:mei_shi_jing_dian_lei_da/services/web_import_service.dart';

const _fakeCandidatesJson = '''
{"candidates":[
 {"name":"虎麗小吃","category":"美食","county":"高雄市","district":"楠梓區",
  "address":"高雄市楠梓區後昌路1號","phone":"","hours":"",
  "notes":"在地小吃","sourceType":"網頁/部落格","sourceName":"虎麗笑嗨嗨",
  "sourceUrl":"https://example.com/huli-1"},
 {"name":"別人的店","category":"美食","county":"高雄市","district":"左營區",
  "address":"高雄市左營區博愛路2號","sourceType":"網頁/部落格",
  "sourceName":"其他部落客","sourceUrl":"https://example.com/other"},
 {"name":"沒有連結的店","category":"美食","county":"高雄市","district":"楠梓區",
  "address":"","sourceType":"網頁/部落格","sourceName":"虎麗笑嗨嗨",
  "sourceUrl":""},
 {"name":"台北的店","category":"美食","county":"臺北市","district":"大安區",
  "address":"臺北市大安區忠孝東路3號","sourceType":"網頁/部落格",
  "sourceName":"虎麗笑嗨嗨","sourceUrl":"https://example.com/taipei"},
 {"name":"虎麗小吃","category":"美食","county":"高雄市","district":"楠梓區",
  "address":"高雄市楠梓區後昌路1號","sourceType":"網頁/部落格",
  "sourceName":"虎麗笑嗨嗨","sourceUrl":"https://example.com/huli-1"}
]}
''';

void main() {
  group('parseGeminiCandidates', () {
    test('指定名稱＋縣市時，只留來源相符且同縣市，並去重、丟無連結', () {
      final result = parseGeminiCandidates(
        _fakeCandidatesJson,
        const WebImportRequest(county: '高雄市', creatorName: '虎麗笑嗨嗨', count: 10),
      );
      expect(result.length, 1);
      expect(result.first.name, '虎麗小吃');
      expect(result.first.sourceName, '虎麗笑嗨嗨');
      expect(result.first.sourceUrl, 'https://example.com/huli-1');
      // 缺漏欄位留白，不推算
      expect(result.first.phone, '');
      expect(result.first.hours, '');
    });

    test('容忍 markdown code fence 與前後雜訊', () {
      final result = parseGeminiCandidates(
        '好的，以下是結果：\n```json\n$_fakeCandidatesJson\n```\n希望有幫助',
        const WebImportRequest(count: 10),
      );
      expect(result.length, 3); // 別人的店、台北的店也收，無連結與重複丟棄
    });

    test('來源類型不符丟棄', () {
      final result = parseGeminiCandidates(
        _fakeCandidatesJson,
        const WebImportRequest(sourceTypes: ['YouTube'], count: 10),
      );
      expect(result, isEmpty);
    });

    test('地址有縣市區而欄位留白時，用地址本身補', () {
      final result = parseGeminiCandidates(
        '{"candidates":[{"name":"某店","category":"咖啡","county":"",'
        '"district":"","address":"811高雄市楠梓區宏毅二路1號",'
        '"sourceType":"YouTube","sourceName":"某頻道",'
        '"sourceUrl":"https://example.com/v"}]}',
        const WebImportRequest(sourceTypes: ['YouTube']),
      );
      expect(result.first.county, '高雄市');
      expect(result.first.district, '楠梓區');
    });

    test('不是 JSON 時回空清單不丟例外', () {
      expect(
        parseGeminiCandidates('找不到相關介紹', const WebImportRequest()),
        isEmpty,
      );
    });
  });

  group('extract text', () {
    test('Interactions API 回應抽文字', () {
      final body = jsonEncode({
        'steps': [
          {
            'type': 'google_search_call',
            'arguments': {
              'queries': ['q'],
            },
          },
          {
            'type': 'model_output',
            'content': [
              {'type': 'text', 'text': '{"candidates":[]}'},
            ],
          },
        ],
      });
      expect(extractInteractionsText(body), '{"candidates":[]}');
    });

    test('generateContent 回應抽文字', () {
      final body = jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': '{"candidates":[]}'},
              ],
            },
          },
        ],
      });
      expect(extractGenerateContentText(body), '{"candidates":[]}');
    });
  });

  group('GeminiWebImportService（假 HTTP，不用真 key）', () {
    test('未填 key 直接告知，不發請求', () async {
      var called = false;
      final service = GeminiWebImportService(
        client: MockClient((_) async {
          called = true;
          return http.Response('{}', 200);
        }),
      );
      await expectLater(
        service.collect(const WebImportRequest(county: '高雄市')),
        throwsA(isA<WebImportNotConfiguredException>()),
      );
      expect(called, isFalse);
    });

    test('成功收集並帶正確標頭與 google_search 工具', () async {
      late http.Request captured;
      final service = GeminiWebImportService(
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'steps': [
                {
                  'type': 'model_output',
                  'content': [
                    {'type': 'text', 'text': _fakeCandidatesJson},
                  ],
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final result = await service.collect(
        const WebImportRequest(county: '高雄市', creatorName: '虎麗笑嗨嗨'),
        apiKey: 'FAKE_KEY_FOR_TEST',
      );
      expect(result.length, 1);
      expect(captured.headers['x-goog-api-key'], 'FAKE_KEY_FOR_TEST');
      expect(captured.body, contains('google_search'));
      expect(captured.body, contains('虎麗笑嗨嗨'));
    });

    test('key 無效給白話訊息', () async {
      final service = GeminiWebImportService(
        client: MockClient(
          (_) async => http.Response(
            '{"error":{"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}',
            400,
          ),
        ),
      );
      await expectLater(
        service.collect(const WebImportRequest(county: '高雄市'), apiKey: 'BAD'),
        throwsA(
          predicate(
            (e) => e is WebImportException && e.message.contains('API key 無效'),
          ),
        ),
      );
    });

    test('429 額度訊息', () async {
      final service = GeminiWebImportService(
        client: MockClient(
          (_) async =>
              http.Response('{"error":{"status":"RESOURCE_EXHAUSTED"}}', 429),
        ),
      );
      await expectLater(
        service.collect(const WebImportRequest(county: '高雄市'), apiKey: 'FAKE'),
        throwsA(
          predicate((e) => e is WebImportException && e.message.contains('額度')),
        ),
      );
    });
  });

  test('buildGeminiPrompt 含條件與只收指定來源', () {
    final prompt = buildGeminiPrompt(
      const WebImportRequest(
        county: '高雄市',
        district: '楠梓區',
        category: '美食',
        creatorName: '虎麗笑嗨嗨',
        keyword: '小吃',
        count: 5,
      ),
    );
    expect(prompt, contains('高雄市'));
    expect(prompt, contains('楠梓區'));
    expect(prompt, contains('只收「虎麗笑嗨嗨」'));
    expect(prompt, contains('小吃'));
    expect(prompt, contains('不要憑記憶編造'));
  });
}
