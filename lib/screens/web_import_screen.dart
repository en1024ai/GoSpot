import 'package:flutter/material.dart';

import '../data/source_directory.dart';
import '../data/taiwan_regions.dart';
import '../models/place.dart';
import '../models/web_import.dart';
import '../services/geocoding_service.dart';
import '../services/place_repository.dart';
import '../services/storage_service.dart';
import '../services/web_import_service.dart';
import '../widgets/bottom_safe.dart';

/// 網路匯入：依縣市／地區、來源類型、指定網紅／網站／YouTuber 名稱
/// 收集公開介紹。預設免申請、免填 key，直接用公開搜尋收集；
/// 進階模式可填 Gemini API key（只存手機本機）改用 AI 收集。
/// 結果先進候選清單，勾選後才加入收藏並註明來源。
class WebImportScreen extends StatefulWidget {
  const WebImportScreen({
    super.key,
    required this.repository,
    required this.service,
  });

  final PlaceRepository repository;
  final WebImportService service;

  @override
  State<WebImportScreen> createState() => _WebImportScreenState();
}

class _WebImportScreenState extends State<WebImportScreen> {
  String _county = '';
  String _district = '';
  String _category = '';
  final Set<String> _sourceTypes = {'網頁/部落格'};
  final _apiKeyController = TextEditingController();
  bool _showApiKey = false;
  final _storage = StorageService();
  final _creatorController = TextEditingController();
  final _keywordController = TextEditingController();
  int _count = 5;

  bool _collecting = false;
  String? _message;
  List<WebImportCandidate> _candidates = [];
  final Set<int> _checked = {};

  // 候選清單篩選
  String _candidateCategory = '全部';
  String _candidateSourceType = '全部來源';
  String _candidateDistrict = '全部地區';
  String _candidateKeyword = '';

  final _geocoding = GeocodingService();

  @override
  void initState() {
    super.initState();
    _storage.loadGeminiApiKey().then((key) {
      if (mounted && key.isNotEmpty) _apiKeyController.text = key;
    });
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _creatorController.dispose();
    _keywordController.dispose();
    super.dispose();
  }

  Future<void> _pickSourceFromDirectory() async {
    final entry = await showModalBottomSheet<SourceEntry>(
      useSafeArea: true,
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => const _SourceDirectoryPicker(),
    );
    if (entry == null || !mounted) return;
    setState(() {
      _creatorController.text = entry.searchName;
      _sourceTypes.add(entry.type);
      _message = '已選「${entry.name}」，來源類型自動勾選「${entry.type}」，按開始收集即可。';
    });
  }

  Future<void> _collect() async {
    if (_county.isEmpty && _creatorController.text.trim().isEmpty) {
      setState(() => _message = '請選一個縣市，或填寫網紅／網站／YouTuber 名稱。');
      return;
    }
    if (_sourceTypes.isEmpty) {
      setState(() => _message = '請至少勾選一種來源類型。');
      return;
    }
    setState(() {
      _collecting = true;
      _message = _apiKeyController.text.trim().isEmpty
          ? '免申請模式搜尋中，約需 10 到 60 秒，請不要關閉 App…'
          : 'AI 模式搜尋中，約需 30 秒到 2 分鐘，請不要關閉 App…';
    });
    try {
      await _storage.saveGeminiApiKey(_apiKeyController.text);
      final candidates = await widget.service.collect(
        WebImportRequest(
          county: _county,
          district: _district,
          category: _category,
          sourceTypes: _sourceTypes.toList(),
          creatorName: _creatorController.text.trim(),
          keyword: _keywordController.text.trim(),
          count: _count,
        ),
        apiKey: _apiKeyController.text,
        onProgress: (message) {
          if (mounted) setState(() => _message = message);
        },
      );
      if (!mounted) return;
      setState(() {
        _candidates = candidates;
        _checked
          ..clear()
          ..addAll(List.generate(candidates.length, (i) => i));
        final note = widget.service.lastCollectNote;
        _message = candidates.isEmpty
            ? '沒有收集到符合條件的公開介紹，換個縣市或名稱再試。'
            : '收集到 ${candidates.length} 間候選，勾選後加入收藏。'
                '${note == null ? '' : '\n$note'}';
      });
    } on WebImportNotConfiguredException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } on WebImportException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (e) {
      if (mounted) setState(() => _message = '收集失敗：$e');
    } finally {
      if (mounted) setState(() => _collecting = false);
    }
  }

  List<int> get _visibleCandidateIndexes {
    final kw = _candidateKeyword.trim().toLowerCase();
    return [
      for (var i = 0; i < _candidates.length; i++)
        if ((_candidateCategory == '全部' ||
                _candidates[i].category == _candidateCategory) &&
            (_candidateSourceType == '全部來源' ||
                _candidates[i].sourceType == _candidateSourceType) &&
            (_candidateDistrict == '全部地區' ||
                _candidates[i].district == _candidateDistrict) &&
            (kw.isEmpty ||
                '${_candidates[i].name} ${_candidates[i].address} ${_candidates[i].sourceName}'
                    .toLowerCase()
                    .contains(kw)))
          i,
    ];
  }

  Future<void> _addChecked() async {
    final selected = [
      for (final i in _checked)
        if (i < _candidates.length) _candidates[i],
    ];
    if (selected.isEmpty) {
      setState(() => _message = '請先勾選要加入的候選。');
      return;
    }
    setState(() {
      _collecting = true;
      _message = '加入收藏中，依地址補座標…';
    });
    // 沒有座標的候選，加入前依地址定位寫入座標欄位（定位不到留白並記錄，
    // 之後可在地圖按「補齊座標」重試或編輯手動填座標）。
    final prepared = <WebImportCandidate>[];
    var geocoded = 0;
    var withoutCoordinates = 0;
    for (var i = 0; i < selected.length; i++) {
      final c = selected[i];
      if (c.hasCoordinates) {
        prepared.add(c);
        continue;
      }
      if (mounted) {
        setState(() => _message = '補座標中 ${i + 1}/${selected.length}…');
      }
      final outcome = await PlaceGeocoder(_geocoding).geocodePlace(
        name: c.name,
        address: c.address,
        region: c.region,
      );
      final result = outcome.result;
      if (result != null) {
        geocoded++;
        prepared.add(
          c.copyWith(
            latitude: result.point.latitude,
            longitude: result.point.longitude,
            coordinateLookupAt: DateTime.now(),
          ),
        );
      } else {
        withoutCoordinates++;
        prepared.add(c.copyWith(coordinateLookupAt: DateTime.now()));
      }
      if (i < selected.length - 1) {
        // Nominatim 使用政策：不要高頻查詢
        await Future<void>.delayed(const Duration(milliseconds: 1100));
      }
    }
    final added = await widget.repository.addCandidates(prepared);
    if (!mounted) return;
    setState(() {
      _collecting = false;
      _message = [
        added == selected.length
            ? '已加入 $added 間收藏。'
            : '已加入 $added 間（其餘已收藏過，自動去重）。',
        if (geocoded > 0) '其中 $geocoded 間已補上座標，地圖可標示。',
        if (withoutCoordinates > 0)
          '$withoutCoordinates 間尚無座標（地址定位不到或沒有地址），'
              '可在收藏地圖按「補齊座標」重試，或編輯手動填座標。',
      ].join('\n');
    });
  }

  @override
  Widget build(BuildContext context) {
    final districts = _county.isEmpty
        ? const <String>[]
        : (kTaiwanRegions[_county] ?? const <String>[]);
    final candidateDistricts = <String>{
      for (final c in _candidates)
        if (c.district.isNotEmpty) c.district,
    }.toList()
      ..sort();
    final visible = _visibleCandidateIndexes;

    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: ListView(
        padding: scrollBottomPadding(context),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '從網路公開介紹收集',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '不用申請、不用填 key，直接按「開始收集」就能用。'
                    '依縣市地區、來源類型或指定網紅／網站／YouTuber 名稱，'
                    '收集公開介紹的美食景點；每間會註明收集來源並附原始連結。'
                    '免申請模式結果可能比較粗（偶爾抓到清單文章、地址可能留白），'
                    '勾選前請先看一下候選內容。',
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _county,
                          decoration: const InputDecoration(labelText: '縣市'),
                          items: [
                            const DropdownMenuItem(
                              value: '',
                              child: Text('不限縣市'),
                            ),
                            for (final county in kTaiwanRegions.keys)
                              DropdownMenuItem(
                                value: county,
                                child: Text(county),
                              ),
                          ],
                          onChanged: (value) => setState(() {
                            _county = value ?? '';
                            _district = '';
                          }),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: districts.contains(_district) ? _district : '',
                          decoration: const InputDecoration(labelText: '鄉鎮市區'),
                          items: [
                            const DropdownMenuItem(
                              value: '',
                              child: Text('不限地區'),
                            ),
                            for (final d in districts)
                              DropdownMenuItem(value: d, child: Text(d)),
                          ],
                          onChanged: districts.isEmpty
                              ? null
                              : (value) =>
                                  setState(() => _district = value ?? ''),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _category,
                    decoration: const InputDecoration(labelText: '分類'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('全部分類')),
                      for (final c in kCategories)
                        DropdownMenuItem(value: c, child: Text(c)),
                    ],
                    onChanged: (value) => setState(() => _category = value ?? ''),
                  ),
                  const SizedBox(height: 12),
                  const Text('來源類型（可複選，FB／IG 通常比較久）'),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final type in kWebSourceTypes)
                        FilterChip(
                          label: Text(type),
                          selected: _sourceTypes.contains(type),
                          onSelected: (selected) => setState(() {
                            if (selected) {
                              _sourceTypes.add(type);
                            } else {
                              _sourceTypes.remove(type);
                            }
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _creatorController,
                          decoration: const InputDecoration(
                            labelText: '指定網紅／網站／YouTuber 名稱',
                            hintText: '填了就只收集他介紹過的店家，也可以從名單選',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: OutlinedButton.icon(
                          onPressed: _pickSourceFromDirectory,
                          icon: const Icon(Icons.list_alt_outlined),
                          label: const Text('從名單選'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _keywordController,
                    decoration: const InputDecoration(
                      labelText: '主題關鍵字',
                      hintText: '例如：拉麵、夜市、親子景點',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    value: _count,
                    decoration: const InputDecoration(labelText: '收集數量'),
                    items: const [
                      DropdownMenuItem(value: 5, child: Text('5 間（快速）')),
                      DropdownMenuItem(value: 10, child: Text('10 間')),
                      DropdownMenuItem(value: 20, child: Text('20 間')),
                    ],
                    onChanged: (value) => setState(() => _count = value ?? 5),
                  ),
                  const SizedBox(height: 8),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('AI 精準收集（選填）'),
                    subtitle:
                        const Text('不用填也能收集。填了 AI 會幫你讀文章、整理店家，結果較完整'),
                    children: [
                      TextField(
                        controller: _apiKeyController,
                        obscureText: !_showApiKey,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: 'Gemini API key（選填）',
                          hintText: '貼上你在 Google AI Studio 申請的 key',
                          helperText:
                              '這是選填的：不填就用免申請收集，一樣能用。填了改由 AI 讀文章整理店名和地址，結果通常較完整。'
                              'key 只存在這支手機；申請方式：aistudio.google.com 登入後點「Get API key」。',
                          helperMaxLines: 3,
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: Icon(
                                  _showApiKey
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                ),
                                tooltip: _showApiKey ? '隱藏 key' : '顯示 key',
                                onPressed: () =>
                                    setState(() => _showApiKey = !_showApiKey),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: '清除已儲存的 key',
                                onPressed: () async {
                                  _apiKeyController.clear();
                                  await _storage.saveGeminiApiKey('');
                                  if (mounted) {
                                    setState(() => _message = '已清除儲存的 API key。');
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        onChanged: (value) => _storage.saveGeminiApiKey(value),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _collecting ? null : _collect,
                    icon: _collecting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.travel_explore_outlined),
                    label: Text(_collecting ? '收集中…' : '開始收集'),
                  ),
                  if (_collecting) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  if (_message != null) ...[
                    const SizedBox(height: 12),
                    Text(_message!),
                  ],
                ],
              ),
            ),
          ),
          if (_candidates.isNotEmpty) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '候選清單（勾選後加入收藏）',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final c in ['全部', ...kCategories])
                          ChoiceChip(
                            label: Text(c),
                            selected: _candidateCategory == c,
                            onSelected: (_) =>
                                setState(() => _candidateCategory = c),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: _candidateSourceType,
                            decoration: const InputDecoration(labelText: '來源類型'),
                            items: [
                              const DropdownMenuItem(
                                value: '全部來源',
                                child: Text('全部來源'),
                              ),
                              for (final t in kWebSourceTypes)
                                DropdownMenuItem(value: t, child: Text(t)),
                            ],
                            onChanged: (value) => setState(
                              () => _candidateSourceType = value ?? '全部來源',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: candidateDistricts
                                        .contains(_candidateDistrict) ||
                                    _candidateDistrict == '全部地區'
                                ? _candidateDistrict
                                : '全部地區',
                            decoration: const InputDecoration(labelText: '鄉鎮市區'),
                            items: [
                              const DropdownMenuItem(
                                value: '全部地區',
                                child: Text('全部地區'),
                              ),
                              for (final d in candidateDistricts)
                                DropdownMenuItem(value: d, child: Text(d)),
                            ],
                            onChanged: (value) => setState(
                              () => _candidateDistrict = value ?? '全部地區',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      decoration: const InputDecoration(
                        labelText: '關鍵字',
                        hintText: '搜尋候選店名、地址或來源…',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (value) =>
                          setState(() => _candidateKeyword = value),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            for (final i in visible) ...[
              Card(
                child: CheckboxListTile(
                  value: _checked.contains(i),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _checked.add(i);
                    } else {
                      _checked.remove(i);
                    }
                  }),
                  title: Text(_candidates[i].name),
                  subtitle: Text(
                    [
                      _candidates[i].category,
                      if (_candidates[i].region.isNotEmpty)
                        _candidates[i].region,
                      if (_candidates[i].address.isNotEmpty)
                        _candidates[i].address,
                      if (_candidates[i].hasCoordinates)
                        '座標：${_candidates[i].latitude!.toStringAsFixed(6)}, '
                            '${_candidates[i].longitude!.toStringAsFixed(6)}'
                      else if (_candidates[i].address.trim().isNotEmpty)
                        '尚無座標，加入時會依地址自動補'
                      else
                        '尚無座標也沒有地址，加入後請編輯補地址或座標',
                      if (_candidates[i].sourceLabel.isNotEmpty)
                        '收集來源：${_candidates[i].sourceLabel}',
                    ].join('\n'),
                  ),
                  isThreeLine: true,
                ),
              ),
              const SizedBox(height: 8),
            ],
            FilledButton.icon(
              onPressed: _collecting ? null : _addChecked,
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text('加入勾選的 ${_checked.length} 間到收藏'),
            ),
          ],
        ],
      ),
    );
  }
}

/// 來源名單選擇器：可搜尋、依類型/擅長分類篩選，點選回傳該來源。
class _SourceDirectoryPicker extends StatefulWidget {
  const _SourceDirectoryPicker();

  @override
  State<_SourceDirectoryPicker> createState() => _SourceDirectoryPickerState();
}

class _SourceDirectoryPickerState extends State<_SourceDirectoryPicker> {
  String _keyword = '';
  String _type = '全部';
  String _category = '全部';

  @override
  Widget build(BuildContext context) {
    final entries = filterSourceDirectory(
      keyword: _keyword,
      type: _type,
      category: _category,
    );
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '從名單選來源（共 ${kSourceDirectory.length} 個）',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  const Text('台灣美食/景點分享的網紅、YouTuber、網站與粉專，點一個就自動填好名稱。'),
                  const SizedBox(height: 12),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: '搜尋名稱、地區或關鍵字',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                    onChanged: (value) => setState(() => _keyword = value),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final t in ['全部', ...kWebSourceTypes])
                        ChoiceChip(
                          label: Text(t),
                          selected: _type == t,
                          onSelected: (_) => setState(() => _type = t),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final c in ['全部', ...kSourceDirectoryCategories])
                        ChoiceChip(
                          label: Text(c == '全部' ? '全部擅長' : c),
                          selected: _category == c,
                          onSelected: (_) => setState(() => _category = c),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: entries.isEmpty
                  ? const Center(child: Text('沒有符合的來源，換個關鍵字或篩選試試。'))
                  : ListView.separated(
                      itemCount: entries.length,
                      separatorBuilder: (context, index) =>
                          const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final e = entries[index];
                        return ListTile(
                          leading: CircleAvatar(
                            child: Icon(switch (e.type) {
                              'YouTube' => Icons.play_circle_outline,
                              'Instagram' => Icons.camera_alt_outlined,
                              'Facebook' => Icons.thumb_up_outlined,
                              _ => Icons.language_outlined,
                            }),
                          ),
                          title: Text(e.name),
                          subtitle: Text(
                            '${e.type}・擅長${e.category}・${e.region}\n${e.intro}',
                          ),
                          isThreeLine: true,
                          onTap: () => Navigator.of(context).pop(e),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
