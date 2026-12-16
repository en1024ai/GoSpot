/// 經緯度座標（緯度 latitude、經度 longitude）
class CoordinatePair {
  final double latitude;
  final double longitude;

  const CoordinatePair(this.latitude, this.longitude);

  bool get isValid => isValidLatitude(latitude) && isValidLongitude(longitude);

  String get label =>
      '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';

  @override
  bool operator ==(Object other) =>
      other is CoordinatePair &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);
}

bool isValidLatitude(double? value) =>
    value != null && value.isFinite && value >= -90 && value <= 90;

bool isValidLongitude(double? value) =>
    value != null && value.isFinite && value >= -180 && value <= 180;

bool hasValidCoordinates(double? latitude, double? longitude) =>
    isValidLatitude(latitude) && isValidLongitude(longitude);

/// 解析「22.62, 120.31」這類貼上格式（也接受空白、頓號、分號分隔）。
/// 格式不對或超出範圍回傳 null，不猜測。
CoordinatePair? parseCoordinatePair(String text) {
  final cleaned = text.trim();
  if (cleaned.isEmpty) return null;
  final parts = cleaned
      .split(RegExp(r'[,，、;；\s]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length != 2) return null;
  final latitude = double.tryParse(parts[0]);
  final longitude = double.tryParse(parts[1]);
  if (!hasValidCoordinates(latitude, longitude)) return null;
  return CoordinatePair(latitude!, longitude!);
}

String formatCoordinate(double value) {
  var text = value.toStringAsFixed(6);
  while (text.contains('.') && text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  return text;
}
