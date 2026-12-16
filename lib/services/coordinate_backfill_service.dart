import '../models/place.dart';
import 'geocoding_service.dart';

/// 批次補座標結果
class CoordinateBackfillResult {
  const CoordinateBackfillResult({
    required this.updatedPlaces,
    required this.attempted,
    required this.succeeded,
    required this.failedPlaces,
    required this.failedReasons,
    required this.skippedNoAddress,
    required this.skippedAlreadyTried,
    required this.remaining,
  });

  final List<Place> updatedPlaces;
  final int attempted;
  final int succeeded;
  final List<Place> failedPlaces;

  /// 定位不到的原因（key 為收藏 id）
  final Map<String, String> failedReasons;

  /// 無地址也無地區，無法自動補
  final int skippedNoAddress;
  final int skippedAlreadyTried;
  final int remaining;

  String get summary {
    final parts = <String>[];
    if (attempted == 0 && skippedNoAddress == 0) {
      return '收藏都已有座標，地圖可以全部標示。';
    }
    if (succeeded > 0) parts.add('已補上 $succeeded 間座標');
    if (failedPlaces.isNotEmpty) {
      final names = failedPlaces.take(3).map((p) => '「${p.name}」').join('、');
      final more =
          failedPlaces.length > 3 ? '等 ${failedPlaces.length} 間' : '';
      parts.add('$names$more 定位不到，可在無座標清單用店名定位或編輯手動填座標');
    }
    if (skippedNoAddress > 0) {
      parts.add('$skippedNoAddress 間沒有地址也沒有地區，請編輯補地址、地區或座標');
    }
    if (remaining > 0) parts.add('還有 $remaining 間下次再補');
    if (parts.isEmpty && skippedAlreadyTried > 0) {
      return '有 $skippedAlreadyTried 間之前定位不到，按「補齊座標」可重試，或編輯手動填座標。';
    }
    return parts.join('；');
  }
}

/// 既有收藏批次補座標：查詢階梯（完整地址 → 簡化地址 →
/// 店名＋地址 → 店名＋縣市地區），結果做合理性檢查，不亂標。
/// 舊版只查地址失敗者（版本 < 目前）會自動用新階梯再試一次。
class CoordinateBackfillService {
  CoordinateBackfillService(
    CoordinateGeocoder geocoder, {
    this.delayBetweenRequests = const Duration(milliseconds: 1100),
  }) : _placeGeocoder = PlaceGeocoder(
          geocoder,
          delayBetweenQueries: delayBetweenRequests,
        );

  final PlaceGeocoder _placeGeocoder;
  final Duration delayBetweenRequests;

  static const int defaultLimit = 20;
  static const int currentLookupVersion = 2;

  static bool needsAutoBackfill(Place place) =>
      !place.hasCoordinates &&
      (place.canGeocodeFromAddress || place.canGeocodeFromName) &&
      place.coordinateLookupVersion < currentLookupVersion;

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
      final canTry = place.canGeocodeFromAddress ||
          place.canGeocodeFromName ||
          (force && place.name.trim().isNotEmpty);
      if (!canTry) {
        skippedNoAddress++;
      } else if (!force &&
          place.coordinateLookupVersion >= currentLookupVersion) {
        skippedAlreadyTried++;
      } else {
        candidates.add(place);
      }
    }

    final batch = candidates.take(limit).toList();
    final updated = <Place>[];
    final failed = <Place>[];
    final failedReasons = <String, String>{};
    var succeeded = 0;
    final attemptedAt = now ?? DateTime.now();

    for (var i = 0; i < batch.length; i++) {
      final place = batch[i];
      onProgress?.call(i, batch.length);
      final outcome = await _placeGeocoder.geocodePlace(
        name: place.name,
        address: place.address,
        region: place.region,
        allowNameOnly: force,
      );
      if (outcome.succeeded) {
        succeeded++;
        updated.add(
          place.copyWith(
            latitude: outcome.result!.point.latitude,
            longitude: outcome.result!.point.longitude,
            coordinateLookupAt: attemptedAt,
            coordinateLookupVersion: currentLookupVersion,
            updatedAt: attemptedAt,
          ),
        );
      } else {
        final marked = place.copyWith(
          coordinateLookupAt: attemptedAt,
          coordinateLookupVersion: currentLookupVersion,
          updatedAt: attemptedAt,
        );
        updated.add(marked);
        failed.add(marked);
        failedReasons[place.id] = outcome.failureReason;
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
      failedReasons: failedReasons,
      skippedNoAddress: skippedNoAddress,
      skippedAlreadyTried: skippedAlreadyTried,
      remaining: candidates.length - batch.length,
    );
  }

  /// 單間用店名定位（無座標清單一鍵按鈕），結果仍須通過合理性檢查。
  Future<({Place place, String message})> locateOneByName(
    Place place, {
    DateTime? now,
  }) async {
    final attemptedAt = now ?? DateTime.now();
    final outcome = await _placeGeocoder.geocodePlace(
      name: place.name,
      address: place.address,
      region: place.region,
      allowNameOnly: true,
    );
    if (outcome.succeeded) {
      return (
        place: place.copyWith(
          latitude: outcome.result!.point.latitude,
          longitude: outcome.result!.point.longitude,
          coordinateLookupAt: attemptedAt,
          coordinateLookupVersion: currentLookupVersion,
          updatedAt: attemptedAt,
        ),
        message: '已定位「${place.name}」：${outcome.result!.displayName}',
      );
    }
    return (
      place: place.copyWith(
        coordinateLookupAt: attemptedAt,
        coordinateLookupVersion: currentLookupVersion,
        updatedAt: attemptedAt,
      ),
      message: '「${place.name}」${outcome.failureReason}',
    );
  }
}
