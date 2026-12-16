import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mei_shi_jing_dian_lei_da/models/place.dart';
import 'package:mei_shi_jing_dian_lei_da/services/backup_service.dart';

Place makePlace({
  String id = 'p1',
  String name = '測試牛肉麵',
  String address = '高雄市楠梓區測試路1號',
  double? latitude = 22.727,
  double? longitude = 120.32,
  int visitCount = 3,
}) {
  return Place(
    id: id,
    name: name,
    category: '美食',
    region: '高雄市楠梓區',
    address: address,
    phone: '07-1234567',
    hours: '11:00-20:00',
    notes: '湯頭好',
    sourceUrl: 'https://example.com/post',
    sourceName: '某部落格',
    sourceType: '網頁/部落格',
    latitude: latitude,
    longitude: longitude,
    coordinateLookupAt: DateTime(2026, 12, 15, 10),
    visitCount: visitCount,
    lastVisitedAt: DateTime(2026, 12, 10),
    createdAt: DateTime(2026, 12, 1, 9),
    updatedAt: DateTime(2026, 12, 10, 12),
  );
}

void main() {
  group('備份匯出／匯入往返', () {
    test('保留座標、到訪次數、來源與所有欄位', () {
      final place = makePlace();
      final text = BackupService.encodeBackup(
        places: [place],
        recentCenters: const [
          RadarCenter(label: '駁二', latitude: 22.62, longitude: 120.28),
        ],
        exportedAt: DateTime(2026, 12, 16, 13, 5),
      );

      final raw = jsonDecode(text) as Map<String, dynamic>;
      expect(raw['schema'], BackupService.schemaId);
      expect(raw['version'], BackupService.currentVersion);
      expect(raw['exportedAt'], isNotEmpty);
      // 備份不含 API key
      expect(text.toLowerCase(), isNot(contains('apikey')));
      expect(text.toLowerCase(), isNot(contains('gemini')));

      final data = BackupService.decodeBackup(text);
      expect(data.places, hasLength(1));
      expect(data.skippedInvalidCount, 0);
      expect(data.exportedAtLabel, '2026/12/16 13:05');
      final restored = data.places.single;
      expect(restored.id, place.id);
      expect(restored.name, place.name);
      expect(restored.category, place.category);
      expect(restored.region, place.region);
      expect(restored.address, place.address);
      expect(restored.phone, place.phone);
      expect(restored.hours, place.hours);
      expect(restored.notes, place.notes);
      expect(restored.sourceUrl, place.sourceUrl);
      expect(restored.sourceName, place.sourceName);
      expect(restored.sourceType, place.sourceType);
      expect(restored.latitude, place.latitude);
      expect(restored.longitude, place.longitude);
      expect(restored.hasCoordinates, isTrue);
      expect(restored.visitCount, 3);
      expect(restored.lastVisitedAt, place.lastVisitedAt);
      expect(restored.createdAt, place.createdAt);
      expect(restored.updatedAt, place.updatedAt);
      expect(data.recentCenters.single.label, '駁二');
    });

    test('無座標、未到訪的收藏也能往返', () {
      final text = BackupService.encodeBackup(
        places: [makePlace(latitude: null, longitude: null, visitCount: 0)],
      );
      final restored = BackupService.decodeBackup(text).places.single;
      expect(restored.hasCoordinates, isFalse);
      expect(restored.visitCount, 0);
      expect(restored.lastVisitedAt, isNotNull);
    });

    test('舊格式：直接貼收藏陣列也能還原', () {
      final text = jsonEncode([makePlace().toJson()]);
      final data = BackupService.decodeBackup(text);
      expect(data.places.single.name, '測試牛肉麵');
      expect(data.exportedAt, isNull);
    });

    test('舊格式：沒有 schema 但有 places 也能還原，壞分類歸其他、缺 id 補 id', () {
      final json = makePlace().toJson()
        ..remove('id')
        ..['category'] = '不存在的分類';
      final data = BackupService.decodeBackup(
        jsonEncode({
          'places': [json]
        }),
      );
      expect(data.places.single.category, '其他');
      expect(data.places.single.id, isNotEmpty);
    });

    test('無效筆數與備份內重複會跳過並計數', () {
      final good = makePlace().toJson();
      final text = jsonEncode({
        'schema': BackupService.schemaId,
        'version': 1,
        'places': [
          good,
          good, // 同 id 重複
          {'id': 'x', 'name': '  '}, // 沒店名
          '不是物件',
          makePlace(id: 'p2', name: '另一間', address: '高雄市左營區路2號').toJson(),
        ],
      });
      final data = BackupService.decodeBackup(text);
      expect(data.places, hasLength(2));
      expect(data.skippedDuplicateCount, 1);
      expect(data.skippedInvalidCount, 2);
    });
  });

  group('合併與取代', () {
    test('合併去重：同 id 或同店名＋同地址略過，現有保留', () {
      final existing = [
        makePlace(id: 'a', name: '甲店', address: '地址1', visitCount: 5),
        makePlace(id: 'b', name: '乙店', address: '地址2'),
      ];
      final incoming = [
        // 同 id（內容不同也不能覆蓋現有）
        makePlace(id: 'a', name: '甲店改名', address: '別的地址'),
        // 不同 id 但同店名＋同地址
        makePlace(id: 'zzz', name: '乙店', address: '地址2'),
        // 全新
        makePlace(id: 'c', name: '丙店', address: '地址3'),
      ];
      final result = BackupService.mergePlaces(existing, incoming);
      expect(result.addedCount, 1);
      expect(result.duplicateCount, 2);
      expect(result.places, hasLength(3));
      expect(result.places.first.name, '丙店');
      final kept = result.places.firstWhere((p) => p.id == 'a');
      expect(kept.name, '甲店');
      expect(kept.visitCount, 5);
    });

    test('合併到空清單（搬到新手機）全部加入、順序保留', () {
      final incoming = [
        makePlace(id: 'a', name: '甲店', address: '地址1'),
        makePlace(id: 'b', name: '乙店', address: '地址2'),
      ];
      final result = BackupService.mergePlaces(const [], incoming);
      expect(result.addedCount, 2);
      expect(result.places.map((p) => p.name), ['甲店', '乙店']);
    });

    test('取代就是備份內容本身（解析時已去重）', () {
      final text = BackupService.encodeBackup(
        places: [
          makePlace(id: 'a', name: '甲店', address: '地址1'),
          makePlace(id: 'b', name: '乙店', address: '地址2'),
        ],
      );
      final data = BackupService.decodeBackup(text);
      expect(data.places.map((p) => p.id), ['a', 'b']);
    });

    test('最近中心合併：現有優先、新標籤補上、上限 6 個', () {
      const existing = [
        RadarCenter(label: '家', latitude: 22.6, longitude: 120.3),
      ];
      const incoming = [
        RadarCenter(label: '家', latitude: 1, longitude: 1),
        RadarCenter(label: '駁二', latitude: 22.62, longitude: 120.28),
      ];
      final merged = BackupService.mergeCenters(existing, incoming);
      expect(merged.map((c) => c.label), ['家', '駁二']);
      expect(merged.first.latitude, 22.6);
    });
  });

  group('無效備份一律拒絕（不更動資料的前提）', () {
    test('空文字', () {
      expect(
        () => BackupService.decodeBackup('   '),
        throwsA(isA<BackupException>()),
      );
    });

    test('不是 JSON', () {
      expect(
        () => BackupService.decodeBackup('這不是備份文字'),
        throwsA(isA<BackupException>()),
      );
    });

    test('被截斷的 JSON', () {
      final text = BackupService.encodeBackup(places: [makePlace()]);
      expect(
        () => BackupService.decodeBackup(text.substring(0, text.length - 20)),
        throwsA(isA<BackupException>()),
      );
    });

    test('錯誤 schema', () {
      expect(
        () => BackupService.decodeBackup(
          jsonEncode({'schema': 'other-app-backup', 'places': []}),
        ),
        throwsA(isA<BackupException>()),
      );
    });

    test('較新版本備份要求先更新 App', () {
      expect(
        () => BackupService.decodeBackup(
          jsonEncode({
            'schema': BackupService.schemaId,
            'version': BackupService.currentVersion + 1,
            'places': [],
          }),
        ),
        throwsA(
          isA<BackupException>().having(
            (e) => e.message,
            'message',
            contains('較新版'),
          ),
        ),
      );
    });

    test('沒有 places 清單', () {
      expect(
        () => BackupService.decodeBackup(
          jsonEncode({'schema': BackupService.schemaId, 'version': 1}),
        ),
        throwsA(isA<BackupException>()),
      );
    });

    test('純數字／字串 JSON 不是備份', () {
      expect(
        () => BackupService.decodeBackup('123'),
        throwsA(isA<BackupException>()),
      );
      expect(
        () => BackupService.decodeBackup('"hello"'),
        throwsA(isA<BackupException>()),
      );
    });
  });
}
