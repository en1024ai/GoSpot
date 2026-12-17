import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/backup_service.dart';
import '../services/place_repository.dart';
import '../widgets/bottom_safe.dart';
import '../widgets/share_place_dialogs.dart';
import 'shared_list_screen.dart';

/// 備份／還原收藏：收藏只存在手機本機，換手機、重裝或裝到另一支手機前，
/// 先複製備份文字保存起來，再到另一支手機貼上還原。
/// 不需帳號、不上傳；備份文字不含 Gemini API key。
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, required this.repository});

  final PlaceRepository repository;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  final _restoreController = TextEditingController();
  BackupData? _preview;
  String? _error;
  String? _result;
  bool _busy = false;

  @override
  void dispose() {
    _restoreController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyBackup() async {
    final places = widget.repository.places;
    if (places.isEmpty) {
      _showMessage('目前還沒有收藏，沒有東西可以備份。先新增收藏再來備份。');
      return;
    }
    final text = BackupService.encodeBackup(
      places: places,
      recentCenters: widget.repository.recentCenters,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() {
      _result = '已複製 ${places.length} 間收藏的備份文字。'
          '請馬上貼到備忘錄、LINE Keep 或存成檔案保存，'
          '不要只留在剪貼簿（複製別的東西就會被蓋掉）。';
    });
    _showMessage('備份文字已複製（${places.length} 間），請貼到安全的地方保存');
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      _showMessage('剪貼簿裡沒有文字，請先複製備份文字再貼上。');
      return;
    }
    setState(() {
      _restoreController.text = text;
      _preview = null;
      _error = null;
      _result = null;
    });
    _checkBackup();
  }

  void _checkBackup() {
    try {
      final data = BackupService.decodeBackup(_restoreController.text);
      setState(() {
        _preview = data;
        _error = null;
        _result = null;
      });
    } on BackupException catch (e) {
      setState(() {
        _preview = null;
        _error = e.message;
        _result = null;
      });
    } catch (_) {
      setState(() {
        _preview = null;
        _error = '這段文字讀不出來，不是有效的備份。目前收藏沒有被更動。';
        _result = null;
      });
    }
  }

  Future<void> _applyMerge(BackupData preview) async {
    final merge =
        BackupService.mergePlaces(widget.repository.places, preview.places);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('合併加入收藏'),
        content: Text(
          '將新增 ${merge.addedCount} 間到目前收藏，'
          '已有 ${merge.duplicateCount} 間重複會略過（目前的收藏不會被改掉）。'
          '\n\n確定合併嗎？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('合併加入'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _apply(preview, replace: false);
  }

  Future<void> _applyReplace(BackupData preview) async {
    final currentCount = widget.repository.places.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('取代目前收藏？'),
        content: Text(
          '目前的 $currentCount 間收藏會全部被移除，'
          '換成備份裡的 ${preview.places.length} 間，這個動作無法復原。'
          '\n\n建議先按上方「複製備份文字」把目前收藏備份一份再取代。'
          '\n\n確定要取代嗎？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('確定取代'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _apply(preview, replace: true);
  }

  Future<void> _apply(BackupData preview, {required bool replace}) async {
    setState(() => _busy = true);
    try {
      final outcome =
          await widget.repository.applyBackup(preview, replace: replace);
      if (!mounted) return;
      final message = replace
          ? '還原完成：已用備份取代，目前共 ${outcome.total} 間收藏。'
          : '還原完成：新增 ${outcome.added} 間，'
              '略過重複 ${outcome.duplicates} 間，目前共 ${outcome.total} 間收藏。';
      setState(() {
        _preview = null;
        _error = null;
        _result = message;
        _restoreController.clear();
      });
      _showMessage(message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '還原失敗：$e');
      _showMessage('還原失敗，請再試一次');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('備份／還原收藏')),
      body: ListenableBuilder(
        listenable: widget.repository,
        builder: (context, _) {
          final currentCount = widget.repository.places.length;
          final preview = _preview;
          final mergePreview = preview == null
              ? null
              : BackupService.mergePlaces(
                  widget.repository.places,
                  preview.places,
                );
          return ListView(
            padding: scrollBottomPadding(context),
            children: [
              Text(
                '收藏只存在這支手機裡，換手機、解除安裝重裝就會不見。'
                '先複製備份文字保存起來，要搬到另一支手機時，'
                '在那支手機貼上還原即可。不需帳號，備份不會上傳，'
                '也不含你的 Gemini API key。',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              Text('目前共收藏 $currentCount 間'),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '分享給親友／多人共用清單',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '不想備份整份清單時，可以只挑選幾間分享給朋友，'
                        '或使用 Google 試算表與親友共用同一份收藏清單。',
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _busy || currentCount == 0
                                ? null
                                : () => showPickPlacesToShareSheet(
                                      context,
                                      widget.repository.places,
                                    ),
                            icon: const Icon(Icons.share_outlined),
                            label: const Text('挑選幾間分享'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => showImportShareDialog(
                                      context,
                                      widget.repository,
                                    ),
                            icon: const Icon(Icons.move_to_inbox_outlined),
                            label: const Text('匯入朋友分享'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (context) => SharedListScreen(
                                          repository: widget.repository,
                                        ),
                                      ),
                                    ),
                            icon: const Icon(Icons.groups_outlined),
                            label: const Text('多人共用清單'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_result != null) ...[
                const SizedBox(height: 12),
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_result!),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '備份（複製到別的地方保存）',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '按下方按鈕後，整份收藏（含座標、到訪次數、收集來源）'
                        '會複製成一段文字。請貼到備忘錄、LINE Keep、'
                        '傳給自己或存成檔案；文字很長是正常的，'
                        '保存時不要改內容、不要漏掉頭尾。',
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _busy ? null : _copyBackup,
                        icon: const Icon(Icons.content_copy_outlined),
                        label: const Text('複製備份文字'),
                      ),
                    ],
                  ),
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
                        '還原（貼上備份文字）',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '把之前保存的備份文字整段貼進來，先按「檢查備份文字」'
                        '看內容，確認後再選合併或取代。檢查之前不會更動目前收藏。',
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _restoreController,
                        minLines: 5,
                        maxLines: 10,
                        keyboardType: TextInputType.multiline,
                        decoration: const InputDecoration(
                          hintText: '在這裡貼上備份文字（整段 JSON）',
                          alignLabelWithHint: true,
                        ),
                        onChanged: (_) {
                          if (_preview != null || _error != null) {
                            setState(() {
                              _preview = null;
                              _error = null;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _pasteFromClipboard,
                            icon: const Icon(Icons.content_paste_outlined),
                            label: const Text('從剪貼簿貼上'),
                          ),
                          FilledButton.icon(
                            onPressed: _busy ? null : _checkBackup,
                            icon: const Icon(Icons.fact_check_outlined),
                            label: const Text('檢查備份文字'),
                          ),
                        ],
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (preview != null && mergePreview != null) ...[
                        const SizedBox(height: 16),
                        const Divider(),
                        const SizedBox(height: 8),
                        Text(
                          '備份內容預覽',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          [
                            if (preview.exportedAtLabel.isNotEmpty)
                              '備份日期：${preview.exportedAtLabel}',
                            '可還原 ${preview.places.length} 間收藏',
                            if (preview.skippedInvalidCount > 0)
                              '跳過 ${preview.skippedInvalidCount} 筆無效資料（格式壞掉或沒有店名）',
                            if (preview.skippedDuplicateCount > 0)
                              '跳過 ${preview.skippedDuplicateCount} 筆備份內重複',
                            '目前收藏 $currentCount 間',
                            '合併加入會新增 ${mergePreview.addedCount} 間、'
                                '略過已存在的 ${mergePreview.duplicateCount} 間',
                          ].join('\n'),
                        ),
                        if (preview.places.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            '包含：${preview.places.take(5).map((p) => p.name).join('、')}'
                            '${preview.places.length > 5 ? '…等 ${preview.places.length} 間' : ''}',
                          ),
                        ],
                        const SizedBox(height: 16),
                        if (preview.places.isEmpty)
                          const Text(
                            '這份備份裡沒有可還原的收藏。'
                            '若選取代會把目前收藏全部清掉，請確認這真的是你要的。',
                          ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed:
                                  _busy ? null : () => _applyMerge(preview),
                              icon: const Icon(Icons.merge_outlined),
                              label: const Text('合併加入'),
                            ),
                            OutlinedButton.icon(
                              onPressed:
                                  _busy ? null : () => _applyReplace(preview),
                              icon: const Icon(Icons.swap_horiz_outlined),
                              label: const Text('取代目前收藏'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          '「合併加入」保留目前收藏，只補上備份裡沒有的；'
                          '「取代目前收藏」會先跳確認，確定後目前收藏全部換成備份內容。',
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          );
        },
      ),
    );
  }
}
