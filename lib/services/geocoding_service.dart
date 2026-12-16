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
      }
    } catch (_) {
      result = null;
    }
    _cache[text] = result;
    return result;
  }
}
