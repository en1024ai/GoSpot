import 'package:flutter/material.dart';

import '../models/place.dart';
import '../services/geocoding_service.dart';
import '../services/maps_import_service.dart';
import '../services/place_repository.dart';
import '../utils/taiwan_address.dart';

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

  String _category = '美食';
  String _sourceType = '';
  int _visitCount = 0;
  DateTime? _lastVisitedAt;
  double? _latitude;
  double? _longitude;
  bool _importing = false;
  bool _saving = false;
  String? _importMessage;

  final _mapsImport = MapsImportService();
  final _geocoding = GeocodingService();

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final place = widget.existing;
    if (place != null) {
      _nameController.text = place.name;
      _category = kCategories.contains(place.category)
          ? place.category
          : '其他';
      _regionController.text = place.region;
      _addressController.text = place.address;
      _phoneController.text = place.phone;
      _hoursController.text = place.hours;
      _notesController.text = place.notes;
      _sourceUrlController.text = place.sourceUrl;
      _sourceNameController.text = place.sourceName;
      _sourceType = kSourceTypes.contains(place.sourceType)
          ? place.sourceType
          : '';
      _latitude = place.latitude;
      _longitude = place.longitude;
      _visitCount = place.visitCount;
      _lastVisitedAt = place.lastVisitedAt;
    }
  }

  @override
  void dispose() {
    _importController.dispose();
    _nameController.dispose();
    _regionController.dispose();
    _addressController.dispose();
    _phoneController.dispose();
    _hoursController.dispose();
    _notesController.dispose();
    _sourceUrlController.dispose();
    _sourceNameController.dispose();
    super.dispose();
  }

  Future<void> _runImport() async {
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
      final result = await _mapsImport.importFromText(text);
      if (!mounted) return;
      setState(() {
        // 只填入抓到的值，不覆蓋使用者已輸入的欄位（抓到新值時以匯入為準的欄位除外）
        if (result.name.isNotEmpty) _nameController.text = result.name;
        if (result.address.isNotEmpty) {
          _addressController.text = result.address;
        }
        if (result.region.isNotEmpty) _regionController.text = result.region;
        _sourceUrlController.text = result.sourceUrl;
        if (_sourceType.isEmpty) _sourceType = 'Google 地圖';
        _latitude = result.latitude ?? _latitude;
        _longitude = result.longitude ?? _longitude;
        _importMessage = [
          '已自動填入，請確認各欄位後再儲存。',
          ...result.warnings,
        ].join('\n');
      });
    } on MapsImportException catch (e) {
      if (mounted) setState(() => _importMessage = e.message);
    } catch (e) {
      if (mounted) setState(() => _importMessage = '匯入失敗：$e');
    } finally {
      if (mounted) setState(() => _importing = false);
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
    final result = await _geocoding.geocode(query);
    if (!mounted) return;
    setState(() => _saving = false);
    if (result == null) {
      _showMessage('定位不到「$query」，座標留白，不猜測。');
      return;
    }
    setState(() {
      _latitude = result.point.latitude;
      _longitude = result.point.longitude;
    });
    _showMessage('已定位：${result.displayName}');
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    var latitude = _latitude;
    var longitude = _longitude;
    final address = _addressController.text.trim();
    final addressChanged =
        _isEdit && widget.existing!.address != address;
    if ((latitude == null || longitude == null || addressChanged) &&
        address.isNotEmpty) {
      // 地址自動定位；定位不到就留白，不猜座標
      final result = await _geocoding.geocode(address);
      if (result != null) {
        latitude = result.point.latitude;
        longitude = result.point.longitude;
      } else if (addressChanged) {
        latitude = null;
        longitude = null;
      }
    }

    var region = _regionController.text.trim();
    if (region.isEmpty && address.isNotEmpty) {
      region = deriveRegion(address);
    }

    final now = DateTime.now();
    // 到訪次數：歸零清除最近日期；由 0 改成有次數且無日期時記為今天。
    final lastVisitedAt = _visitCount == 0
        ? null
        : (_lastVisitedAt ?? now);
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
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '用 Google 地圖網址匯入',
                      style: Theme.of(context).textTheme.titleMedium,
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
                    FilledButton.icon(
                      onPressed: _importing ? null : _runImport,
                      icon: _importing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_fix_high_outlined),
                      label: Text(_importing ? '匯入中…' : '自動填入'),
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
              onChanged: (value) =>
                  setState(() => _category = value ?? '美食'),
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
              decoration: const InputDecoration(labelText: '地址'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _latitude != null && _longitude != null
                        ? '座標：${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}'
                        : '尚無座標，儲存時會依地址自動定位',
                  ),
                ),
                TextButton.icon(
                  onPressed: _saving ? null : _relocate,
                  icon: const Icon(Icons.my_location_outlined),
                  label: const Text('重新定位'),
                ),
              ],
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
                      style: Theme.of(context).textTheme.titleMedium,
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
                            style: Theme.of(context).textTheme.titleLarge,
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
              decoration: const InputDecoration(labelText: '來源連結'),
              keyboardType: TextInputType.url,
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
              onChanged: (value) =>
                  setState(() => _sourceType = value ?? ''),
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
