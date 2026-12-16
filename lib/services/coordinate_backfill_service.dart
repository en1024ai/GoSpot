import '../models/place.dart';
import 'geocoding_service.dart';

/// 批次補座標結果
class CoordinateBackfillResult {
  const CoordinateBackfillResult({
    required this.updatedPlaces,
    required this.attempted,
    required this.succeeded,
    required this.failedPlaces,
    required this.skippedNoAddress,
    required this.skippedAlreadyTried,
    required this.remaining,
  });

  /// 需要寫回本機的收藏（補到座標或記錄了查詢時間的失敗筆）
  final List<Place> updatedPlaces;
  final int attempted;
  final int succeeded;

  /// 這次嘗試但定位不到的收藏（可編輯手動填座標）
  final List<Place> failedPlaces;

  /// 無地址也無座標，無法自動補（需編輯補地址或座標）
  final int skippedNoAddress;

  /// 之前自動補過但失敗、這次不重查的筆數（手動補齊可重試）
  final int skippedAlreadyTried;

  /// 超過單次上限、還沒處理的筆數（下次開啟地圖或手動再補）
  final int remaining;

  String get summary {
    final parts = <String>[];
    if (attempted == 0 && skippedNoAddress == 0) {
      return '收藏都已有座標，地圖可以全部標示。';
    }
    if (succeeded > 0) parts.add('已補上 $succeeded 間座標');
    if (failedPlaces.isNotEmpty) {
      parts.add('${failedPlaces.length} 間定位不到（可編輯手動填座標）');
    }
    if (skippedNoAddress > 0) {
      parts.add('$skippedNoAddress 間沒有地址，請編輯補地址或座標');
    }
    if (remaining > 0) parts.add('還有 $remaining 間下次再補');
    if (parts.isEmpty && skippedAlreadyTried > 0) {
      return '有 $skippedAlreadyTried 間之前定位不到，按「補齊座標」可重試，或編輯手動填座標。';
    }
    return parts.join('；');
  }
}

/// 既有收藏批次補座標：有地址、無座標者依地址 geocode 寫回。
///
/// - 單次有上限，避免大量高頻查詢（Nominatim 使用政策）；
/// - 成功座標寫回收藏本機資料，之後直接標示；
/// - 失敗記錄查詢時間，自動模式不重查（force=true 手動補齊才重試）；
/// - 無地址者不猜座標，列入 skippedNoAddress 提示編輯補地址或座標。
class CoordinateBackfillService {
  CoordinateBackfillService(
    this._geocoder, {
    this.delayBetweenRequests = const Duration(milliseconds: 1100),
  });

  final CoordinateGeocoder _geocoder;
  final Duration delayBetweenRequests;

  static const int defaultLimit = 20;

  /// 是否需要自動補（有地址、無座標、且沒自動補過）
  static bool needsAutoBackfill(Place place) =>
      place.canGeocodeFromAddress && place.coordinateLookupAt == null;

  Future<CoordinateBackfillResult> backfill(
    List<Place> places, {
    int limit = defaultLimit,
    bool force = false,
    void Function(int done, int total)? onProgress,
    DateTime? now,
  }) async {
    final candidates = <Place>[];
    var skippedNoAddress = 0;
    var skippedAlreadyTried = 0;
    for (final place in places) {
      if (place.hasCoordinates) continue;
      if (place.address.trim().isEmpty) {
        skippedNoAddress++;
      } else if (!force && place.coordinateLookupAt != null) {
        skippedAlreadyTried++;
      } else {
        candidates.add(place);
      }
    }

    final batch = candidates.take(limit).toList();
    final updated = <Place>[];
    final failed = <Place>[];
    var succeeded = 0;
    final attemptedAt = now ?? DateTime.now();

    for (var i = 0; i < batch.length; i++) {
      final place = batch[i];
      onProgress?.call(i, batch.length);
      final result = await _geocoder.geocode(place.address.trim());
      if (result != null) {
        succeeded++;
        updated.add(
          place.copyWith(
            latitude: result.point.latitude,
            longitude: result.point.longitude,
            coordinateLookupAt: attemptedAt,
            updatedAt: attemptedAt,
          ),
        );
      } else {
        final marked = place.copyWith(
          coordinateLookupAt: attemptedAt,
          updatedAt: attemptedAt,
        );
        updated.add(marked);
        failed.add(marked);
      }
      if (i < batch.length - 1 && delayBetweenRequests > Duration.zero) {
        await Future<void>.delayed(delayBetweenRequests);
      }
    }
    onProgress?.call(batch.length, batch.length);

    return CoordinateBackfillResult(
      updatedPlaces: updated,
      attempted: batch.length,
      succeeded: succeeded,
      failedPlaces: failed,
      skippedNoAddress: skippedNoAddress,
      skippedAlreadyTried: skippedAlreadyTried,
      remaining: candidates.length - batch.length,
    );
  }
}
