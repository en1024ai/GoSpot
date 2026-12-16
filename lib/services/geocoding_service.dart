import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../utils/coordinates.dart';

class GeocodeResult {
  final LatLng point;
  final String displayName;

  const GeocodeResult({required this.point, required this.displayName});
}

/// 地址／地名 → 座標。抽成介面方便測試用假 geocode。
abstract interface class CoordinateGeocoder {
  Future<GeocodeResult?> geocode(String query);
}

/// 地址／地名 → 座標（OpenStreetMap Nominatim，免 API key）
///
/// 注意 Nominatim 使用政策：請勿大量或高頻查詢，
/// User-Agent 需能識別 App。正式上架若用量大，
/// 建議改用自己的後端代理或其他地理編碼服務。
/// 同一 App 執行期間相同查詢會用快取，不重複打 API；
/// 補齊成功的座標會寫回收藏本機資料，失敗也會記錄查詢時間。
class GeocodingService implements CoordinateGeocoder {
  GeocodingService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final Map<String, GeocodeResult?> _cache = {};

  @override
  Future<GeocodeResult?> geocode(String query) async {
    final text = query.trim();
    if (text.isEmpty) return null;
    if (_cache.containsKey(text)) return _cache[text];
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': text,
      'format': 'jsonv2',
      'limit': '1',
      'countrycodes': 'tw',
      'accept-language': 'zh-TW',
    });
    GeocodeResult? result;
    try {
      final response = await _client.get(
        uri,
        headers: const {
          'User-Agent': 'CaiDianQu/1.2 (personal food radar app)',
        },
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is List && decoded.isNotEmpty) {
          final first = decoded.first as Map<String, dynamic>;
          final lat = double.tryParse('${first['lat']}');
          final lng = double.tryParse('${first['lon']}');
          if (hasValidCoordinates(lat, lng)) {
            result = GeocodeResult(
              point: LatLng(lat!, lng!),
              displayName: first['display_name']?.toString() ?? text,
            );
          }
        }
        // 僅在伺服器正常回應 (HTTP 200) 時快取結果，避免網路逾時被永久快取為 null
        _cache[text] = result;
      }
    } catch (_) {
      result = null;
    }
    return result;
  }
}

/// 一次地點定位查詢（查詢文字＋種類，種類決定合理性檢查方式）
enum GeocodeQueryKind { address, simplifiedAddress, nameAddress, nameRegion }

class GeocodeQuery {
  final String text;
  final GeocodeQueryKind kind;
  const GeocodeQuery(this.text, this.kind);
}

/// 簡化台灣地址：拿掉郵遞區號、樓層、之號、括號補充與里名，
/// Nominatim 對太完整的門牌地址常查不到，簡化版反而查得到路口/路段。
String simplifyTaiwanAddress(String address) {
  var text = address.trim();
  text = text.replaceAll(RegExp(r'^\d{3,6}\s*'), '');
  text = text.replaceAll(RegExp(r'[（(][^）)]*[）)]'), '');
  text = text.replaceAll(RegExp(r'(地下)?[0-9]+樓.*$'), '');
  text = text.replaceAll(RegExp(r'號之[0-9]+'), '號');
  text = text.replaceAll(RegExp(r'之[0-9]+號'), '號');
  text = text.replaceAllMapped(
    RegExp(r'([縣市][\u4e00-\u9fff]{1,4}[區鄉鎮市])[\u4e00-\u9fff]{1,4}里'),
    (m) => m.group(1)!,
  );
  return text.replaceAll(RegExp(r'\s+'), '').trim();
}

/// 依收藏資料組定位查詢階梯（純函式，方便測試）
///
/// 順序：完整地址 → 簡化地址 → 店名＋地址 → 店名＋縣市地區。
/// 只有店名、沒有地址也沒有地區時不自動查（同名店太多會標錯），
/// 手動「用店名定位」才查店名本身，且結果須含店名才採信。
List<GeocodeQuery> buildGeocodeQueries({
  required String name,
  required String address,
  required String region,
  bool allowNameOnly = false,
}) {
  final queries = <GeocodeQuery>[];
  final seen = <String>{};
  void add(String text, GeocodeQueryKind kind) {
    final t = text.trim();
    if (t.isEmpty || !seen.add(t)) return;
    queries.add(GeocodeQuery(t, kind));
  }

  final addr = address.trim();
  final storeName = name.trim();
  final area = region.trim();
  if (addr.isNotEmpty) {
    add(addr, GeocodeQueryKind.address);
    add(simplifyTaiwanAddress(addr), GeocodeQueryKind.simplifiedAddress);
  }
  if (storeName.isNotEmpty && addr.isNotEmpty) {
    add('$storeName $addr', GeocodeQueryKind.nameAddress);
  }
  if (storeName.isNotEmpty && area.isNotEmpty) {
    add('$storeName $area', GeocodeQueryKind.nameRegion);
  }
  if (allowNameOnly && storeName.isNotEmpty) {
    add(storeName, GeocodeQueryKind.nameRegion);
  }
  return queries;
}

/// 座標是否落在台灣（含離島）合理範圍，避免標到國外同名地點。
bool isInTaiwanBounds(double latitude, double longitude) =>
    latitude >= 21.0 &&
    latitude <= 26.6 &&
    longitude >= 117.5 &&
    longitude <= 122.6;

String _normalizeTai(String text) => text.replaceAll('臺', '台');

String _countyOf(String text) =>
    RegExp(r'([\u4e00-\u9fff]{2,3}[縣市])')
        .firstMatch(_normalizeTai(text))
        ?.group(1) ??
    '';

String _roadOf(String address) =>
    RegExp(r'([\u4e00-\u9fffA-Za-z0-9]{1,12}?(?:路|街|大道))')
        .firstMatch(_normalizeTai(address))
        ?.group(1) ??
    '';

String _districtOf(String text) =>
    RegExp(r'[縣市]([\u4e00-\u9fff]{1,4}[區鄉鎮市])')
        .firstMatch(_normalizeTai(text))
        ?.group(1) ??
    '';

/// 定位結果合理性檢查：不採信明顯標錯的座標（寧可留白也不亂標）。
///
/// - 必須在台灣範圍；
/// - 已知縣市時，結果縣市不同就拒絕（臺／台視為相同）；
/// - 用店名查的結果，顯示名稱須含店名核心字（避免查到地區中心點）；
/// - 用地址查的結果：若地址含路／街／大道，結果必須吻合路名，絕不採信僅為縣市或行政區中心點的座標。
bool isPlausibleGeocodeResult(
  GeocodeResult result, {
  required String name,
  required String address,
  required String region,
  required GeocodeQueryKind kind,
}) {
  final point = result.point;
  if (!isInTaiwanBounds(point.latitude, point.longitude)) return false;

  final display = _normalizeTai(result.displayName);
  final expectedCounty = _countyOf(region.isNotEmpty ? region : address);
  final resultCounty = _countyOf(display);
  if (expectedCounty.isNotEmpty &&
      resultCounty.isNotEmpty &&
      expectedCounty != resultCounty) {
    return false;
  }

  final road = _roadOf(address);
  if (kind == GeocodeQueryKind.nameRegion ||
      kind == GeocodeQueryKind.nameAddress) {
    final storeName = _normalizeTai(name.trim());
    if (storeName.isEmpty) return false;
    if (display.contains(storeName)) return true;
    // 店名核心：取前段文字（去掉分店/括號尾綴），至少 2 字須出現在結果中
    final core = storeName.split(RegExp(r'[（(【\s・\-—]')).first.trim();
    if (core.length >= 2 && display.contains(core)) return true;
    // 店名查不到但地址路名吻合，也可採信（nameAddress 查詢）
    return kind == GeocodeQueryKind.nameAddress &&
        road.isNotEmpty &&
        display.contains(road);
  }

  // 地址查詢：如果地址明確有路/街/大道，結果必須包含路名，避免採信區公所/行政區中心點
  if (road.isNotEmpty) {
    return display.contains(road);
  }

  // 沒有路名（例如鄉村地名/村里門牌），比對村里或行政區（但不採信只有縣市名的縣市中心點）
  final village = RegExp(r'([\u4e00-\u9fff]{1,4}[村里])')
          .firstMatch(_normalizeTai(address))
          ?.group(1) ??
      '';
  if (village.isNotEmpty) {
    return display.contains(village);
  }

  final district = _districtOf(address);
  if (district.isNotEmpty) {
    // 若結果只是「區, 縣市, 台灣」的純行政區中心點，且地址還包含其他門牌或地標字樣，不採信
    final displayParts = display
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final isPureAdminCentroid =
        displayParts.length <= 3 && displayParts.first == district;
    final strippedAddress = _normalizeTai(address)
        .replaceAll(RegExp(r'^\d{3,6}\s*'), '')
        .replaceAll(expectedCounty, '')
        .replaceAll(district, '')
        .trim();
    if (isPureAdminCentroid && strippedAddress.isNotEmpty) {
      return false;
    }
    return display.contains(district);
  }

  // 地址本身沒有可比對的縣市/地區/路名時，只能確認在台灣範圍內
  return expectedCounty.isEmpty;
}

/// 一間收藏的定位結果（成功座標或失敗原因）
class PlaceGeocodeOutcome {
  final GeocodeResult? result;
  final String failureReason;
  final int attemptedQueries;
  const PlaceGeocodeOutcome({
    this.result,
    this.failureReason = '',
    this.attemptedQueries = 0,
  });
  bool get succeeded => result != null;
}

/// 用查詢階梯幫一間收藏定位：逐一嘗試、逐一做合理性檢查。
class PlaceGeocoder {
  PlaceGeocoder(
    this._geocoder, {
    this.delayBetweenQueries = const Duration(milliseconds: 1100),
  });

  final CoordinateGeocoder _geocoder;
  final Duration delayBetweenQueries;

  Future<PlaceGeocodeOutcome> geocodePlace({
    required String name,
    required String address,
    required String region,
    bool allowNameOnly = false,
  }) async {
    final queries = buildGeocodeQueries(
      name: name,
      address: address,
      region: region,
      allowNameOnly: allowNameOnly,
    );
    if (queries.isEmpty) {
      return const PlaceGeocodeOutcome(
        failureReason: '沒有地址也沒有地區，無法自動定位，請編輯補地址、地區或手動填座標',
      );
    }
    var sawImplausible = false;
    for (var i = 0; i < queries.length; i++) {
      final query = queries[i];
      final result = await _geocoder.geocode(query.text);
      if (result != null) {
        if (isPlausibleGeocodeResult(
          result,
          name: name,
          address: address,
          region: region,
          kind: query.kind,
        )) {
          return PlaceGeocodeOutcome(
            result: result,
            attemptedQueries: i + 1,
          );
        }
        sawImplausible = true;
      }
      if (i < queries.length - 1 && delayBetweenQueries > Duration.zero) {
        await Future<void>.delayed(delayBetweenQueries);
      }
    }
    return PlaceGeocodeOutcome(
      attemptedQueries: queries.length,
      failureReason: sawImplausible
          ? '查到的位置與地址/地區對不上，為避免標錯先留白，請編輯確認地址或手動填座標'
          : '地址與店名都查不到座標（小店/新店常不在地圖資料裡），請編輯手動填座標',
    );
  }
}
