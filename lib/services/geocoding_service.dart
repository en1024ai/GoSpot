import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class GeocodeResult {
  final LatLng point;
  final String displayName;

  const GeocodeResult({required this.point, required this.displayName});
}

/// 地址／地名 → 座標（OpenStreetMap Nominatim，免 API key）
///
/// 注意 Nominatim 使用政策：請勿大量或高頻查詢，
/// User-Agent 需能識別 App。正式上架若用量大，
/// 建議改用自己的後端代理或其他地理編碼服務。
class GeocodingService {
  GeocodingService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<GeocodeResult?> geocode(String query) async {
    final text = query.trim();
    if (text.isEmpty) return null;
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': text,
      'format': 'jsonv2',
      'limit': '1',
      'countrycodes': 'tw',
      'accept-language': 'zh-TW',
    });
    try {
      final response = await _client.get(
        uri,
        headers: const {
          'User-Agent': 'MeiShiJingDianLeiDa/1.0 (personal food radar app)',
        },
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! List || decoded.isEmpty) return null;
      final first = decoded.first as Map<String, dynamic>;
      final lat = double.tryParse('${first['lat']}');
      final lng = double.tryParse('${first['lon']}');
      if (lat == null || lng == null) return null;
      return GeocodeResult(
        point: LatLng(lat, lng),
        displayName: first['display_name']?.toString() ?? text,
      );
    } catch (_) {
      return null;
    }
  }
}
