import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:mei_shi_jing_dian_lei_da/models/place.dart';
import 'package:mei_shi_jing_dian_lei_da/services/coordinate_backfill_service.dart';
import 'package:mei_shi_jing_dian_lei_da/services/geocoding_service.dart';
import 'package:mei_shi_jing_dian_lei_da/utils/coordinates.dart';

Place place(
  String id, {
  String address = '',
  double? latitude,
  double? longitude,
  DateTime? coordinateLookupAt,
}) {
  final now = DateTime(2026, 12, 16);
  return Place(
    id: id,
    name: '店$id',
    address: address,
    latitude: latitude,
    longitude: longitude,
    coordinateLookupAt: coordinateLookupAt,
    createdAt: now,
    updatedAt: now,
  );
}

class FakeGeocoder implements CoordinateGeocoder {
  FakeGeocoder(this.results);
  final Map<String, GeocodeResult?> results;
  final List<String> queries = [];

  @override
  Future<GeocodeResult?> geocode(String query) async {
    queries.add(query);
    return results[query];
  }
}

void main() {
  group('座標解析與驗證', () {
    test('貼上「22.62, 120.31」拆成緯經度', () {
      expect(parseCoordinatePair('22.62, 120.31'),
          const CoordinatePair(22.62, 120.31));
      expect(parseCoordinatePair(' 22.62 120.31 '),
          const CoordinatePair(22.62, 120.31));
      expect(parseCoordinatePair('22.62，120.31'),
          const CoordinatePair(22.62, 120.31));
    });

    test('格式錯誤或超出範圍回傳 null，不猜測', () {
      expect(parseCoordinatePair(''), isNull);
      expect(parseCoordinatePair('高雄市'), isNull);
      expect(parseCoordinatePair('91, 120.31'), isNull);
      expect(parseCoordinatePair('22.62, 181'), isNull);
      expect(parseCoordinatePair('22.62'), isNull);
      expect(isValidLatitude(-90), isTrue);
      expect(isValidLongitude(180), isTrue);
      expect(hasValidCoordinates(22.62, null), isFalse);
    });

    test('舊資料無座標欄位相容；不完整座標視為未定位', () {
      final old = Place.fromJson({
        'id': '1',
        'name': '舊店',
        'address': '高雄市前金區中正四路1號',
        'createdAt': '2026-12-01T00:00:00.000',
        'updatedAt': '2026-12-01T00:00:00.000',
      });
      expect(old.hasCoordinates, isFalse);
      expect(old.canGeocodeFromAddress, isTrue);

      final partial = Place.fromJson({
        'id': '2',
        'name': '半套座標',
        'latitude': 22.62,
        'createdAt': '2026-12-01T00:00:00.000',
        'updatedAt': '2026-12-01T00:00:00.000',
      });
      expect(partial.hasCoordinates, isFalse);
      expect(partial.latitude, isNull);
      expect(partial.longitude, isNull);
    });

    test('座標序列化 round-trip 含查詢時間', () {
      final original = place(
        '1',
        address: '高雄市前金區中正四路1號',
        latitude: 22.62,
        longitude: 120.31,
        coordinateLookupAt: DateTime(2026, 12, 16, 12),
      );
      final restored = Place.fromJson(original.toJson());
      expect(restored.coordinateLabel, '22.620000, 120.310000');
      expect(restored.coordinateLookupAt, DateTime(2026, 12, 16, 12));
    });
  });

  group('批次補座標（假 geocode）', () {
    test('有地址無座標自動補上並寫回；已有座標不重查', () async {
      final fake = FakeGeocoder({
        '高雄市前金區中正四路1號': const GeocodeResult(
          point: LatLng(22.62, 120.31),
          displayName: '高雄市前金區',
        ),
      });
      final service = CoordinateBackfillService(
        fake,
        delayBetweenRequests: Duration.zero,
      );
      final result = await service.backfill([
        place('1', address: '高雄市前金區中正四路1號'),
        place('2', address: '台北市', latitude: 25.03, longitude: 121.56),
      ], now: DateTime(2026, 12, 16, 12));

      expect(fake.queries, ['高雄市前金區中正四路1號']);
      expect(result.succeeded, 1);
      expect(result.updatedPlaces.single.hasCoordinates, isTrue);
      expect(
          result.updatedPlaces.single.coordinateLabel, '22.620000, 120.310000');
    });

    test('定位不到留白並記錄時間；自動模式不重查，手動 force 可重試', () async {
      final fake = FakeGeocoder({'找不到的地址': null});
      final service = CoordinateBackfillService(
        fake,
        delayBetweenRequests: Duration.zero,
      );
      final first = await service.backfill(
        [place('1', address: '找不到的地址')],
        now: DateTime(2026, 12, 16, 12),
      );
      expect(first.failedPlaces.single.hasCoordinates, isFalse);
      expect(first.failedPlaces.single.coordinateLookupAt,
          DateTime(2026, 12, 16, 12));

      final autoAgain = await service.backfill(first.failedPlaces);
      expect(autoAgain.attempted, 0);
      expect(autoAgain.skippedAlreadyTried, 1);
      final queriesAfterFirst = fake.queries.length;
      expect(queriesAfterFirst, greaterThan(1)); // 查詢階梯逐一試

      final manual = await service.backfill(first.failedPlaces, force: true);
      expect(manual.attempted, 1);
      expect(fake.queries.length, greaterThan(queriesAfterFirst));
    });

    test('無地址也無地區不猜座標；單次上限與進度', () async {
      final fake = FakeGeocoder({
        '地址A':
            const GeocodeResult(point: LatLng(22.6, 120.3), displayName: 'A'),
        '地址B':
            const GeocodeResult(point: LatLng(22.7, 120.4), displayName: 'B'),
      });
      final service = CoordinateBackfillService(
        fake,
        delayBetweenRequests: Duration.zero,
      );
      final progress = <String>[];
      final result = await service.backfill(
        [
          place('1', address: '地址A'),
          place('2', address: '地址B'),
          place('3'),
        ],
        limit: 1,
        onProgress: (done, total) => progress.add('$done/$total'),
      );
      expect(result.succeeded, 1);
      expect(result.remaining, 1);
      expect(result.skippedNoAddress, 1);
      expect(progress, ['0/1', '1/1']);
      expect(result.summary, contains('沒有地址也沒有地區'));
    });

    test('needsAutoBackfill：舊版失敗會用新階梯重試，新版失敗不重查', () {
      expect(
        CoordinateBackfillService.needsAutoBackfill(place('1', address: '高雄市')),
        isTrue,
      );
      expect(
        CoordinateBackfillService.needsAutoBackfill(place('2')),
        isFalse,
      );
      // 舊版只查地址失敗（有時間、版本 0）：升版後自動再試
      expect(
        CoordinateBackfillService.needsAutoBackfill(
            place('3', address: '高雄市', coordinateLookupAt: DateTime(2026))),
        isTrue,
      );
    });
  });
}
