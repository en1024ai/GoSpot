import 'package:flutter_test/flutter_test.dart';
import 'package:mei_shi_jing_dian_lei_da/models/place.dart';
import 'package:mei_shi_jing_dian_lei_da/utils/region_scope.dart';
import 'package:mei_shi_jing_dian_lei_da/widgets/filter_bar.dart';

Place makePlace({
  String name = '測試店',
  String category = '美食',
  String region = '高雄市楠梓區',
  int visitCount = 0,
  DateTime? lastVisitedAt,
}) {
  final now = DateTime(2026, 12, 16);
  return Place(
    id: name,
    name: name,
    category: category,
    region: region,
    visitCount: visitCount,
    lastVisitedAt: lastVisitedAt,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('到訪次數模型', () {
    test('預設 0 次、未到訪', () {
      final place = makePlace();
      expect(place.visitCount, 0);
      expect(place.hasVisited, isFalse);
      expect(place.visitLabel, '未到訪');
      expect(place.lastVisitedLabel, '');
    });

    test('打卡 +1 並更新最近日期', () {
      final at = DateTime(2026, 12, 25, 12, 30);
      final once = makePlace().checkIn(at: at);
      expect(once.visitCount, 1);
      expect(once.hasVisited, isTrue);
      expect(once.visitLabel, '已到訪 1 次');
      expect(once.lastVisitedLabel, '2026/12/25');

      final twice = once.checkIn(at: DateTime(2026, 12, 26));
      expect(twice.visitCount, 2);
      expect(twice.lastVisitedLabel, '2026/12/26');
    });

    test('修正次數不小於 0，歸零清除最近日期', () {
      final place = makePlace(visitCount: 2, lastVisitedAt: DateTime(2026, 12, 1));
      expect(place.adjustVisitCount(-1).visitCount, 1);
      final zero = place.adjustVisitCount(-5);
      expect(zero.visitCount, 0);
      expect(zero.lastVisitedAt, isNull);
      expect(makePlace().adjustVisitCount(-1).visitCount, 0);
    });

    test('直接設定次數：負數歸 0、由 0 設定補今天日期', () {
      final at = DateTime(2026, 12, 20);
      final set = makePlace().withVisitCount(3, at: at);
      expect(set.visitCount, 3);
      expect(set.lastVisitedLabel, '2026/12/20');
      expect(makePlace(visitCount: 3).withVisitCount(-2).visitCount, 0);
    });

    test('序列化 round-trip 保留次數與日期', () {
      final place = makePlace(visitCount: 4, lastVisitedAt: DateTime(2026, 11, 3));
      final restored = Place.fromJson(place.toJson());
      expect(restored.visitCount, 4);
      expect(restored.lastVisitedLabel, '2026/11/03');
    });

    test('舊資料缺到訪欄位視為 0 次', () {
      final restored = Place.fromJson({
        'id': 'old',
        'name': '舊收藏',
        'createdAt': '2026-12-12T00:00:00',
        'updatedAt': '2026-12-12T00:00:00',
      });
      expect(restored.visitCount, 0);
      expect(restored.hasVisited, isFalse);
      expect(restored.lastVisitedAt, isNull);
    });

    test('壞值（負數、字串）安全處理', () {
      Map<String, dynamic> json(Object? count) => {
            'id': 'x',
            'name': '店',
            'visitCount': count,
            'createdAt': '2026-12-12T00:00:00',
            'updatedAt': '2026-12-12T00:00:00',
          };
      expect(Place.fromJson(json(-3)).visitCount, 0);
      expect(Place.fromJson(json('2')).visitCount, 2);
      expect(Place.fromJson(json('abc')).visitCount, 0);
    });
  });

  group('到訪篩選', () {
    final places = [
      makePlace(name: '去過的', visitCount: 2),
      makePlace(name: '沒去過的'),
      makePlace(name: '咖啡去過', category: '咖啡', visitCount: 1),
    ];

    test('清單篩選：已到訪／未到訪／全部', () {
      final filter = PlaceFilter()..visit = VisitFilter.visited;
      expect(filter.apply(places).map((p) => p.name), ['去過的', '咖啡去過']);
      filter.visit = VisitFilter.unvisited;
      expect(filter.apply(places).map((p) => p.name), ['沒去過的']);
      filter.visit = VisitFilter.all;
      expect(filter.apply(places).length, 3);
    });

    test('清單篩選與分類一起生效', () {
      final filter = PlaceFilter()
        ..visit = VisitFilter.visited
        ..category = '咖啡';
      expect(filter.apply(places).map((p) => p.name), ['咖啡去過']);
    });

    test('收藏地圖篩選：範圍＋分類＋到訪一起生效', () {
      final result = filterCollectionMap(
        places,
        mode: CollectionMapScopeMode.county,
        county: '高雄市',
        visit: VisitFilter.unvisited,
      );
      expect(result.map((p) => p.name), ['沒去過的']);
    });
  });
}
