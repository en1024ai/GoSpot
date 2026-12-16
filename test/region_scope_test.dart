import 'package:flutter_test/flutter_test.dart';
import 'package:mei_shi_jing_dian_lei_da/models/place.dart';
import 'package:mei_shi_jing_dian_lei_da/utils/region_scope.dart';

Place place(String name, String region, [String category = '美食']) {
  final now = DateTime(2026, 12, 16);
  return Place(
    id: name,
    name: name,
    region: region,
    category: category,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('splitRegion 地區拆分', () {
    test('縣市＋區', () {
      final parts = splitRegion('高雄市楠梓區');
      expect(parts.county, '高雄市');
      expect(parts.district, '楠梓區');
    });

    test('台／臺視為同一縣市', () {
      expect(splitRegion('台北市大安區').county, '臺北市');
      expect(splitRegion('台北市大安區').district, '大安區');
      expect(splitRegion('台中市西屯區').county, '臺中市');
    });

    test('只有縣市', () {
      final parts = splitRegion('高雄市');
      expect(parts.county, '高雄市');
      expect(parts.district, '');
    });

    test('縣底下的鄉鎮市', () {
      expect(splitRegion('新竹縣竹北市').district, '竹北市');
      expect(splitRegion('屏東縣恆春鎮').district, '恆春鎮');
      expect(splitRegion('宜蘭縣礁溪鄉').district, '礁溪鄉');
    });

    test('郵遞區號前綴與空白', () {
      final parts = splitRegion('811 高雄市楠梓區');
      expect(parts.county, '高雄市');
      expect(parts.district, '楠梓區');
    });

    test('拆不出來歸其他，不亂猜', () {
      expect(splitRegion('').county, kOtherCounty);
      expect(splitRegion('楠梓區').county, kOtherCounty);
      expect(splitRegion('高雄').county, kOtherCounty);
      expect(splitRegion('隨便寫的').county, kOtherCounty);
    });

    test('不屬於該縣市的區不採信', () {
      // 大安區不在高雄市底下，地區留白但縣市保留。
      final parts = splitRegion('高雄市大安區');
      expect(parts.county, '高雄市');
      expect(parts.district, '');
    });
  });

  group('countiesOf / districtsOf 選項產生', () {
    final places = [
      place('A', '高雄市楠梓區'),
      place('B', '高雄市左營區'),
      place('C', '台北市大安區'),
      place('D', ''),
      place('E', '臺北市信義區'),
    ];

    test('縣市依慣用順序、其他最後，台臺合併', () {
      expect(countiesOf(places), ['臺北市', '高雄市', kOtherCounty]);
    });

    test('地區只列該縣市出現過的', () {
      expect(districtsOf(places, '高雄市'), ['楠梓區', '左營區']);
      expect(districtsOf(places, '臺北市'), ['大安區', '信義區']);
      expect(districtsOf(places, kOtherCounty), isEmpty);
    });
  });

  group('filterCollectionMap 範圍＋分類篩選', () {
    final places = [
      place('A', '高雄市楠梓區', '美食'),
      place('B', '高雄市左營區', '咖啡'),
      place('C', '台北市大安區', '美食'),
      place('D', '', '景點'),
    ];

    test('全國顯示全部', () {
      final result = filterCollectionMap(
        places,
        mode: CollectionMapScopeMode.nationwide,
      );
      expect(result.length, 4);
    });

    test('縣市範圍', () {
      final result = filterCollectionMap(
        places,
        mode: CollectionMapScopeMode.county,
        county: '高雄市',
      );
      expect(result.map((p) => p.name), ['A', 'B']);
    });

    test('地區範圍', () {
      final result = filterCollectionMap(
        places,
        mode: CollectionMapScopeMode.district,
        county: '高雄市',
        district: '楠梓區',
      );
      expect(result.map((p) => p.name), ['A']);
    });

    test('其他縣市桶收地區未填者', () {
      final result = filterCollectionMap(
        places,
        mode: CollectionMapScopeMode.county,
        county: kOtherCounty,
      );
      expect(result.map((p) => p.name), ['D']);
    });

    test('分類與範圍一起生效', () {
      final result = filterCollectionMap(
        places,
        mode: CollectionMapScopeMode.county,
        county: '高雄市',
        category: '咖啡',
      );
      expect(result.map((p) => p.name), ['B']);

      final nationwideFood = filterCollectionMap(
        places,
        mode: CollectionMapScopeMode.nationwide,
        category: '美食',
      );
      expect(nationwideFood.map((p) => p.name), ['A', 'C']);
    });
  });
}
