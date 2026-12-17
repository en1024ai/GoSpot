import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/place.dart';
import '../services/backup_service.dart';
import '../services/place_repository.dart';
import '../services/share_service.dart';
import '../services/shared_list_service.dart';
import 'bottom_safe.dart';

/// 一鍵複製單間收藏的分享文字到剪貼簿，可直接貼到 LINE 傳給朋友。
Future<void> copyPlaceShareText(
  BuildContext context,
  Place place, {
  String? senderName,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final nickname = (senderName != null && senderName.trim().isNotEmpty)
      ? senderName.trim()
      : await SharedListService().loadNickname();
  final shareText = ShareService.encodeShareText(
    [place],
    senderName: nickname,
  );
  await Clipboard.setData(ClipboardData(text: shareText));
  messenger.showSnackBar(
    SnackBar(
      content: Text('已複製「${place.name}」分享文字，可直接貼到 LINE 傳給朋友'),
    ),
  );
}

/// 讓使用者勾選 1 間或多間收藏，一次打包複製成分享文字傳給朋友。
Future<void> showPickPlacesToShareSheet(
  BuildContext context,
  List<Place> places,
) async {
  if (places.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('目前還沒有收藏可以分享。')),
    );
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => _PickPlacesToShareSheet(places: places),
  );
}

class _PickPlacesToShareSheet extends StatefulWidget {
  const _PickPlacesToShareSheet({required this.places});

  final List<Place> places;

  @override
  State<_PickPlacesToShareSheet> createState() =>
      _PickPlacesToShareSheetState();
}

class _PickPlacesToShareSheetState extends State<_PickPlacesToShareSheet> {
  final Set<String> _selectedIds = {};
  String _keyword = '';
  bool _copying = false;

  List<Place> get _filtered {
    final kw = _keyword.trim().toLowerCase();
    if (kw.isEmpty) return widget.places;
    return widget.places
        .where(
          (p) => '${p.name} ${p.address} ${p.region} ${p.category}'
              .toLowerCase()
              .contains(kw),
        )
        .toList();
  }

  Future<void> _copySelected() async {
    final chosen =
        widget.places.where((p) => _selectedIds.contains(p.id)).toList();
    if (chosen.isEmpty) return;
    setState(() => _copying = true);
    try {
      final nickname = await SharedListService().loadNickname();
      final text = ShareService.encodeShareText(
        chosen,
        senderName: nickname,
      );
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已複製 ${chosen.length} 間收藏的分享文字，可直接貼到 LINE 傳給朋友',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filtered;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '挑選收藏分享給朋友',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '勾選想分享的店家，會產出「摘要＋匯入碼」文字，'
                    '貼到 LINE 對方就能直接看也能一鍵匯入。',
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: '搜尋店名、地址或地區',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _keyword = v),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text('已選 ${_selectedIds.length} 間'),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() {
                          _selectedIds.addAll(visible.map((p) => p.id));
                        }),
                        child: const Text('全選目前項目'),
                      ),
                      TextButton(
                        onPressed: _selectedIds.isEmpty
                            ? null
                            : () => setState(() => _selectedIds.clear()),
                        child: const Text('清除'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: visible.isEmpty
                  ? const Center(child: Text('沒有符合關鍵字的收藏'))
                  : ListView.separated(
                      itemCount: visible.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final p = visible[index];
                        return CheckboxListTile(
                          value: _selectedIds.contains(p.id),
                          onChanged: (checked) => setState(() {
                            if (checked == true) {
                              _selectedIds.add(p.id);
                            } else {
                              _selectedIds.remove(p.id);
                            }
                          }),
                          title: Text(p.name),
                          subtitle: Text(
                            [
                              p.category,
                              if (p.address.isNotEmpty) p.address,
                            ].join('・'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                10,
                16,
                12 + bottomSafeInset(context),
              ),
              child: FilledButton.icon(
                onPressed:
                    _selectedIds.isEmpty || _copying ? null : _copySelected,
                icon: const Icon(Icons.content_copy_outlined),
                label: Text('複製勾選的 ${_selectedIds.length} 間分享文字'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 貼上朋友分享文字並預覽勾選匯入。
Future<void> showImportShareDialog(
  BuildContext context,
  PlaceRepository repository,
) async {
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => _ImportShareSheet(repository: repository),
  );
}

class _ImportShareSheet extends StatefulWidget {
  const _ImportShareSheet({required this.repository});

  final PlaceRepository repository;

  @override
  State<_ImportShareSheet> createState() => _ImportShareSheetState();
}

class _ImportShareSheetState extends State<_ImportShareSheet> {
  final _controller = TextEditingController();
  ShareImportData? _preview;
  final Set<int> _checked = {};
  String? _error;
  bool _importing = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pasteAndParse() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      setState(() => _error = '剪貼簿裡沒有文字，請先複製朋友傳來的分享訊息。');
      return;
    }
    _controller.text = text;
    _parse();
  }

  void _parse() {
    try {
      final decoded = ShareService.decodeShareText(_controller.text);
      final existingKeys =
          widget.repository.places.map(BackupService.nameAddressKey).toSet();
      setState(() {
        _preview = decoded;
        _error = null;
        _checked
          ..clear()
          ..addAll([
            for (var i = 0; i < decoded.places.length; i++)
              if (!existingKeys.contains(
                BackupService.nameAddressKey(decoded.places[i]),
              ))
                i,
          ]);
      });
    } on ShareException catch (e) {
      setState(() {
        _preview = null;
        _error = e.message;
      });
    } catch (e) {
      setState(() {
        _preview = null;
        _error = '解析失敗：$e';
      });
    }
  }

  Future<void> _confirmImport() async {
    final preview = _preview;
    if (preview == null) return;
    final selected = [
      for (final i in _checked)
        if (i < preview.places.length) preview.places[i],
    ];
    if (selected.isEmpty) {
      setState(() => _error = '請至少勾選一間尚未收藏的店家。');
      return;
    }
    setState(() => _importing = true);
    try {
      final outcome = await widget.repository.importPlaces(
        selected,
        resetVisitCount: true,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            outcome.duplicates > 0
                ? '已匯入 ${outcome.added} 間（略過 ${outcome.duplicates} 間重複）'
                : '已匯入 ${outcome.added} 間朋友分享的收藏！',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final existingKeys =
        widget.repository.places.map(BackupService.nameAddressKey).toSet();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.82,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '匯入朋友分享的收藏',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '把朋友從 LINE 傳來的整段分享訊息貼進來，'
                      '可先預覽勾選再加入你的口袋名單（會自動去重、不影響你的到訪紀錄）。',
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _controller,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: '貼上整段分享文字（含 CAIDIANQU_SHARE_V1:...）',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: _importing ? null : _pasteAndParse,
                          icon: const Icon(Icons.content_paste_outlined),
                          label: const Text('從剪貼簿貼上並解析'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _importing ? null : _parse,
                          icon: const Icon(Icons.fact_check_outlined),
                          label: const Text('檢查內容'),
                        ),
                      ],
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: preview == null
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            '按「從剪貼簿貼上並解析」，即可預覽朋友分享的店家清單。',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: preview.places.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final p = preview.places[i];
                          final exists = existingKeys
                              .contains(BackupService.nameAddressKey(p));
                          return CheckboxListTile(
                            value: _checked.contains(i),
                            onChanged: exists
                                ? null
                                : (checked) => setState(() {
                                      if (checked == true) {
                                        _checked.add(i);
                                      } else {
                                        _checked.remove(i);
                                      }
                                    }),
                            title: Row(
                              children: [
                                Expanded(child: Text(p.name)),
                                if (exists)
                                  const Chip(
                                    label: Text(
                                      '已收藏',
                                      style: TextStyle(fontSize: 11),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                  ),
                              ],
                            ),
                            subtitle: Text(
                              [
                                '${p.category}${p.region.isNotEmpty ? '・${p.region}' : ''}',
                                if (p.address.isNotEmpty) p.address,
                                if (p.phone.isNotEmpty) '電話：${p.phone}',
                                if (p.hasCoordinates) '已含精準座標',
                              ].join('\n'),
                            ),
                            isThreeLine: true,
                          );
                        },
                      ),
              ),
              if (preview != null) ...[
                const Divider(height: 1),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    10,
                    16,
                    12 + bottomSafeInset(context),
                  ),
                  child: FilledButton.icon(
                    onPressed: _importing || _checked.isEmpty
                        ? null
                        : _confirmImport,
                    icon: const Icon(Icons.bookmark_add_outlined),
                    label: Text('加入勾選的 ${_checked.length} 間到我的收藏'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
