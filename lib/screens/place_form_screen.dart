import 'package:flutter/material.dart';

import '../models/place.dart';
import '../services/geocoding_service.dart';
import '../services/maps_import_service.dart';
import '../services/place_repository.dart';
import '../services/share_service.dart';
import '../utils/coordinates.dart';
import '../utils/taiwan_address.dart';
import '../widgets/address_actions.dart';
import '../widgets/bottom_safe.dart';
import '../widgets/maps_webview_importer.dart';
import '../widgets/source_url_actions.dart';

/// 新增／編輯收藏（整頁表單，上方取消／儲存）
class PlaceFormScreen extends StatefulWidget {
  const PlaceFormScreen({
    super.key,
    required this.repository,
    this.existing,
  });

  final PlaceRepository repository;

  /// null 代表新增
  final Place? existing;

  @override
  State<PlaceFormScreen> createState() => _PlaceFormScreenState();
}

class _PlaceFormScreenState extends State<PlaceFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _importController = TextEditingController();
  final _nameController = TextEditingController();
  final _regionController = TextEditingController();
  final _addressController = TextEditingController();
  final _phoneController = TextEditingController();
  final _hoursController = TextEditingController();
  final _notesController = TextEditingController();
  final _sourceUrlController = TextEditingController();
  final _sourceNameController = TextEditingController();
  final _latitudeController = TextEditingController();
  final _longitudeController = TextEditingController();
  final _coordinatePairController = TextEditingController();

  String _category = '美食';
  String _sourceType = '';
  int _visitCount = 0;
  DateTime? _lastVisitedAt;

  /// 進入表單時的座標，用來判斷使用者是否手動改過座標
  double? _initialLatitude;
  double? _initialLongitude;
  bool _importing = false;
  bool _fixingByAddress = false;
  bool _saving = false;
  String? _importMessage;

  final _mapsImport = MapsImportService();
  final _geocoding = GeocodingService();

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _sourceUrlController.addListener(_onTextFieldChanged);
    _addressController.addListener(_onTextFieldChanged);
    final place = widget.existing;
    if (place != null) {
      _nameController.text = place.name;
      _category = kCategories.contains(place.category) ? place.category : '其他';
      _regionController.text = place.region;
      _addressController.text = place.address;
      _phoneController.text = place.phone;
      _hoursController.text = place.hours;
      _notesController.text = place.notes;
      _sourceUrlController.text = place.sourceUrl;
      _sourceNameController.text = place.sourceName;
      _sourceType =
          kSourceTypes.contains(place.sourceType) ? place.sourceType : '';
      _initialLatitude = place.hasCoordinates ? place.latitude : null;
      _initialLongitude = place.hasCoordinates ? place.longitude : null;
      if (place.hasCoordinates) {
        _latitudeController.text = formatCoordinate(place.latitude!);
        _longitudeController.text = formatCoordinate(place.longitude!);
      }
      _visitCount = place.visitCount;
      _lastVisitedAt = place.lastVisitedAt;
    }
  }

  void _onTextFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _sourceUrlController.removeListener(_onTextFieldChanged);
    _addressController.removeListener(_onTextFieldChanged);
    _importController.dispose();
    _nameController.dispose();
    _regionController.dispose();
    _addressController.dispose();
    _phoneController.dispose();
    _hoursController.dispose();
    _notesController.dispose();
    _sourceUrlController.dispose();
    _sourceNameController.dispose();
    _latitudeController.dispose();
    _longitudeController.dispose();
    _coordinatePairController.dispose();
    super.dispose();
  }

  void _applyImportResult(
    MapsImportResult result, {
    bool overwriteSourceUrl = true,
  }) {
    setState(() {
      if (result.name.isNotEmpty) _nameController.text = result.name;
      if (result.address.isNotEmpty) {
        _addressController.text = result.address;
      }
      if (result.region.isNotEmpty) _regionController.text = result.region;
      if (result.phone.isNotEmpty) _phoneController.text = result.phone;
      if (result.hours.isNotEmpty) _hoursController.text = result.hours;
      if (overwriteSourceUrl || _sourceUrlController.text.trim().isEmpty) {
        _sourceUrlController.text = result.sourceUrl;
      }
      if (_sourceType.isEmpty) _sourceType = 'Google 地圖';
      if (hasValidCoordinates(result.latitude, result.longitude)) {
        _latitudeController.text = formatCoordinate(result.latitude!);
        _longitudeController.text = formatCoordinate(result.longitude!);
      }
      _importMessage = [
        '已自動填入，請確認各欄位後再儲存。',
        ...result.warnings,
      ].join('\n');
    });
  }

  Future<void> _runImport({bool quickHttpOnly = false}) async {
    final text = _importController.text.trim();
    if (text.isEmpty) {
      setState(() => _importMessage = '請先貼上 Google 地圖分享連結。');
      return;
    }
    setState(() {
      _importing = true;
      _importMessage = null;
    });
    try {
      // 若貼上的是朋友傳來的「踩點趣分享碼」，直接解開第一間帶入表單
      if (ShareService.containsSharePayload(text)) {
        final shared = ShareService.decodeShareText(text);
        final first = shared.places.first;
        if (!mounted) return;
        setState(() {
          if (first.name.isNotEmpty) _nameController.text = first.name;
          if (kCategories.contains(first.category)) _category = first.category;
          if (first.region.isNotEmpty) _regionController.text = first.region;
          if (first.address.isNotEmpty) _addressController.text = first.address;
          if (first.phone.isNotEmpty) _phoneController.text = first.phone;
          if (first.hours.isNotEmpty) _hoursController.text = first.hours;
          if (first.notes.isNotEmpty) _notesController.text = first.notes;
          if (first.sourceUrl.isNotEmpty) {
            _sourceUrlController.text = first.sourceUrl;
          }
          if (first.sourceName.isNotEmpty) {
            _sourceNameController.text = first.sourceName;
          }
          if (kSourceTypes.contains(first.sourceType)) {
            _sourceType = first.sourceType;
          }
          if (first.hasCoordinates) {
            _latitudeController.text = formatCoordinate(first.latitude!);
            _longitudeController.text = formatCoordinate(first.longitude!);
          }
          _importMessage = shared.places.length > 1
              ? '已帶入第 1 間「${first.name}」。這段分享共有 ${shared.places.length} 間，建議回清單按「匯入朋友分享」一次匯入全部。'
              : '已帶入朋友分享的「${first.name}」，確認後按右上角儲存即可。';
        });
        return;
      }

      final extracted = MapsImportService.extractUrlAndShareText(text);
      MapsImportResult? result;

      // 行動裝置預設使用 WebView 完整解析（可取得真實店名、地址、精準座標、電話、營業時間）
      if (!quickHttpOnly && MapsWebViewImporter.isSupported) {
        final outcome = await MapsWebViewImporter.import(
          context,
          url: extracted.url,
          shareText: extracted.shareText,
        );
        if (!mounted) return;
        if (outcome.cancelled) {
          setState(() => _importMessage = '已取消匯入。');
          return;
        }
        if (outcome.result != null && outcome.result!.hasAnyInfo) {
          result = outcome.result;
        }
      }

      // 若為桌面平台、使用者點選快速解析，或 WebView 未抓到資料，自動改用 HTTP 解析備援
      result ??= await _mapsImport.importFromText(text);
      if (!mounted) return;
      _applyImportResult(result, overwriteSourceUrl: true);
    } on MapsImportException catch (e) {
      if (mounted) setState(() => _importMessage = e.message);
    } catch (e) {
      if (mounted) setState(() => _importMessage = '匯入失敗：$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  /// 依表單內的地址開啟 Google 地圖，修正錯誤的網頁抬頭店名、座標、電話與營業時間。
  Future<void> _fixFromGoogleMapsByAddress() async {
    final address = _addressController.text.trim();
    if (address.isEmpty) {
      _showMessage('請先填寫地址，才能依地址從 Google 地圖修正資料。');
      return;
    }
    setState(() => _fixingByAddress = true);
    try {
      final outcome = await MapsWebViewImporter.lookupByAddress(
        context,
        address: address,
      );
      if (!mounted) return;
      if (outcome.cancelled) return;

      final result = outcome.result;
      if (result != null && result.hasAnyInfo) {
        // 保留原本的部落格/社群來源連結，只修正店家資料本身
        _applyImportResult(result, overwriteSourceUrl: false);
        final updatedFields = <String>[
          if (result.name.isNotEmpty) '店名',
          if (result.address.isNotEmpty) '地址',
          if (hasValidCoordinates(result.latitude, result.longitude)) '座標',
          if (result.phone.isNotEmpty) '電話',
          if (result.hours.isNotEmpty) '營業時間',
        ];
        _showMessage(
          updatedFields.isEmpty
              ? '未從 Google 地圖取得可更新的欄位。'
              : '已從 Google 地圖修正：${updatedFields.join('、')}',
        );
      } else {
        _showMessage('Google 地圖沒有回傳可修正的店家資料，可改點「開啟 Google Maps 找位置」確認。');
      }
    } catch (e) {
      if (mounted) _showMessage('修正失敗：$e');
    } finally {
      if (mounted) setState(() => _fixingByAddress = false);
    }
  }

  Future<void> _relocate() async {
    final query = _addressController.text.trim().isNotEmpty
        ? _addressController.text.trim()
        : _nameController.text.trim();
    if (query.isEmpty) {
      _showMessage('請先填地址或店名，再重新定位。');
      return;
    }
    setState(() => _saving = true);
    final outcome = await PlaceGeocoder(_geocoding).geocodePlace(
      name: _nameController.text.trim(),
      address: _addressController.text.trim(),
      region: _regionController.text.trim(),
      allowNameOnly: true,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    final result = outcome.result;
    if (result == null) {
      _showMessage('定位不到「$query」：${outcome.failureReason}');
      return;
    }
    setState(() {
      _latitudeController.text = formatCoordinate(result.point.latitude);
      _longitudeController.text = formatCoordinate(result.point.longitude);
    });
    _showMessage('已定位：${result.displayName}');
  }

  /// 把貼上的「22.62, 120.31」拆進緯度／經度欄位
  void _applyCoordinatePair() {
    final pair = parseCoordinatePair(_coordinatePairController.text);
    if (pair == null) {
      _showMessage('座標格式看不懂，請貼像「22.62, 120.31」這樣的緯度, 經度。');
      return;
    }
    setState(() {
      _latitudeController.text = formatCoordinate(pair.latitude);
      _longitudeController.text = formatCoordinate(pair.longitude);
    });
    _showMessage('已拆入緯度／經度欄位：${pair.label}');
  }

  String? _validateLatitude(String? value) {
    final text = value?.trim() ?? '';
    final lngText = _longitudeController.text.trim();
    if (text.isEmpty && lngText.isEmpty) return null; // 留白＝未定位，儲存時依地址補
    if (text.isEmpty) return '請填緯度，或緯度經度都留白';
    final parsed = double.tryParse(text);
    if (!isValidLatitude(parsed)) return '緯度需在 -90 到 90 之間';
    return null;
  }

  String? _validateLongitude(String? value) {
    final text = value?.trim() ?? '';
    final latText = _latitudeController.text.trim();
    if (text.isEmpty && latText.isEmpty) return null;
    if (text.isEmpty) return '請填經度，或緯度經度都留白';
    final parsed = double.tryParse(text);
    if (!isValidLongitude(parsed)) return '經度需在 -180 到 180 之間';
    return null;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final address = _addressController.text.trim();
    final addressChanged = _isEdit && widget.existing!.address != address;
    var latitude = double.tryParse(_latitudeController.text.trim());
    var longitude = double.tryParse(_longitudeController.text.trim());
    if (!hasValidCoordinates(latitude, longitude)) {
      latitude = null;
      longitude = null;
    }
    final manuallyEdited =
        latitude != _initialLatitude || longitude != _initialLongitude;
    DateTime? coordinateLookupAt = widget.existing?.coordinateLookupAt;
    if (addressChanged && !manuallyEdited) {
      latitude = null;
      longitude = null;
      coordinateLookupAt = null;
    }
    if (latitude == null &&
        (address.isNotEmpty || _regionController.text.trim().isNotEmpty)) {
      final outcome = await PlaceGeocoder(_geocoding).geocodePlace(
        name: _nameController.text.trim(),
        address: address,
        region: _regionController.text.trim(),
      );
      final result = outcome.result;
      coordinateLookupAt = DateTime.now();
      if (result != null) {
        latitude = result.point.latitude;
        longitude = result.point.longitude;
      } else {
        if (!mounted) return;
        setState(() => _saving = false);
        final saveAnyway = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('依地址定位不到座標'),
            content: const Text(
              '座標會先留白，地圖上暫時無法標示這間。'
              '你可以回去按「依地址從 Google 地圖修正」或手動填緯度／經度，'
              '也可以先儲存，之後在地圖按「補齊座標」或點地圖標記。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('回去填座標'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('先儲存'),
              ),
            ],
          ),
        );
        if (saveAnyway != true) return;
        setState(() => _saving = true);
      }
    }

    var region = _regionController.text.trim();
    if (region.isEmpty && address.isNotEmpty) {
      region = deriveRegion(address);
    }

    final now = DateTime.now();
    final lastVisitedAt = _visitCount == 0 ? null : (_lastVisitedAt ?? now);
    final place = Place(
      id: widget.existing?.id ?? widget.repository.newId(),
      name: _nameController.text.trim(),
      category: _category,
      region: region,
      address: address,
      phone: _phoneController.text.trim(),
      hours: _hoursController.text.trim(),
      notes: _notesController.text.trim(),
      sourceUrl: _sourceUrlController.text.trim(),
      sourceName: _sourceNameController.text.trim(),
      sourceType: _sourceType,
      latitude: latitude,
      longitude: longitude,
      coordinateLookupAt: coordinateLookupAt,
      coordinateLookupVersion: coordinateLookupAt == null ? 0 : 2,
      visitCount: _visitCount,
      lastVisitedAt: lastVisitedAt,
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
    );

    if (_isEdit) {
      await widget.repository.update(place);
    } else {
      await widget.repository.add(place);
    }
    if (mounted) Navigator.of(context).pop(place);
  }

  Future<void> _delete() async {
    final place = widget.existing;
    if (place == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('刪除收藏'),
        content: Text('確定要刪除「${place.name}」嗎？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.repository.delete(place.id);
    if (mounted) Navigator.of(context).pop();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final addressText = _addressController.text.trim();
    final sourceUrl = _sourceUrlController.text.trim();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        leading: TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        leadingWidth: 72,
        title: Text(_isEdit ? '編輯收藏' : '新增收藏'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('儲存'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: scrollBottomPadding(context, base: 32),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '用 Google 地圖網址匯入',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '透過內建瀏覽器完整讀取真實店名、地址、精準座標、電話與營業時間。',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _importController,
                      decoration: const InputDecoration(
                        hintText: '貼上 Google 地圖分享連結（連店名文字一起貼也可以）',
                      ),
                      minLines: 1,
                      maxLines: 3,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _importing ? null : () => _runImport(),
                          icon: _importing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.auto_fix_high_outlined),
                          label: Text(_importing ? '匯入中…' : '自動填入'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _importing
                              ? null
                              : () => _runImport(quickHttpOnly: true),
                          icon: const Icon(Icons.bolt_outlined),
                          label: const Text('快速解析'),
                        ),
                      ],
                    ),
                    if (_importMessage != null) ...[
                      const SizedBox(height: 12),
                      Text(_importMessage!),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: '店名（必填）'),
              validator: (value) =>
                  (value == null || value.trim().isEmpty) ? '請填店名' : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _category,
              decoration: const InputDecoration(labelText: '分類'),
              items: [
                for (final c in kCategories)
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (value) => setState(() => _category = value ?? '美食'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _regionController,
              decoration: const InputDecoration(
                labelText: '地區',
                hintText: '例如：高雄市楠梓區（留白會依地址自動推導）',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _addressController,
              decoration: InputDecoration(
                labelText: '地址',
                suffixIcon: addressText.isEmpty
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.copy_outlined),
                            tooltip: '一點複製地址',
                            onPressed: () =>
                                copyAddressToClipboard(context, addressText),
                          ),
                          IconButton(
                            icon: const Icon(Icons.map_outlined),
                            tooltip: '在 Google Maps 找這個地址',
                            onPressed: () =>
                                openAddressInGoogleMaps(context, addressText),
                          ),
                        ],
                      ),
              ),
            ),
            if (addressText.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _fixingByAddress || _saving
                        ? null
                        : _fixFromGoogleMapsByAddress,
                    icon: _fixingByAddress
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.manage_search_outlined, size: 18),
                    label: Text(
                      _fixingByAddress ? '查詢修正中…' : '依地址從 Google 地圖修正',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        copyAddressToClipboard(context, addressText),
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    label: const Text('複製地址'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        openAddressInGoogleMaps(context, addressText),
                    icon: const Icon(Icons.map_outlined, size: 18),
                    label: const Text('開啟 Google Maps'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '座標（地圖標示用）',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '留白表示未定位：有地址時儲存會自動補座標，'
                      '定位不到可按上方「依地址從 Google 地圖修正」或手動填。',
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _latitudeController,
                            decoration: const InputDecoration(
                              labelText: '緯度',
                              hintText: '例如 22.62',
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                              signed: true,
                            ),
                            validator: _validateLatitude,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _longitudeController,
                            decoration: const InputDecoration(
                              labelText: '經度',
                              hintText: '例如 120.31',
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                              signed: true,
                            ),
                            validator: _validateLongitude,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _coordinatePairController,
                            decoration: const InputDecoration(
                              labelText: '貼上座標',
                              hintText: '例如 22.62, 120.31',
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                              signed: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _saving ? null : _applyCoordinatePair,
                          child: const Text('拆入欄位'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: _saving ? null : _relocate,
                          icon: const Icon(Icons.my_location_outlined),
                          label: const Text('依地址重新定位'),
                        ),
                        TextButton.icon(
                          onPressed: _saving
                              ? null
                              : () => setState(() {
                                    _latitudeController.clear();
                                    _longitudeController.clear();
                                    _coordinatePairController.clear();
                                  }),
                          icon: const Icon(Icons.location_off_outlined),
                          label: const Text('清除座標'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _phoneController,
              decoration: const InputDecoration(labelText: '電話'),
              keyboardType: TextInputType.phone,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _hoursController,
              decoration: const InputDecoration(
                labelText: '營業時間',
                hintText: '例如：11:00–21:00',
              ),
              minLines: 1,
              maxLines: 4,
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '到訪次數',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _visitCount == 0
                          ? '未到訪。去過之後可在清單按「到訪打卡」，或在這裡調整。'
                          : '已到訪 $_visitCount 次'
                              '${_lastVisitedAt == null ? '' : '，最近 ${_lastVisitedAt!.year}/${_lastVisitedAt!.month.toString().padLeft(2, '0')}/${_lastVisitedAt!.day.toString().padLeft(2, '0')}'}',
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        IconButton.filledTonal(
                          tooltip: '減少一次',
                          onPressed: _visitCount == 0
                              ? null
                              : () => setState(() {
                                    _visitCount--;
                                    if (_visitCount == 0) {
                                      _lastVisitedAt = null;
                                    }
                                  }),
                          icon: const Icon(Icons.remove),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            '$_visitCount 次',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                        IconButton.filledTonal(
                          tooltip: '增加一次',
                          onPressed: () => setState(() {
                            _visitCount++;
                            _lastVisitedAt ??= DateTime.now();
                          }),
                          icon: const Icon(Icons.add),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: _visitCount == 0
                              ? null
                              : () => setState(() {
                                    _visitCount = 0;
                                    _lastVisitedAt = null;
                                  }),
                          child: const Text('歸零'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _notesController,
              decoration: const InputDecoration(labelText: '備註'),
              minLines: 2,
              maxLines: 5,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _sourceUrlController,
              decoration: InputDecoration(
                labelText: '來源連結',
                hintText: '貼上 Google 地圖、部落格、IG、FB 或 YouTube 連結',
                suffixIcon: sourceUrl.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.open_in_new_outlined),
                        tooltip: '複製網址或直接開啟連結',
                        onPressed: () =>
                            showSourceUrlActions(context, sourceUrl),
                      ),
              ),
              keyboardType: TextInputType.url,
            ),
            if (sourceUrl.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => showSourceUrlActions(context, sourceUrl),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.link,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              sourceUrl,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.colorScheme.primary,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '（點選複製／開啟）',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _sourceNameController,
              decoration: const InputDecoration(
                labelText: '來源名稱',
                hintText: '部落格／粉專／帳號／頻道名稱',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _sourceType,
              decoration: const InputDecoration(labelText: '來源類型'),
              items: const [
                DropdownMenuItem(value: '', child: Text('未註明')),
                DropdownMenuItem(value: '網頁/部落格', child: Text('網頁/部落格')),
                DropdownMenuItem(value: 'Facebook', child: Text('Facebook')),
                DropdownMenuItem(value: 'Instagram', child: Text('Instagram')),
                DropdownMenuItem(value: 'YouTube', child: Text('YouTube')),
                DropdownMenuItem(value: 'Google 地圖', child: Text('Google 地圖')),
                DropdownMenuItem(value: '其他', child: Text('其他')),
              ],
              onChanged: (value) => setState(() => _sourceType = value ?? ''),
            ),
            if (_isEdit) ...[
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: _saving ? null : _delete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('刪除這筆收藏'),
              ),
            ],
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}
