import 'package:flutter_test/flutter_test.dart';
import 'package:mei_shi_jing_dian_lei_da/models/place.dart';
import 'package:mei_shi_jing_dian_lei_da/utils/region_scope.dart';

Place place(
  String name,
  String region, {
  String category = '美食',
  double? latitude,
  double? longitude,
  int visitCount = 0,
}) {
  final now = DateTime(2026, 12, 16);
  return Place(
    id: name,
    name: name,
    region: region,
    category: category,
    latitude: latitude,
    longitude: longitude,
    visitCount: visitCount,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  final places = [
    place('高雄美食', '高雄市楠梓區', latitude: 22.72, longitude: 120.32, visitCount: 2),
    place('高雄咖啡', '高雄市前金區', category: '咖啡', latitude: 22.63, longitude: 120.30),
    place('台北景點', '臺北市大安區', category: '景點', latitude: 25.03, longitude: 121.54),
    place('無座標店', '高雄市楠梓區'),
  ];

  group('CollectionMapConditions 條件套用', () {
    test('預設全國全部，草稿未套用不影響已套用結果', () {
      const applied = CollectionMapConditions();
      final draft = applied.copyWith(
        mode: CollectionMapScopeMode.county,
        county: '高雄市',
      );
      // 地圖顯示已套用條件：改草稿不會改變已套用的篩選結果。
      expect(applied.apply(places).length, 4);
      expect(draft.apply(places).length, 3);
      expect(draft == applied, isFalse);
    });

    test('縣市＋分類＋到訪一起生效', () {
      const conditions = CollectionMapConditions(
        mode: CollectionMapScopeMode.county,
        county: '高雄市',
        category: '美食',
        visit: VisitFilter.visited,
      );
      expect(conditions.apply(places).map((p) => p.name), ['高雄美食']);
    });

    test('地區模式只顯示該區', () {
      const conditions = CollectionMapConditions(
        mode: CollectionMapScopeMode.district,
        county: '高雄市',
        district: '楠梓區',
      );
      expect(
        conditions.apply(places).map((p) => p.name),
        ['高雄美食', '無座標店'],
      );
    });

    test('條件摘要文字', () {
      expect(const CollectionMapConditions().summary, '全國');
      expect(
        const CollectionMapConditions(
          mode: CollectionMapScopeMode.district,
          county: '高雄市',
          district: '楠梓區',
          category: '美食',
          visit: VisitFilter.visited,
        ).summary,
        '高雄市・楠梓區・美食・已到訪',
      );
      expect(
        const CollectionMapConditions(
          mode: CollectionMapScopeMode.county,
          county: kOtherCounty,
        ).summary,
        '其他（地區未填）',
      );
    });
  });

  group('mapFitTargetOf 縮放範圍', () {
    test('多點涵蓋全部座標、無座標不計入', () {
      final target = mapFitTargetOf(places)!;
      expect(target.pointCount, 3);
      expect(target.isSinglePoint, isFalse);
      expect(target.minLatitude, 22.63);
      expect(target.maxLatitude, 25.03);
      expect(target.minLongitude, 120.30);
      expect(target.maxLongitude, 121.54);
      expect(target.maxZoom, 16);
    });

    test('單點置中與建議 zoom', () {
      final target = mapFitTargetOf([places.first])!;
      expect(target.isSinglePoint, isTrue);
      expect(target.centerLatitude, 22.72);
      expect(target.centerLongitude, 120.32);
      expect(target.singlePointZoom, 15);
    });

    test('全無座標回傳 null（不亂縮放）', () {
      expect(mapFitTargetOf([places.last]), isNull);
      expect(mapFitTargetOf(const []), isNull);
    });
  });
}
