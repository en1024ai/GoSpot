import 'package:flutter/material.dart';

import '../services/coordinate_backfill_service.dart';
import '../services/geocoding_service.dart';
import '../services/place_repository.dart';

/// 手動「補齊座標」按鈕：對有地址、無座標的收藏依地址定位並寫回。
/// 手動觸發會重試之前失敗的；無地址者提示編輯補地址或座標。
class CoordinateBackfillButton extends StatefulWidget {
  const CoordinateBackfillButton({
    super.key,
    required this.repository,
    this.compact = false,
  });

  final PlaceRepository repository;
  final bool compact;

  @override
  State<CoordinateBackfillButton> createState() =>
      _CoordinateBackfillButtonState();
}

class _CoordinateBackfillButtonState extends State<CoordinateBackfillButton> {
  bool _busy = false;
  String? _progress;

  int get _missingCount =>
      widget.repository.places.where((p) => !p.hasCoordinates).length;

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _progress = '補齊座標中…';
    });
    final service = CoordinateBackfillService(GeocodingService());
    final result = await service.backfill(
      widget.repository.places,
      force: true,
      onProgress: (done, total) {
        if (mounted && total > 0) {
          setState(() => _progress = '補齊座標中 $done/$total…');
        }
      },
    );
    await widget.repository.updateMany(result.updatedPlaces);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _progress = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.summary)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final missing = _missingCount;
    final label = _busy
        ? (_progress ?? '補齊座標中…')
        : (missing > 0 ? '補齊座標（$missing 間無座標）' : '補齊座標');
    final icon = _busy
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.pin_drop_outlined);
    if (widget.compact) {
      return ActionChip(
        avatar: icon,
        label: Text(label),
        visualDensity: VisualDensity.compact,
        onPressed: _busy ? null : _run,
      );
    }
    return FilledButton.tonalIcon(
      onPressed: _busy ? null : _run,
      icon: icon,
      label: Text(label),
    );
  }
}
