import '../data/taiwan_regions.dart';
import '../models/place.dart';

/// 收藏地圖的範圍模式：全國／縣市／地區（鄉鎮市區）
enum CollectionMapScopeMode { nationwide, county, district }

/// 「其他」縣市桶：地區欄位空白或拆不出縣市的收藏歸這裡，不亂猜。
const String kOtherCounty = '其他';

/// 地區欄位拆分結果，例如「高雄市楠梓區」→ county 高雄市、district 楠梓區。
class RegionParts {
  const RegionParts({required this.county, required this.district});

  /// 縣市（正規化為「臺」寫法）；拆不出來為 [kOtherCounty]。
  final String county;

  /// 鄉鎮市區；地區欄位只有縣市或拆不出來時為空字串。
  final String district;

  bool get isOther => county == kOtherCounty;
}

String _normalize(String text) => text.replaceAll('台', '臺');

final RegExp _postalPrefix = RegExp(r'^\d{3,6}\s*');
final RegExp _districtPattern = RegExp(r'^([\u4e00-\u9fff]{1,4}[區鄉鎮市])');

/// 拆分地區欄位。
///
/// - 「高雄市楠梓區」→ 高雄市／楠梓區
/// - 「台北市大安區」→ 臺北市／大安區（台／臺視為同一縣市）
/// - 「高雄市」→ 高雄市／（無地區）
/// - 「楠梓區」、空白、看不懂的文字 → 其他（不猜縣市）
RegionParts splitRegion(String region) {
  final text = _normalize(region.trim().replaceAll(' ', ''))
      .replaceFirst(_postalPrefix, '');
  if (text.isEmpty) {
    return const RegionParts(county: kOtherCounty, district: '');
  }
  for (final county in kTaiwanRegions.keys) {
    if (text.startsWith(county)) {
      final rest = text.substring(county.length);
      final match = _districtPattern.firstMatch(rest);
      // 地區必須是該縣市底下的鄉鎮市區才採信，避免把路名誤認成地區。
      final district = match?.group(1) ?? '';
      final validDistrict =
          kTaiwanRegions[county]!.contains(district) ? district : '';
      return RegionParts(county: county, district: validDistrict);
    }
  }
  return const RegionParts(county: kOtherCounty, district: '');
}

/// 收藏中出現過的縣市（依台灣縣市慣用順序，「其他」放最後）。
List<String> countiesOf(List<Place> places) {
  final present = <String>{
    for (final place in places) splitRegion(place.region).county,
  };
  return [
    for (final county in kTaiwanRegions.keys)
      if (present.contains(county)) county,
    if (present.contains(kOtherCounty)) kOtherCounty,
  ];
}

/// 指定縣市的收藏中出現過的地區（鄉鎮市區），依該縣市地區順序。
List<String> districtsOf(List<Place> places, String county) {
  final present = <String>{
    for (final place in places)
      if (splitRegion(place.region).county == county &&
          splitRegion(place.region).district.isNotEmpty)
        splitRegion(place.region).district,
  };
  final order = kTaiwanRegions[county] ?? const <String>[];
  return [
    for (final district in order)
      if (present.contains(district)) district,
    // 理論上不會有順序表外的地區，保險起見補在後面。
    for (final district in present)
      if (!order.contains(district)) district,
  ];
}

/// 收藏地圖篩選：範圍（全國／縣市／地區）＋分類（全部或單一分類）＋到訪狀態。
List<Place> filterCollectionMap(
  List<Place> places, {
  required CollectionMapScopeMode mode,
  String county = '',
  String district = '',
  String category = '全部',
  VisitFilter visit = VisitFilter.all,
}) {
  return places.where((place) {
    if (category != '全部' && place.category != category) return false;
    if (!visit.matches(place)) return false;
    if (mode == CollectionMapScopeMode.nationwide) return true;
    final parts = splitRegion(place.region);
    if (parts.county != county) return false;
    if (mode == CollectionMapScopeMode.district && parts.district != district) {
      return false;
    }
    return true;
  }).toList();
}
