import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/place.dart';
import '../services/backup_service.dart';
import '../services/place_repository.dart';
import '../services/shared_list_service.dart';
import '../widgets/address_actions.dart';
import '../widgets/collapsible_hours.dart';
import '../widgets/bottom_safe.dart';
import '../widgets/source_url_actions.dart';

/// 多人共用清單管理頁（使用 Google 試算表 ＋ Apps Script，完全免費、免額外套件）。
///
/// 使用方式：
/// 1. 一人建立 Google 試算表並部署 Apps Script 網址，新增共用清單後按「複製邀請碼」傳給親友。
/// 2. 親友打開此頁按「貼上邀請碼加入」即可連線同一個共用清單。
/// 3. 隨時拉取大家收集的新地點到本機收藏，或挑選自己的收藏上傳到共用清單；個人到訪次數各自獨立。
class SharedListScreen extends StatefulWidget {
  const SharedListScreen({super.key, required this.repository});

  final PlaceRepository repository;

  @override
  State<SharedListScreen> createState() => _SharedListScreenState();
}

class _SharedListScreenState extends State<SharedListScreen> {
  final _service = SharedListService();
  final _nicknameController = TextEditingController();
  List<SharedListConfig> _configs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final nickname = await _service.loadNickname();
    final configs = await _service.loadConfigs();
    if (!mounted) return;
    setState(() {
      _nicknameController.text = nickname;
      _configs = configs;
      _loading = false;
    });
  }

  Future<void> _saveNickname() async {
    await _service.saveNickname(_nicknameController.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已儲存你的分享暱稱')),
    );
  }

  Future<void> _joinByInvite() async {
    final controller = TextEditingController();
    final added = await showDialog<SharedListConfig>(
      context: context,
      builder: (dialogContext) {
        String? error;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('貼上邀請碼加入共用清單'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('把朋友從 LINE 傳來的共用清單邀請訊息整段貼在下方：'),
                  const SizedBox(height: 10),
                  TextField(
                    controller: controller,
                    minLines: 3,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      hintText: '含 CAIDIANQU_LIST_V1:... 的邀請文字',
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final clip =
                          await Clipboard.getData(Clipboard.kTextPlain);
                      if (clip?.text != null) {
                        controller.text = clip!.text!;
                      }
                    },
                    icon: const Icon(Icons.content_paste_outlined),
                    label: const Text('從剪貼簿貼上'),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  try {
                    final cfg =
                        SharedListService.decodeInviteText(controller.text);
                    Navigator.pop(dialogContext, cfg);
                  } on SharedListException catch (e) {
                    setDialogState(() => error = e.message);
                  }
                },
                child: const Text('加入'),
              ),
            ],
          ),
        );
      },
    );
    controller.dispose();
    if (added == null || !mounted) return;
    await _saveConfig(added);
    if (!mounted) return;
    _openDetail(added);
  }

  Future<void> _addOrEditConfig({SharedListConfig? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final urlCtrl = TextEditingController(text: existing?.scriptUrl ?? '');
    final roomCtrl =
        TextEditingController(text: existing?.roomCode ?? 'family');
    final passCtrl = TextEditingController(text: existing?.passcode ?? '');

    final saved = await showDialog<SharedListConfig>(
      context: context,
      builder: (dialogContext) {
        String? error;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(existing == null ? '建立／連結 Google 試算表清單' : '編輯共用清單設定'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '清單名稱（必填）',
                      hintText: '例如：家庭出遊清單、高雄美食團',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Apps Script 網頁應用程式網址（必填）',
                      hintText: 'https://script.google.com/macros/s/.../exec',
                    ),
                    minLines: 1,
                    maxLines: 3,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: roomCtrl,
                    decoration: const InputDecoration(
                      labelText: '清單代碼（room）',
                      hintText: '同一個試算表可用不同代碼分開多組清單，例如 family',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    decoration: const InputDecoration(
                      labelText: '通行碼（選填）',
                      hintText: '若有在 Apps Script 設通行碼請填相同的字',
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  final name = nameCtrl.text.trim();
                  final url = urlCtrl.text.trim();
                  final room = roomCtrl.text.trim().isEmpty
                      ? 'default'
                      : roomCtrl.text.trim();
                  if (name.isEmpty) {
                    setDialogState(() => error = '請輸入清單名稱。');
                    return;
                  }
                  if (!SharedListService.isValidScriptUrl(url)) {
                    setDialogState(
                      () => error = '請貼上有效的 Google Apps Script 部署網址（/exec 結尾）。',
                    );
                    return;
                  }
                  final config = existing == null
                      ? SharedListConfig(
                          id: 'list-${DateTime.now().microsecondsSinceEpoch}',
                          name: name,
                          scriptUrl: url,
                          roomCode: room,
                          passcode: passCtrl.text.trim(),
                        )
                      : existing.copyWith(
                          name: name,
                          scriptUrl: url,
                          roomCode: room,
                          passcode: passCtrl.text.trim(),
                        );
                  Navigator.pop(dialogContext, config);
                },
                child: const Text('儲存'),
              ),
            ],
          ),
        );
      },
    );
    nameCtrl.dispose();
    urlCtrl.dispose();
    roomCtrl.dispose();
    passCtrl.dispose();

    if (saved == null || !mounted) return;
    await _saveConfig(saved);
  }

  Future<void> _saveConfig(SharedListConfig config) async {
    final next = [
      for (final c in _configs)
        if (c.id != config.id) c,
      config,
    ];
    await _service.saveConfigs(next);
    if (!mounted) return;
    setState(() => _configs = next);
  }

  Future<void> _removeConfig(SharedListConfig config) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移除共用清單連線'),
        content: Text(
          '確定要從這支手機移除「${config.name}」的連線嗎？'
          '（不會刪除雲端 Google 試算表資料，也不會刪除你的本機收藏。）',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final next = _configs.where((c) => c.id != config.id).toList();
    await _service.saveConfigs(next);
    if (mounted) setState(() => _configs = next);
  }

  Future<void> _copyInvite(SharedListConfig config) async {
    final text = SharedListService.encodeInviteText(config);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已複製「${config.name}」邀請碼，傳到 LINE 親友即可一鍵加入！'),
      ),
    );
  }

  Future<void> _openDetail(SharedListConfig config) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => SharedListDetailScreen(
          config: config,
          repository: widget.repository,
          service: _service,
          onConfigUpdated: _saveConfig,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('多人共用清單')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: scrollBottomPadding(context),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('我的分享暱稱', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          '分享店家或上傳到共用清單時，會顯示你是推薦人（例如：爸爸、小明）。',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _nicknameController,
                                decoration: const InputDecoration(
                                  labelText: '暱稱（選填）',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              onPressed: _saveNickname,
                              child: const Text('儲存'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _joinByInvite,
                      icon: const Icon(Icons.group_add_outlined),
                      label: const Text('貼上邀請碼加入'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _addOrEditConfig(),
                      icon: const Icon(Icons.add_link),
                      label: const Text('建立／連結試算表清單'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_configs.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '還沒有連結任何共用清單',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          SizedBox(height: 6),
                          Text(
                            '• 若你是建立者：在 Google 試算表部署 Apps Script 後，點「建立／連結試算表清單」填入網址，再把邀請碼傳給親友。\n'
                            '• 若親友已建好清單：複製他們傳來的邀請碼，點「貼上邀請碼加入」就能一起收集！',
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  for (final cfg in _configs) ...[
                    Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.groups_outlined),
                        ),
                        title: Text(cfg.name),
                        subtitle: Text(
                          '清單代碼：${cfg.roomCode}'
                          '${cfg.lastSyncedAt == null ? '' : '\n上次同步：${_formatTime(cfg.lastSyncedAt!)}'}',
                        ),
                        isThreeLine: cfg.lastSyncedAt != null,
                        onTap: () => _openDetail(cfg),
                        trailing: PopupMenuButton<String>(
                          onSelected: (value) {
                            if (value == 'invite') _copyInvite(cfg);
                            if (value == 'edit') _addOrEditConfig(existing: cfg);
                            if (value == 'delete') _removeConfig(cfg);
                          },
                          itemBuilder: (context) => const [
                            PopupMenuItem(
                              value: 'invite',
                              child: Text('複製清單邀請碼'),
                            ),
                            PopupMenuItem(
                              value: 'edit',
                              child: Text('編輯設定'),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('移除此清單'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
              ],
            ),
    );
  }

  static String _formatTime(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}/${two(dt.month)}/${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }
}

/// 單一共用清單內容頁：查看大家收集的地點、一鍵拉取到本機收藏、挑選本機收藏上傳分享。
class SharedListDetailScreen extends StatefulWidget {
  const SharedListDetailScreen({
    super.key,
    required this.config,
    required this.repository,
    required this.service,
    required this.onConfigUpdated,
  });

  final SharedListConfig config;
  final PlaceRepository repository;
  final SharedListService service;
  final Future<void> Function(SharedListConfig updated) onConfigUpdated;

  @override
  State<SharedListDetailScreen> createState() => _SharedListDetailScreenState();
}

class _SharedListDetailScreenState extends State<SharedListDetailScreen> {
  List<SharedListPlace> _remotePlaces = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final places = await widget.service.fetchPlaces(widget.config);
      await widget.onConfigUpdated(
        widget.config.copyWith(lastSyncedAt: DateTime.now()),
      );
      if (!mounted) return;
      setState(() {
        _remotePlaces = places;
        _loading = false;
      });
    } on SharedListException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '同步失敗：$e';
          _loading = false;
        });
      }
    }
  }

  /// 拉取共用清單中尚未加入本機收藏的所有地點。
  Future<void> _pullAllNew() async {
    if (_remotePlaces.isEmpty) return;
    setState(() => _busy = true);
    try {
      final incoming = _remotePlaces.map((e) {
        final p = e.place;
        final rec = e.addedBy.isNotEmpty
            ? '${widget.config.name}（${e.addedBy}）'
            : widget.config.name;
        return p.copyWith(
          sourceName: p.sourceName.isNotEmpty ? p.sourceName : rec,
          sourceType: p.sourceType.isNotEmpty ? p.sourceType : '其他',
        );
      }).toList();
      final outcome = await widget.repository.importPlaces(
        incoming,
        resetVisitCount: true,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            outcome.added == 0
                ? '所有共用地點都已經在你的本機收藏裡了'
                : '已加入 ${outcome.added} 間新地點到你的收藏（略過 ${outcome.duplicates} 間重複）',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pullSingle(SharedListPlace item) async {
    final p = item.place;
    final rec = item.addedBy.isNotEmpty
        ? '${widget.config.name}（${item.addedBy}）'
        : widget.config.name;
    final outcome = await widget.repository.importPlaces(
      [
        p.copyWith(
          sourceName: p.sourceName.isNotEmpty ? p.sourceName : rec,
          sourceType: p.sourceType.isNotEmpty ? p.sourceType : '其他',
        ),
      ],
      resetVisitCount: true,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          outcome.added > 0 ? '已將「${p.name}」加入你的收藏' : '「${p.name}」已經在你的收藏中',
        ),
      ),
    );
  }

  /// 挑選本機收藏上傳到此共用清單。
  Future<void> _pushLocalPlaces() async {
    final localPlaces = widget.repository.places;
    if (localPlaces.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('你目前還沒有本機收藏可以上傳。')),
      );
      return;
    }
    final chosen = await showModalBottomSheet<List<Place>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _PickLocalToPushSheet(
        localPlaces: localPlaces,
        existingRemoteKeys: _remotePlaces.map((e) => e.key).toSet(),
      ),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      final nickname = await widget.service.loadNickname();
      final result = await widget.service.pushPlaces(
        widget.config,
        chosen,
        senderName: nickname,
      );
      await widget.onConfigUpdated(
        widget.config.copyWith(lastSyncedAt: DateTime.now()),
      );
      if (!mounted) return;
      setState(() => _remotePlaces = result.places);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '上傳完成：新增 ${result.added} 間、更新 ${result.updated} 間到「${widget.config.name}」',
          ),
        ),
      );
    } on SharedListException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('上傳失敗：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteFromShared(SharedListPlace item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('從共用清單移除'),
        content: Text(
          '確定要從共用清單「${widget.config.name}」移除「${item.place.name}」嗎？'
          '（不會刪除大家手機裡已經匯入的本機收藏。）',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final updated = await widget.service.deletePlace(widget.config, item.key);
      if (!mounted) return;
      setState(() => _remotePlaces = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已從共用清單移除「${item.place.name}」')),
      );
    } on SharedListException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyInvite() async {
    final text = SharedListService.encodeInviteText(widget.config);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已複製清單邀請碼，可貼到 LINE 邀請親友加入')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.repository,
      builder: (context, _) {
        final localKeys =
            widget.repository.places.map(BackupService.nameAddressKey).toSet();
        final newCount = _remotePlaces
            .where(
              (item) => !localKeys.contains(
                BackupService.nameAddressKey(item.place),
              ),
            )
            .length;

        return Scaffold(
          appBar: AppBar(
            title: Text(widget.config.name),
            actions: [
              IconButton(
                icon: const Icon(Icons.share_outlined),
                tooltip: '複製清單邀請碼',
                onPressed: _copyInvite,
              ),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: '重新同步',
                onPressed: _loading || _busy ? null : _refresh,
              ),
            ],
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    padding: scrollBottomPadding(context),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '共用清單共 ${_remotePlaces.length} 間'
                                '${newCount > 0 ? '（其中 $newCount 間你尚未收藏）' : '（你已全部同步）'}',
                                style: theme.textTheme.titleSmall,
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  FilledButton.icon(
                                    onPressed: _busy || newCount == 0
                                        ? null
                                        : _pullAllNew,
                                    icon: const Icon(Icons.download_outlined),
                                    label: Text('匯入 $newCount 間新地點'),
                                  ),
                                  FilledButton.tonalIcon(
                                    onPressed:
                                        _busy ? null : _pushLocalPlaces,
                                    icon: const Icon(Icons.upload_outlined),
                                    label: const Text('上傳我的收藏到此清單'),
                                  ),
                                ],
                              ),
                              if (_busy) ...[
                                const SizedBox(height: 10),
                                const LinearProgressIndicator(),
                              ],
                              if (_error != null) ...[
                                const SizedBox(height: 10),
                                Text(
                                  _error!,
                                  style: TextStyle(
                                    color: theme.colorScheme.error,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_remotePlaces.isEmpty && _error == null)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              '這個共用清單目前是空的。按上方「上傳我的收藏到此清單」分享你的第一間店！',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      else
                        for (final item in _remotePlaces) ...[
                          _buildRemoteCard(context, item, localKeys),
                          const SizedBox(height: 8),
                        ],
                    ],
                  ),
                ),
        );
      },
    );
  }

  Widget _buildRemoteCard(
    BuildContext context,
    SharedListPlace item,
    Set<String> localKeys,
  ) {
    final p = item.place;
    final theme = Theme.of(context);
    final alreadyLocal = localKeys.contains(BackupService.nameAddressKey(p));
    final address = p.address.trim();
    final sourceUrl = p.sourceUrl.trim();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    p.name,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                Chip(
                  label: Text(p.category),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 20),
                  tooltip: '從共用清單移除',
                  onPressed: _busy ? null : () => _deleteFromShared(item),
                ),
              ],
            ),
            if (item.addedBy.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '由 ${item.addedBy} 分享',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            if (address.isNotEmpty)
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => showAddressActions(context, address),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          '地址：$address',
                          style: TextStyle(
                            color: theme.colorScheme.primary,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    tooltip: '複製地址',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => copyAddressToClipboard(context, address),
                  ),
                  IconButton(
                    icon: const Icon(Icons.location_searching, size: 18),
                    tooltip: '開啟 Google Maps',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => openAddressInGoogleMaps(context, address),
                  ),
                ],
              ),
            if (p.phone.isNotEmpty) Text('電話：${p.phone}'),
            if (p.hours.trim().isNotEmpty) CollapsibleHoursRow(hours: p.hours),
            if (p.notes.isNotEmpty) Text('備註：${p.notes}'),
            if (sourceUrl.isNotEmpty)
              InkWell(
                onTap: () => showSourceUrlActions(context, sourceUrl),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    '來源連結：$sourceUrl',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.colorScheme.primary,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (alreadyLocal)
                  const Chip(
                    avatar: Icon(Icons.check_circle, size: 16),
                    label: Text('已在我的收藏'),
                    visualDensity: VisualDensity.compact,
                  )
                else
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : () => _pullSingle(item),
                    icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                    label: const Text('加入我的收藏'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PickLocalToPushSheet extends StatefulWidget {
  const _PickLocalToPushSheet({
    required this.localPlaces,
    required this.existingRemoteKeys,
  });

  final List<Place> localPlaces;
  final Set<String> existingRemoteKeys;

  @override
  State<_PickLocalToPushSheet> createState() => _PickLocalToPushSheetState();
}

class _PickLocalToPushSheetState extends State<_PickLocalToPushSheet> {
  final Set<String> _selectedIds = {};
  String _keyword = '';

  @override
  void initState() {
    super.initState();
    // 預設勾選雲端尚未存在的本機收藏
    for (final p in widget.localPlaces) {
      final key = '${p.name.trim()}|${p.address.trim()}';
      if (!widget.existingRemoteKeys.contains(key)) {
        _selectedIds.add(p.id);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final kw = _keyword.trim().toLowerCase();
    final visible = kw.isEmpty
        ? widget.localPlaces
        : widget.localPlaces
            .where(
              (p) => '${p.name} ${p.address} ${p.region}'
                  .toLowerCase()
                  .contains(kw),
            )
            .toList();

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
                    '選擇要上傳到共用清單的收藏',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: '搜尋店名、地址或地區',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _keyword = v),
                  ),
                  Row(
                    children: [
                      Text('已選 ${_selectedIds.length} 間'),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() {
                          _selectedIds.addAll(visible.map((p) => p.id));
                        }),
                        child: const Text('全選'),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _selectedIds.clear()),
                        child: const Text('全不選'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.separated(
                itemCount: visible.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final p = visible[i];
                  final key = '${p.name.trim()}|${p.address.trim()}';
                  final inCloud = widget.existingRemoteKeys.contains(key);
                  return CheckboxListTile(
                    value: _selectedIds.contains(p.id),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        _selectedIds.add(p.id);
                      } else {
                        _selectedIds.remove(p.id);
                      }
                    }),
                    title: Row(
                      children: [
                        Expanded(child: Text(p.name)),
                        if (inCloud)
                          const Chip(
                            label: Text('雲端已有', style: TextStyle(fontSize: 11)),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                          ),
                      ],
                    ),
                    subtitle: Text(
                      p.address.isNotEmpty ? p.address : p.region,
                      maxLines: 1,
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
                onPressed: _selectedIds.isEmpty
                    ? null
                    : () {
                        final chosen = widget.localPlaces
                            .where((p) => _selectedIds.contains(p.id))
                            .toList();
                        Navigator.of(context).pop(chosen);
                      },
                icon: const Icon(Icons.cloud_upload_outlined),
                label: Text('上傳勾選的 ${_selectedIds.length} 間'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
