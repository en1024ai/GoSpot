import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:mei_shi_jing_dian_lei_da/models/place.dart';
import 'package:mei_shi_jing_dian_lei_da/models/web_import.dart';
import 'package:mei_shi_jing_dian_lei_da/services/coordinate_backfill_service.dart';
import 'package:mei_shi_jing_dian_lei_da/services/geocoding_service.dart';
import 'package:mei_shi_jing_dian_lei_da/services/web_import_service.dart';
import 'package:mei_shi_jing_dian_lei_da/widgets/bottom_safe.dart';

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

Place makePlace({
  String name = '溫咖裏',
  String address = '',
  String region = '高雄市鹽埕區',
  int version = 0,
}) {
  final now = DateTime(2026, 12, 16);
  return Place(
    id: '1',
    name: name,
    address: address,
    region: region,
    coordinateLookupVersion: version,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('地圖定位查詢階梯', () {
    test('地址查不到時依序試簡化地址、店名＋地址、店名＋地區', () async {
      final fake = FakeGeocoder({
        '溫咖裏 高雄市鹽埕區': const GeocodeResult(
          point: LatLng(22.62, 120.28),
          displayName: '溫咖裏, 鹽埕區, 高雄市',
        ),
      });
      final outcome = await PlaceGeocoder(
        fake,
        delayBetweenQueries: Duration.zero,
      ).geocodePlace(
        name: '溫咖裏',
        address: '813高雄市鹽埕區瀨南街8號之1 2樓',
        region: '高雄市鹽埕區',
      );
      expect(outcome.succeeded, isTrue);
      expect(fake.queries.first, '813高雄市鹽埕區瀨南街8號之1 2樓');
      expect(fake.queries, contains('高雄市鹽埕區瀨南街8號'));
      expect(fake.queries.last, '溫咖裏 高雄市鹽埕區');
    });

    test('只有店名＋地區也能補座標；結果縣市不符不採信', () async {
      final fake = FakeGeocoder({
        '溫咖裏 高雄市鹽埕區': const GeocodeResult(
          point: LatLng(25.03, 121.56),
          displayName: '溫咖裏, 大安區, 台北市',
        ),
      });
      final service = CoordinateBackfillService(
        fake,
        delayBetweenRequests: Duration.zero,
      );
      final result = await service.backfill([makePlace()]);
      expect(result.succeeded, 0);
      expect(result.failedPlaces.single.hasCoordinates, isFalse);
      expect(result.failedReasons['1'], contains('對不上'));
    });

    test('地區中心點（顯示名稱無店名）不採信，避免亂標', () {
      const result = GeocodeResult(
        point: LatLng(22.62, 120.28),
        displayName: '鹽埕區, 高雄市',
      );
      expect(
        isPlausibleGeocodeResult(
          result,
          name: '溫咖裏',
          address: '',
          region: '高雄市鹽埕區',
          kind: GeocodeQueryKind.nameRegion,
        ),
        isFalse,
      );
      expect(isInTaiwanBounds(22.62, 120.28), isTrue);
      expect(isInTaiwanBounds(35.68, 139.69), isFalse);
    });

    test('簡化地址拿掉郵遞區號、樓層、之號', () {
      expect(
        simplifyTaiwanAddress('813高雄市鹽埕區瀨南街8號之1 2樓'),
        '高雄市鹽埕區瀨南街8號',
      );
    });
  });

  group('匯入地點性過濾', () {
    const request = WebImportRequest(
      county: '高雄市',
      category: '美食',
      creatorName: '虎麗笑嗨嗨',
      count: 10,
    );

    test('新聞/優惠/徵才/菜單表/泛文丟棄，食記評論保留', () {
      final candidates = candidatesFromSearchResults(const [
        FreeSearchResult(
          title: '高雄美食節活動公告 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/news/',
          snippet: '高雄市政府公告活動資訊',
        ),
        FreeSearchResult(
          title: '某餐廳優惠券折扣碼 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/coupon/',
          snippet: '高雄餐廳優惠',
        ),
        FreeSearchResult(
          title: '高雄餐廳徵才職缺 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/job/',
          snippet: '誠徵外場人員',
        ),
        FreeSearchResult(
          title: '今天天氣真好 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/diary/',
          snippet: '高雄日常隨筆',
        ),
        FreeSearchResult(
          title: '溫咖裏食記評論 - 虎麗笑嗨嗨',
          url: 'https://hoolee.tw/wunkalee/',
          snippet: '地址：高雄市鹽埕區瀨南街8號，咖哩好吃',
        ),
      ], request);
      expect(candidates.length, 1);
      expect(candidates.single.name, contains('溫咖裏'));
    });

    test('彙整頁展開的單店文章保留（店名標題無訊號詞）', () {
      final candidates = candidatesFromSearchResults(const [
        FreeSearchResult(
          title: '明宏拔絲地瓜',
          url: 'https://hoolee.tw/minghong/',
          siteName: '虎麗笑嗨嗨',
          fromListPage: true,
        ),
      ], request);
      expect(candidates.length, 1);
    });

    test('isNonPlaceText / hasPlaceSignal', () {
      expect(isNonPlaceText('高雄10間必吃推薦'), isTrue);
      expect(isNonPlaceText('溫咖裏食記'), isFalse);
      expect(hasPlaceSignal('地址：高雄市鹽埕區瀨南街8號'), isTrue);
      expect(hasPlaceSignal('今天天氣真好'), isFalse);
    });
  });

  group('底部安全區', () {
    testWidgets('底部留白含系統工具列高度', (tester) async {
      late double inset;
      late EdgeInsets padding;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              viewPadding: EdgeInsets.only(bottom: 48),
            ),
            child: Builder(
              builder: (context) {
                inset = bottomSafeInset(context);
                padding = scrollBottomPadding(context, extra: 72);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(inset, 48);
      expect(padding.bottom, 16 + 72 + 48);
    });
  });
}
