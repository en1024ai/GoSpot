import 'dart:math' as math;

/// 兩點直線距離（公尺）
double distanceMeters(
  double lat1,
  double lng1,
  double lat2,
  double lng2,
) {
  const earthRadius = 6371000.0;
  final dLat = _toRadians(lat2 - lat1);
  final dLng = _toRadians(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_toRadians(lat1)) *
          math.cos(_toRadians(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadius * c;
}

double _toRadians(double degrees) => degrees * math.pi / 180;

/// 距離顯示文字：950 公尺 / 1.2 公里
String formatDistance(double meters) {
  if (meters < 1000) return '${meters.round()} 公尺';
  final km = meters / 1000;
  return '${km.toStringAsFixed(km < 10 ? 1 : 0)} 公里';
}

/// 雷達範圍選項（公里）
const List<double> kRadarRadiusKm = [0.1, 0.5, 1, 3, 5, 10];

String radiusLabel(double km) {
  if (km < 1) return '${(km * 1000).round()} 公尺';
  return '${km.toStringAsFixed(0)} 公里';
}

/// 依雷達範圍建議的地圖縮放層級
double zoomForRadiusKm(double km) {
  if (km <= 0.1) return 17;
  if (km <= 0.5) return 15.5;
  if (km <= 1) return 14.5;
  if (km <= 3) return 13;
  if (km <= 5) return 12;
  return 11;
}
