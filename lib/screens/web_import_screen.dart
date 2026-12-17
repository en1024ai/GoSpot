import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../data/source_directory.dart';
import '../data/taiwan_regions.dart';
import '../models/place.dart';
import '../models/web_import.dart';
import '../services/geocoding_service.dart';
import '../services/place_repository.dart';
import '../services/storage_service.dart';
import '../services/url_video_import_service.dart';
import '../services/web_import_service.dart';
import '../utils/coordinates.dart';
import '../widgets/address_actions.dart';
import '../widgets/bottom_safe.dart';
import '../widgets/collapsible_hours.dart';
import '../widgets/maps_webview_importer.dart';
import '../widgets/source_url_actions.dart';
import '../widgets/web_page_reader_dialog.dart';

enum _WebImportMode { keyword, url }

/// 網路匯入：
/// - 主畫面保持精簡，提供免申請的「關鍵字收集」與簡化版「網址匯入」。
/// - 需要 Gemini API Key 的功能（AI 精準收集、影片畫面收集：YouTube 看畫面／多張截圖／短影片檔）
///   全部集中收合在底部的「進階搜尋（AI 功能）」裡，不使用 AI 時完全不干擾畫面。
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
  _WebImportMode _mode = _WebImportMode.keyword;

  // 模式 1：關鍵字收集欄位
  String _county = '';
  String _district = '';
  String _category = '';
  final Set<String> _sourceTypes = {'網頁/部落格'};
  final _creatorController = TextEditingController();
  final _keywordController = TextEditingController();
  int _count = 5;

  // 模式 2：簡化網址匯入欄位
  final _urlController = TextEditingController();

  // 進階搜尋（AI 功能）欄位
  final _apiKeyController = TextEditingController();
  bool _showApiKey = false;
  String _aiCounty = '';
  String _aiDistrict = '';
  final _videoYoutubeUrlController = TextEditingController();
  final _videoSourceUrlController = TextEditingController();
  final _videoSourceNameController = TextEditingController();
  final List<({Uint8List bytes, String mimeType, String name})> _screenshots =
      [];

  final _storage = StorageService();
  final _urlVideoService = UrlVideoImportService();
  final _imagePicker = ImagePicker();

  bool _collecting = false;
  int? _fixingIndex;
  String? _message;
  List<WebImportCandidate> _candidates = [];
  final Set<int> _checked = {};
  final Set<int> _fixedIndexes = {};

  // 候選清單篩選
  String _candidateCategory = '全部';
  String _candidateSourceType = '全部來源';
  String _candidateDistrict = '全部地區';
  String _candidateKeyword = '';

  final _geocoding = GeocodingService();

  bool get _hasApiKey => _apiKeyController.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _storage.loadGeminiApiKey().then((key) {
      if (mounted && key.isNotEmpty) {
        setState(() => _apiKeyController.text = key);
      }
    });
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _creatorController.dispose();
    _keywordController.dispose();
    _urlController.dispose();
    _videoYoutubeUrlController.dispose();
    _videoSourceUrlController.dispose();
    _videoSourceNameController.dispose();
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

  ({String county, String district}) _splitCountyDistrict(String region) {
    final normalized = region.trim().replaceAll('臺', '台');
    for (final county in kTaiwanRegions.keys) {
      final normCounty = county.replaceAll('臺', '台');
      if (normalized.startsWith(normCounty)) {
        final rest = normalized.substring(normCounty.length).trim();
        return (county: county, district: rest);
      }
    }
    final m = RegExp(
      r'^([\u4e00-\u9fff]{2,3}[縣市])([\u4e00-\u9fff]{1,4}[區鄉鎮市])?',
    ).firstMatch(normalized);
    if (m != null) {
      return (county: m.group(1) ?? '', district: m.group(2) ?? '');
    }
    return (county: '', district: '');
  }

  void _setCollectedCandidates(
    List<WebImportCandidate> candidates, {
    String? note,
  }) {
    setState(() {
      _candidates = candidates;
      _fixedIndexes.clear();
      _candidateCategory = '全部';
      _candidateSourceType = '全部來源';
      _candidateDistrict = '全部地區';
      _candidateKeyword = '';
      _checked
        ..clear()
        ..addAll(List.generate(candidates.length, (i) => i));
      _message = candidates.isEmpty
          ? '沒有收集到符合條件的店家，換個條件或來源再試試。'
          : '收集到 ${candidates.length} 間候選，勾選後加入收藏。'
              '${note == null || note.isEmpty ? '' : '\n$note'}';
    });
  }

  /// 依候選店家的地址（或店名＋地區）開啟 Google 地圖修正店名、地址、座標、電話與營業時間。
  Future<void> _fixCandidateFromGoogleMaps(int index) async {
    if (index < 0 || index >= _candidates.length) return;
    final candidate = _candidates[index];
    final hasAddress = candidate.address.trim().isNotEmpty;
    final query = hasAddress
        ? candidate.address.trim()
        : '${candidate.region} ${candidate.name}'.trim();
    if (query.isEmpty) return;

    setState(() => _fixingIndex = index);
    try {
      final outcome = await MapsWebViewImporter.lookupByAddress(
        context,
        address: query,
        isAddressQuery: hasAddress,
      );
      if (!mounted) return;
      if (outcome.cancelled) return;

      final result = outcome.result;
      if (result == null || !result.hasAnyInfo) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未從 Google 地圖取得可修正的店家資料')),
        );
        return;
      }

      final splitRegion = _splitCountyDistrict(result.region);
      final updatedCounty =
          splitRegion.county.isNotEmpty ? splitRegion.county : candidate.county;
      final updatedDistrict = splitRegion.district.isNotEmpty
          ? splitRegion.district
          : candidate.district;
      final hasCoords = hasValidCoordinates(result.latitude, result.longitude);

      setState(() {
        _candidates[index] = WebImportCandidate(
          name: result.name.isNotEmpty ? result.name : candidate.name,
          category: candidate.category,
          county: updatedCounty,
          district: updatedDistrict,
          address:
              result.address.isNotEmpty ? result.address : candidate.address,
          phone: result.phone.isNotEmpty ? result.phone : candidate.phone,
          hours: result.hours.isNotEmpty ? result.hours : candidate.hours,
          notes: candidate.notes,
          sourceType: candidate.sourceType,
          sourceName: candidate.sourceName,
          sourceUrl: candidate.sourceUrl,
          latitude: hasCoords ? result.latitude : candidate.latitude,
          longitude: hasCoords ? result.longitude : candidate.longitude,
          coordinateLookupAt:
              hasCoords ? DateTime.now() : candidate.coordinateLookupAt,
        );
        _fixedIndexes.add(index);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已從 Google 地圖更新「${_candidates[index].name}」'),
        ),
      );
    } finally {
      if (mounted) setState(() => _fixingIndex = null);
    }
  }

  /// 模式 1：關鍵字／網紅公開搜尋收集
  Future<void> _collectByKeyword() async {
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
      _message = _hasApiKey
          ? 'AI 模式搜尋中，約需 30 秒到 2 分鐘，請不要關閉 App…'
          : '免申請模式搜尋中，約需 10 到 60 秒，請不要關閉 App…';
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
      _setCollectedCandidates(
        candidates,
        note: [
          if (candidates.isNotEmpty)
            '若店名顯示成文章標題，可按卡片上的「依地址從 Google 地圖修正」再加入收藏。',
          if (widget.service.lastCollectNote != null)
            widget.service.lastCollectNote!,
        ].join('\n'),
      );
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

  /// 模式 2（簡化網址匯入）與 進階搜尋內的 YouTube 看畫面共用
  Future<void> _collectFromUrl({
    required String rawInput,
    bool useWebViewReader = false,
    bool analyzeYouTubeVideo = false,
    String countyHint = '',
  }) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      setState(() => _message = '請先貼上要匯入的網址。');
      return;
    }
    final extractedUrl = UrlVideoImportService.extractFirstUrl(trimmed);
    if (extractedUrl == null) {
      setState(() => _message = '找不到有效網址，請貼上 http:// 或 https:// 開頭的連結。');
      return;
    }

    String? preloadedText;
    String? preloadedTitle;
    List<String> preloadedLinks = const [];

    if (useWebViewReader) {
      if (!WebPageReaderDialog.isSupported) {
        setState(() => _message = '目前裝置不支援內建瀏覽器，將直接嘗試讀取網址。');
      } else {
        final snapshot =
            await WebPageReaderDialog.read(context, url: extractedUrl);
        if (!mounted) return;
        if (snapshot == null) return;
        preloadedText = snapshot.text;
        preloadedTitle = snapshot.title;
        preloadedLinks = snapshot.mapsLinks;
      }
    }

    setState(() {
      _collecting = true;
      _message = '正在解析網址內容…';
    });
    try {
      await _storage.saveGeminiApiKey(_apiKeyController.text);
      final outcome = await _urlVideoService.importFromUrl(
        rawInput: trimmed,
        apiKey: _apiKeyController.text,
        countyHint: countyHint,
        analyzeYouTubeVideo: analyzeYouTubeVideo && _hasApiKey,
        preloadedText: preloadedText,
        preloadedTitle: preloadedTitle,
        preloadedMapsLinks: preloadedLinks,
        onProgress: (m) {
          if (mounted) setState(() => _message = m);
        },
      );
      if (!mounted) return;
      _setCollectedCandidates(outcome.candidates, note: outcome.note);
    } on UrlVideoImportException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (e) {
      if (mounted) setState(() => _message = '網址匯入失敗：$e');
    } finally {
      if (mounted) setState(() => _collecting = false);
    }
  }

  Future<void> _pasteIntoController(TextEditingController controller) async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = clip?.text?.trim() ?? '';
    if (text.isEmpty) {
      setState(() => _message = '剪貼簿裡沒有文字。');
      return;
    }
    setState(() => controller.text = text);
  }

  /// 進階搜尋：挑選影片畫面截圖（最多 8 張）
  Future<void> _pickVideoScreenshots() async {
    try {
      final picked = await _imagePicker.pickMultiImage(
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (picked.isEmpty || !mounted) return;
      final remaining =
          UrlVideoImportService.maxScreenshots - _screenshots.length;
      if (remaining <= 0) {
        setState(
          () => _message =
              '單次最多選擇 ${UrlVideoImportService.maxScreenshots} 張截圖，請先移除部分圖片。',
        );
        return;
      }
      final added = <({Uint8List bytes, String mimeType, String name})>[];
      for (final file in picked.take(remaining)) {
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;
        added.add((
          bytes: bytes,
          mimeType: _guessImageMime(file.name),
          name: file.name,
        ));
      }
      if (!mounted) return;
      setState(() {
        _screenshots.addAll(added);
        _message = '已加入 ${added.length} 張截圖（目前共 ${_screenshots.length} 張），'
            '按「從截圖辨識店名」開始分析。';
      });
    } catch (e) {
      if (mounted) setState(() => _message = '選擇截圖失敗：$e');
    }
  }

  Future<void> _analyzeScreenshots() async {
    if (_screenshots.isEmpty) {
      setState(() => _message = '請先挑選至少 1 張影片畫面截圖。');
      return;
    }
    setState(() {
      _collecting = true;
      _message = 'AI 正在辨識影片畫面中的招牌與字幕…';
    });
    try {
      await _storage.saveGeminiApiKey(_apiKeyController.text);
      final outcome = await _urlVideoService.importFromVideoScreenshots(
        frames: _screenshots
            .map((e) => (bytes: e.bytes, mimeType: e.mimeType))
            .toList(),
        apiKey: _apiKeyController.text,
        countyHint: '$_aiCounty$_aiDistrict',
        sourceUrl: _videoSourceUrlController.text.trim(),
        sourceName: _videoSourceNameController.text.trim(),
        onProgress: (m) {
          if (mounted) setState(() => _message = m);
        },
      );
      if (!mounted) return;
      _setCollectedCandidates(outcome.candidates, note: outcome.note);
    } on UrlVideoImportException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (e) {
      if (mounted) setState(() => _message = '影片截圖辨識失敗：$e');
    } finally {
      if (mounted) setState(() => _collecting = false);
    }
  }

  /// 進階搜尋：挑選手機短影片檔（15MB 內）掃描畫面
  Future<void> _pickAndAnalyzeVideoFile() async {
    try {
      final picked = await _imagePicker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 2),
      );
      if (picked == null || !mounted) return;

      final length = await picked.length();
      if (length > UrlVideoImportService.maxVideoBytes) {
        final mb = (length / (1024 * 1024)).toStringAsFixed(1);
        setState(
          () => _message = '這支影片有 ${mb}MB，超過單次上限（15MB）。'
              '建議改用上方「選擇影片截圖（可多張）」，或把影片裁短成 1 分鐘內短片再試。',
        );
        return;
      }

      setState(() {
        _collecting = true;
        _message = '正在讀取短影片（${(length / (1024 * 1024)).toStringAsFixed(1)}MB）…';
      });
      await _storage.saveGeminiApiKey(_apiKeyController.text);
      final bytes = await picked.readAsBytes();
      final outcome = await _urlVideoService.importFromVideoFile(
        bytes: bytes,
        mimeType: _guessVideoMime(picked.name),
        apiKey: _apiKeyController.text,
        countyHint: '$_aiCounty$_aiDistrict',
        sourceUrl: _videoSourceUrlController.text.trim(),
        sourceName: _videoSourceNameController.text.trim(),
        onProgress: (m) {
          if (mounted) setState(() => _message = m);
        },
      );
      if (!mounted) return;
      _setCollectedCandidates(outcome.candidates, note: outcome.note);
    } on UrlVideoImportException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (e) {
      if (mounted) setState(() => _message = '影片畫面辨識失敗：$e');
    } finally {
      if (mounted) setState(() => _collecting = false);
    }
  }

  static String _guessImageMime(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  static String _guessVideoMime(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    return 'video/mp4';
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

  Widget _buildKeywordModeForm(List<String> districts) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('免申請就能用：選縣市地區或指定網紅／網站，直接收集公開介紹。'),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                value: _county,
                decoration: const InputDecoration(
                  labelText: '縣市',
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem(value: '', child: Text('不限縣市')),
                  for (final county in kTaiwanRegions.keys)
                    DropdownMenuItem(value: county, child: Text(county)),
                ],
                onChanged: (value) => setState(() {
                  _county = value ?? '';
                  _district = '';
                }),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<String>(
                value: districts.contains(_district) ? _district : '',
                decoration: const InputDecoration(
                  labelText: '鄉鎮市區',
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem(value: '', child: Text('不限地區')),
                  for (final d in districts)
                    DropdownMenuItem(value: d, child: Text(d)),
                ],
                onChanged: districts.isEmpty
                    ? null
                    : (value) => setState(() => _district = value ?? ''),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          value: _category,
          decoration: const InputDecoration(
            labelText: '分類',
            isDense: true,
          ),
          items: [
            const DropdownMenuItem(value: '', child: Text('全部分類')),
            for (final c in kCategories)
              DropdownMenuItem(value: c, child: Text(c)),
          ],
          onChanged: (value) => setState(() => _category = value ?? ''),
        ),
        const SizedBox(height: 10),
        const Text('來源類型（可複選，FB／IG 通常比較久）'),
        Wrap(
          spacing: 6,
          children: [
            for (final type in kWebSourceTypes)
              FilterChip(
                visualDensity: VisualDensity.compact,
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
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _creatorController,
                decoration: const InputDecoration(
                  labelText: '指定網紅／網站／YouTuber 名稱',
                  hintText: '可手動填，或點右側從名單選',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: OutlinedButton.icon(
                onPressed: _pickSourceFromDirectory,
                icon: const Icon(Icons.list_alt_outlined, size: 18),
                label: const Text('從名單選'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _keywordController,
                decoration: const InputDecoration(
                  labelText: '主題關鍵字',
                  hintText: '例如：拉麵、夜市',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<int>(
                value: _count,
                decoration: const InputDecoration(
                  labelText: '數量',
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 5, child: Text('5 間')),
                  DropdownMenuItem(value: 10, child: Text('10 間')),
                  DropdownMenuItem(value: 20, child: Text('20 間')),
                ],
                onChanged: (value) => setState(() => _count = value ?? 5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _collecting ? null : _collectByKeyword,
          icon: _collecting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.travel_explore_outlined),
          label: Text(_collecting ? '收集中…' : '開始收集'),
        ),
      ],
    );
  }

  /// 簡化版網址匯入：只留一個網址輸入框與兩個清楚按鈕，乾淨不雜亂。
  Widget _buildSimpleUrlModeForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('貼上部落格食記、懶人包、Google 地圖或 YouTube 網址即可收集店家。'),
        const SizedBox(height: 12),
        TextField(
          controller: _urlController,
          decoration: InputDecoration(
            labelText: '網址',
            hintText: '貼上 https://... 連結',
            suffixIcon: IconButton(
              icon: const Icon(Icons.content_paste_outlined),
              tooltip: '貼上網址',
              onPressed: () => _pasteIntoController(_urlController),
            ),
          ),
          keyboardType: TextInputType.url,
          minLines: 1,
          maxLines: 3,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _collecting
                  ? null
                  : () => _collectFromUrl(
                        rawInput: _urlController.text,
                        analyzeYouTubeVideo: false,
                      ),
              icon: _collecting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.link_outlined),
              label: Text(_collecting ? '解析中…' : '開始匯入'),
            ),
            if (WebPageReaderDialog.isSupported)
              OutlinedButton.icon(
                onPressed: _collecting
                    ? null
                    : () => _collectFromUrl(
                          rawInput: _urlController.text,
                          useWebViewReader: true,
                          analyzeYouTubeVideo: false,
                        ),
                icon: const Icon(Icons.open_in_browser_outlined, size: 18),
                label: const Text('瀏覽器讀取'),
              ),
          ],
        ),
      ],
    );
  }

  /// 進階搜尋（集中所有需 Gemini API Key 的功能：AI 精準整理、影片畫面收集）。
  /// 預設完全收合，讓不使用 AI 的使用者畫面保持乾淨單純。
  Widget _buildAdvancedAiCard() {
    final theme = Theme.of(context);
    final aiDistricts = _aiCounty.isEmpty
        ? const <String>[]
        : (kTaiwanRegions[_aiCounty] ?? const <String>[]);

    return Card(
      child: ExpansionTile(
        initiallyExpanded: false,
        leading: const Icon(Icons.auto_awesome_outlined),
        title: Row(
          children: [
            const Expanded(child: Text('進階搜尋（AI 功能）')),
            if (_hasApiKey)
              const Chip(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                label: Text('已設定 Key', style: TextStyle(fontSize: 11)),
              ),
          ],
        ),
        subtitle: const Text('需填 Gemini API Key：AI 精準整理文章、從影片畫面收集店名'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _apiKeyController,
            obscureText: !_showApiKey,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Gemini API key',
              hintText: '貼上 Google AI Studio 免費申請的 key',
              helperText:
                  'key 只存在這支手機。填好後「關鍵字／網址匯入」也會自動升級為 AI 精準整理，並解鎖下方影片畫面收集。',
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
            onChanged: (value) {
              _storage.saveGeminiApiKey(value);
              setState(() {});
            },
          ),
          const Divider(height: 24),
          Text(
            '影片畫面收集（辨識招牌與字幕店名）',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _aiCounty,
                  decoration: const InputDecoration(
                    labelText: '影片地區提示（選填）',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('不限縣市')),
                    for (final c in kTaiwanRegions.keys)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: (value) => setState(() {
                    _aiCounty = value ?? '';
                    _aiDistrict = '';
                  }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: aiDistricts.contains(_aiDistrict) ? _aiDistrict : '',
                  decoration: const InputDecoration(
                    labelText: '鄉鎮市區',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('不限地區')),
                    for (final d in aiDistricts)
                      DropdownMenuItem(value: d, child: Text(d)),
                  ],
                  onChanged: aiDistricts.isEmpty
                      ? null
                      : (value) => setState(() => _aiDistrict = value ?? ''),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 1. YouTube 連結看畫面
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _videoYoutubeUrlController,
                  decoration: InputDecoration(
                    labelText: '1. YouTube 影片網址（看畫面收集）',
                    hintText: 'https://youtu.be/...',
                    isDense: true,
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.content_paste_outlined, size: 18),
                      tooltip: '貼上網址',
                      onPressed: () =>
                          _pasteIntoController(_videoYoutubeUrlController),
                    ),
                  ),
                  keyboardType: TextInputType.url,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: FilledButton.tonal(
                  onPressed: _collecting
                      ? null
                      : () => _collectFromUrl(
                            rawInput: _videoYoutubeUrlController.text,
                            analyzeYouTubeVideo: true,
                            countyHint: '$_aiCounty$_aiDistrict',
                          ),
                  child: const Text('看畫面'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 2. 影片畫面截圖（支援 IG / TikTok / FB / YT）
          Text(
            '2. 影片截圖辨識（IG／TikTok／FB／YT 皆適用，最多 ${UrlVideoImportService.maxScreenshots} 張）',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _collecting ? null : _pickVideoScreenshots,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                label: Text(
                  _screenshots.isEmpty
                      ? '選擇影片截圖'
                      : '加選截圖（${_screenshots.length}/${UrlVideoImportService.maxScreenshots}）',
                ),
              ),
              if (_screenshots.isNotEmpty) ...[
                FilledButton.icon(
                  onPressed: _collecting ? null : _analyzeScreenshots,
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: Text('辨識 ${_screenshots.length} 張畫面'),
                ),
                TextButton(
                  onPressed: _collecting
                      ? null
                      : () => setState(() => _screenshots.clear()),
                  child: const Text('清空'),
                ),
              ],
            ],
          ),
          if (_screenshots.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 76,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _screenshots.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, idx) {
                  final item = _screenshots[idx];
                  return Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          item.bytes,
                          width: 76,
                          height: 76,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        right: 2,
                        top: 2,
                        child: InkWell(
                          onTap: _collecting
                              ? null
                              : () =>
                                  setState(() => _screenshots.removeAt(idx)),
                          child: Container(
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              shape: BoxShape.circle,
                            ),
                            padding: const EdgeInsets.all(2),
                            child: const Icon(
                              Icons.close,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 12),
          // 3. 短影片檔掃描
          Text(
            '3. 手機短影片／螢幕錄影掃描（15MB 內）',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: _collecting ? null : _pickAndAnalyzeVideoFile,
            icon: const Icon(Icons.video_file_outlined, size: 18),
            label: const Text('選擇短影片檔掃描店名'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _videoSourceNameController,
                  decoration: const InputDecoration(
                    labelText: '影片創作者（選填）',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _videoSourceUrlController,
                  decoration: const InputDecoration(
                    labelText: '原影片連結（選填）',
                    isDense: true,
                  ),
                  keyboardType: TextInputType.url,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        avatar: const Icon(Icons.search, size: 18),
                        label: const Text('關鍵字收集'),
                        selected: _mode == _WebImportMode.keyword,
                        onSelected: (_) =>
                            setState(() => _mode = _WebImportMode.keyword),
                      ),
                      ChoiceChip(
                        avatar: const Icon(Icons.link, size: 18),
                        label: const Text('網址匯入'),
                        selected: _mode == _WebImportMode.url,
                        onSelected: (_) =>
                            setState(() => _mode = _WebImportMode.url),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_mode == _WebImportMode.keyword)
                    _buildKeywordModeForm(districts)
                  else
                    _buildSimpleUrlModeForm(),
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
          const SizedBox(height: 10),
          _buildAdvancedAiCard(),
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
                      style: theme.textTheme.titleMedium,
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
                            decoration: const InputDecoration(
                              labelText: '來源類型',
                              isDense: true,
                            ),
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
                            decoration: const InputDecoration(
                              labelText: '鄉鎮市區',
                              isDense: true,
                            ),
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
                        isDense: true,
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
              _buildCandidateCard(context, i),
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

  Widget _buildCandidateCard(BuildContext context, int i) {
    final c = _candidates[i];
    final theme = Theme.of(context);
    final address = c.address.trim();
    final sourceUrl = c.sourceUrl.trim();
    final isFixing = _fixingIndex == i;
    final isFixed = _fixedIndexes.contains(i);

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            value: _checked.contains(i),
            onChanged: (checked) => setState(() {
              if (checked == true) {
                _checked.add(i);
              } else {
                _checked.remove(i);
              }
            }),
            title: Row(
              children: [
                Expanded(child: Text(c.name)),
                if (isFixed) ...[
                  const SizedBox(width: 6),
                  const Chip(
                    label: Text('已修正', style: TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                  ),
                ],
              ],
            ),
            subtitle: Text(
              [
                '${c.category}${c.region.isNotEmpty ? '・${c.region}' : ''}',
                if (c.phone.isNotEmpty) '電話：${c.phone}',
                if (c.notes.isNotEmpty) '備註：${c.notes}',
                if (c.hasCoordinates)
                  '座標：${c.latitude!.toStringAsFixed(6)}, '
                      '${c.longitude!.toStringAsFixed(6)}'
                else if (address.isNotEmpty)
                  '尚無座標，可按下方 Google 地圖修正，或加入時依地址補'
                else
                  '尚無地址與座標，建議按下方「從 Google 地圖搜尋補齊」',
                if (c.sourceLabel.isNotEmpty) '收集來源：${c.sourceLabel}',
              ].join('\n'),
            ),
            isThreeLine: true,
          ),
          if (c.hours.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: CollapsibleHoursRow(hours: c.hours),
            ),
          if (address.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => showAddressActions(context, address),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.place_outlined,
                              size: 18,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                address,
                                style: TextStyle(
                                  color: theme.colorScheme.primary,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    tooltip: '一點複製地址',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => copyAddressToClipboard(context, address),
                  ),
                  IconButton(
                    icon: const Icon(Icons.location_searching, size: 18),
                    tooltip: '直接開啟 Google Maps 找到位置',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => openAddressInGoogleMaps(context, address),
                  ),
                ],
              ),
            ),
          if (sourceUrl.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => showSourceUrlActions(context, sourceUrl),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Icon(
                        Icons.link,
                        size: 16,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '來源連結：$sourceUrl',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.primary,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _collecting || _fixingIndex != null
                      ? null
                      : () => _fixCandidateFromGoogleMaps(i),
                  icon: isFixing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.manage_search_outlined, size: 18),
                  label: Text(
                    isFixing
                        ? '修正中…'
                        : (address.isNotEmpty
                            ? '依地址從 Google 地圖修正'
                            : '從 Google 地圖搜尋補齊'),
                  ),
                ),
              ],
            ),
          ),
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
