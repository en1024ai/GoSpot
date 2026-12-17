import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../data/taiwan_regions.dart';
import '../models/place.dart';
import '../models/web_import.dart';
import '../utils/coordinates.dart';
import 'maps_import_service.dart';

class UrlVideoImportOutcome {
  const UrlVideoImportOutcome({
    required this.candidates,
    required this.note,
  });

  final List<WebImportCandidate> candidates;
  final String note;
}

class UrlVideoImportException implements Exception {
  const UrlVideoImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 網址匯入與「從影片畫面收集店名」服務。
///
/// 支援四種來源：
/// 1. 一般部落格／新聞／社群網址：支援免 Key 規則解析（JSON-LD、台灣地址區塊、內嵌 Google 地圖連結），
///    有填 Gemini API Key 時自動升級為 AI 讀全文整理所有店家。
/// 2. YouTube 影片網址：
///    - 有填 Gemini API Key 且開啟「分析影片畫面」時，直接請 Gemini 觀看影片畫面（招牌、字幕、字卡、語音）一次整理所有店名！
///    - 免 Key 模式會讀取影片標題、頻道、完整資訊欄與時間軸章節抽出店家與地址。
/// 3. 影片畫面截圖（支援 YouTube、IG Reels、TikTok、FB 短影片，1～8 張）：
///    透過 Gemini Vision 辨識畫面中的招牌文字、字幕、菜單與地址。
/// 4. 手機短影片檔（螢幕錄影或下載的短片，15MB 內）：
///    透過 Gemini 多模態影片理解直接從影片畫面與語音抽出所有店名。
class UrlVideoImportService {
  UrlVideoImportService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  static const int maxVideoBytes = 15 * 1024 * 1024; // 15 MB
  static const int maxScreenshots = 8;

  static const _webHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
    'Accept':
        'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8',
  };

  static const List<String> _geminiModels = [
    'gemini-2.5-flash',
    'gemini-2.5-flash-lite',
    'gemini-2.0-flash',
  ];

  static const String _twCountiesPattern =
      r'(?:台北市|臺北市|新北市|桃園市|台中市|臺中市|台南市|臺南市|高雄市|'
      r'基隆市|新竹市|嘉義市|新竹縣|苗栗縣|彰化縣|南投縣|雲林縣|嘉義縣|'
      r'屏東縣|宜蘭縣|花蓮縣|台東縣|臺東縣|澎湖縣|金門縣|連江縣)';

  static final RegExp _twAddrPattern = RegExp(
    r'(?:(?:\d{3,6})[ \t]*)?'
    r'(?:(?:台灣|臺灣)[ \t]*)?'
    '$_twCountiesPattern'
    r'[ \t]*(?:[\u4e00-\u9fff]{1,4}[區鄉鎮市])?'
    r'[ \t]*(?:[\u4e00-\u9fff]{1,4}[里村](?:\d+鄰)?)?'
    r'[^\n\r,，;；·・|()（）<>]{1,40}?'
    r'[0-9０-９]+(?:(?:之|-|－)[0-9０-９]+)?號'
    r'(?:(?:之|-|－)[0-9０-９]+(?![樓Ff]))?'
    r'(?:[ \t]*(?:(?:地下)?(?:[BＢ]?[0-9０-９]+|[一二三四五六七八九十]+)(?:樓|F|f)|[BＢ][0-9０-９]+))?',
  );

  static final RegExp _twPhonePattern = RegExp(
    r'(?:\+?886[- ]?\d{1,2}[- ]?\d{3,4}[- ]?\d{3,4}|09\d{2}[- ]?\d{3}[- ]?\d{3}|0[2-8][- ]?\d{3,4}[- ]?\d{4}|0[3-8]\d[- ]?\d{3}[- ]?\d{3,4})',
  );

  /// 從輸入文字抽出第一條 http/https 網址。
  static String? extractFirstUrl(String text) {
    final m = RegExp(r'https?://[^\s]+').firstMatch(text.trim());
    if (m == null) return null;
    return m.group(0)!.replaceAll(RegExp(r'[)\]」』。.,，]+$'), '');
  }

  /// 判斷並抽出 YouTube 影片 ID（支援 watch?v=、youtu.be、shorts、live、embed）。
  static String? extractYouTubeVideoId(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    if (host == 'youtu.be' || host == 'www.youtu.be') {
      if (uri.pathSegments.isNotEmpty) {
        return _cleanYoutubeId(uri.pathSegments.first);
      }
      return null;
    }
    if (host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtube-nocookie.com') {
      final v = uri.queryParameters['v'];
      if (v != null && v.isNotEmpty) return _cleanYoutubeId(v);
      final segs = uri.pathSegments;
      if (segs.length >= 2 &&
          (segs[0] == 'shorts' ||
              segs[0] == 'embed' ||
              segs[0] == 'live' ||
              segs[0] == 'v')) {
        return _cleanYoutubeId(segs[1]);
      }
    }
    return null;
  }

  static String? _cleanYoutubeId(String raw) {
    final m = RegExp(r'^([A-Za-z0-9_-]{11})').firstMatch(raw.trim());
    return m?.group(1);
  }

  static String detectSourceType(String url) {
    final uri = Uri.tryParse(url.trim());
    final host = uri?.host.toLowerCase() ?? '';
    if (host.contains('youtube.com') || host.contains('youtu.be')) {
      return 'YouTube';
    }
    if (host.contains('instagram.com')) return 'Instagram';
    if (host.contains('facebook.com') || host.contains('fb.com') || host.contains('fb.watch')) {
      return 'Facebook';
    }
    return '網頁/部落格';
  }

  /// 從單一網址（部落格、食記、社群或 YouTube 影片）匯入所有介紹到的店家。
  Future<UrlVideoImportOutcome> importFromUrl({
    required String rawInput,
    String apiKey = '',
    String countyHint = '',
    bool analyzeYouTubeVideo = true,
    String? preloadedText,
    String? preloadedTitle,
    List<String> preloadedMapsLinks = const [],
    void Function(String message)? onProgress,
  }) async {
    final url = extractFirstUrl(rawInput);
    if (url == null) {
      throw const UrlVideoImportException(
        '找不到有效的網址，請貼上 http:// 或 https:// 開頭的文章、貼文或 YouTube 影片連結。',
      );
    }

    // 若貼上的是 Google 地圖連結，直接交給 MapsImportService 解析單店
    if (MapsImportService.isGoogleMapsUrl(url)) {
      onProgress?.call('偵測到 Google 地圖連結，正在解析地點資訊…');
      final r = await MapsImportService(client: _client).importFromText(rawInput);
      final split = _splitRegion(r.region.isNotEmpty ? r.region : countyHint);
      return UrlVideoImportOutcome(
        candidates: [
          WebImportCandidate(
            name: r.name.isNotEmpty ? r.name : '未命名地點',
            category: '美食',
            county: split.county,
            district: split.district,
            address: r.address,
            phone: r.phone,
            hours: r.hours,
            sourceType: '網頁/部落格',
            sourceName: 'Google 地圖',
            sourceUrl: url,
            latitude: r.latitude,
            longitude: r.longitude,
          ),
        ],
        note: '已直接解析 Google 地圖連結。',
      );
    }

    final cleanKey = apiKey.trim();
    final sourceType = detectSourceType(url);
    final ytId = extractYouTubeVideoId(url);

    // 情境 A：YouTube 影片連結
    if (ytId != null) {
      return _importFromYouTubeUrl(
        originalUrl: url,
        videoId: ytId,
        apiKey: cleanKey,
        countyHint: countyHint,
        analyzeVideoFrames: analyzeYouTubeVideo,
        preloadedText: preloadedText,
        preloadedTitle: preloadedTitle,
        preloadedMapsLinks: preloadedMapsLinks,
        onProgress: onProgress,
      );
    }

    // 情境 B：一般網頁／部落格／IG／FB 連結
    String html = '';
    String title = preloadedTitle?.trim() ?? '';
    String bodyText = preloadedText?.trim() ?? '';
    var siteName = Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? '';
    final mapsLinks = <String>[...preloadedMapsLinks];
    final jsonLdCandidates = <WebImportCandidate>[];

    if (bodyText.isEmpty) {
      onProgress?.call('正在讀取網頁內容…');
      html = await _fetchHtml(url);
      if (html.isEmpty) {
        throw const UrlVideoImportException(
          '無法直接讀取這個網址（網站可能擋爬蟲或需要 JavaScript 載入）。'
          '請改按「用內建瀏覽器讀取」，載入完成後再擷取！',
        );
      }
      title = _extractHtmlTitle(html);
      final ogSite = _extractMeta(html, 'property', 'og:site_name');
      if (ogSite != null && ogSite.isNotEmpty) siteName = ogSite;
      jsonLdCandidates.addAll(
        _extractJsonLdCandidates(
          html,
          sourceType: sourceType,
          sourceName: siteName,
          sourceUrl: url,
        ),
      );
      mapsLinks.addAll(_extractMapsLinksFromText(html));
      bodyText = _htmlToReadableText(html);
    }

    // 有填 Gemini API Key：用 AI 讀整篇網頁正文整理所有店家
    if (cleanKey.isNotEmpty && bodyText.length >= 30) {
      onProgress?.call('AI 正在閱讀網頁內容並整理所有店家…');
      try {
        final aiCandidates = await _extractWithGeminiText(
          apiKey: cleanKey,
          sourceType: sourceType,
          sourceName: siteName,
          sourceUrl: url,
          title: title,
          contentText: bodyText,
          countyHint: countyHint,
        );
        if (aiCandidates.isNotEmpty) {
          final merged = _dedupeCandidates([...aiCandidates, ...jsonLdCandidates]);
          return UrlVideoImportOutcome(
            candidates: merged,
            note: '已由 AI 閱讀網頁整理出 ${merged.length} 間候選。'
                '若缺地址或座標，可點「依地址／店名從 Google 地圖修正」。',
          );
        }
      } on UrlVideoImportException {
        rethrow;
      } catch (_) {
        // AI 失敗時往下退回免 Key 規則解析
      }
    }

    // 免 Key 規則解析：JSON-LD + 內嵌 Google 地圖連結 + 台灣地址區塊
    onProgress?.call('正在分析網頁中的店名、地址與地圖連結…');
    final ruleCandidates = _extractCandidatesByRules(
      title: title,
      bodyText: bodyText,
      mapsLinks: mapsLinks,
      sourceType: sourceType,
      sourceName: siteName,
      sourceUrl: url,
      countyHint: countyHint,
    );
    final merged = _dedupeCandidates([...jsonLdCandidates, ...ruleCandidates]);
    if (merged.isEmpty) {
      throw UrlVideoImportException(
        cleanKey.isEmpty
            ? '從這個網址沒有自動抓到明確的店家與地址。'
                '建議：① 改按「用內建瀏覽器讀取」，或 ② 在下方填入免費 Gemini API Key 讓 AI 幫你讀整篇文章！'
            : '這個網頁內沒有辨識到明確的餐廳或景點資訊，若是需要登入的貼文，請改按「用內建瀏覽器讀取」或截圖辨識。',
      );
    }
    return UrlVideoImportOutcome(
      candidates: merged,
      note: cleanKey.isEmpty
          ? '免 Key 模式從網頁解析出 ${merged.length} 間候選（填 Gemini API Key 可讀懂無地址文章並更精準）。'
          : '已從網頁解析出 ${merged.length} 間候選。',
    );
  }

  Future<UrlVideoImportOutcome> _importFromYouTubeUrl({
    required String originalUrl,
    required String videoId,
    required String apiKey,
    required String countyHint,
    required bool analyzeVideoFrames,
    String? preloadedText,
    String? preloadedTitle,
    List<String> preloadedMapsLinks = const [],
    void Function(String message)? onProgress,
  }) async {
    final watchUrl = 'https://www.youtube.com/watch?v=$videoId';

    // 先快速抓取 YouTube oEmbed／頁面資訊（標題、頻道、完整資訊欄）
    onProgress?.call('正在讀取 YouTube 影片標題與資訊欄…');
    final ytMeta = await _fetchYouTubeMetadata(videoId);
    final videoTitle = (preloadedTitle != null && preloadedTitle.trim().isNotEmpty)
        ? preloadedTitle.trim()
        : ytMeta.title;
    final channelName =
        ytMeta.author.isNotEmpty ? ytMeta.author : 'YouTube';
    final combinedDesc = [
      if (ytMeta.description.isNotEmpty) ytMeta.description,
      if (preloadedText != null && preloadedText.trim().isNotEmpty)
        preloadedText.trim(),
    ].join('\n\n');

    // 1. 有填 Gemini Key 且勾選分析影片畫面 → 直接讓 Gemini 看影片畫面＋聽語音！
    if (apiKey.isNotEmpty && analyzeVideoFrames) {
      onProgress?.call(
        'AI 正在觀看 YouTube 影片畫面（招牌、字幕、字卡）並收集店名，約需 15～60 秒…',
      );
      try {
        final prompt = _buildVideoPrompt(
          countyHint: countyHint,
          extraContext: [
            if (videoTitle.isNotEmpty) '影片標題：$videoTitle',
            if (channelName.isNotEmpty) '頻道名稱：$channelName',
            if (combinedDesc.isNotEmpty)
              '影片資訊欄補充：\n${combinedDesc.substring(0, combinedDesc.length > 4000 ? 4000 : combinedDesc.length)}',
          ].join('\n'),
        );
        final aiVideoCandidates = await _callGeminiJson(
          apiKey: apiKey,
          parts: [
            {
              'file_data': {'file_uri': watchUrl},
            },
            {'text': prompt},
          ],
          sourceType: 'YouTube',
          sourceName: channelName,
          sourceUrl: originalUrl,
          countyHint: countyHint,
          timeout: const Duration(seconds: 95),
        );
        if (aiVideoCandidates.isNotEmpty) {
          return UrlVideoImportOutcome(
            candidates: _dedupeCandidates(aiVideoCandidates),
            note: '已由 AI 直接分析影片畫面與語音，收集到 ${aiVideoCandidates.length} 間店名！'
                '若部分店家缺少地址或座標，可點卡片上的「從 Google 地圖修正」一次補齊。',
          );
        }
      } on UrlVideoImportException catch (e) {
        // 若是 API Key 錯誤或額度不足直接回報；若是影片無法直接讀取則自動退回讀資訊欄
        if (e.message.contains('API key') || e.message.contains('額度')) {
          rethrow;
        }
      } catch (_) {
        // 退回資訊欄解析
      }
    }

    // 2. 退回：有 API Key 時用 AI 讀影片標題＋資訊欄＋章節
    if (apiKey.isNotEmpty && (videoTitle.isNotEmpty || combinedDesc.isNotEmpty)) {
      onProgress?.call('改由 AI 解析 YouTube 標題與資訊欄…');
      try {
        final aiTextCandidates = await _extractWithGeminiText(
          apiKey: apiKey,
          sourceType: 'YouTube',
          sourceName: channelName,
          sourceUrl: originalUrl,
          title: videoTitle,
          contentText: combinedDesc.isNotEmpty ? combinedDesc : videoTitle,
          countyHint: countyHint,
        );
        if (aiTextCandidates.isNotEmpty) {
          return UrlVideoImportOutcome(
            candidates: _dedupeCandidates(aiTextCandidates),
            note: '已由 AI 從 YouTube 資訊欄收集 ${aiTextCandidates.length} 間候選。'
                '若店家只出現在影片畫面中，也可截圖後切到「影片畫面收集」辨識！',
          );
        }
      } on UrlVideoImportException {
        rethrow;
      } catch (_) {}
    }

    // 3. 免 Key 模式：解析資訊欄的時間軸章節、台灣地址與 Google Maps 連結
    onProgress?.call('正在從 YouTube 資訊欄與章節擷取店家…');
    final allMapsLinks = <String>[
      ...preloadedMapsLinks,
      ..._extractMapsLinksFromText(combinedDesc),
    ];
    final ruleCandidates = _extractCandidatesByRules(
      title: videoTitle,
      bodyText: combinedDesc,
      mapsLinks: allMapsLinks,
      sourceType: 'YouTube',
      sourceName: channelName,
      sourceUrl: originalUrl,
      countyHint: countyHint,
      isYouTube: true,
    );
    final merged = _dedupeCandidates(ruleCandidates);
    if (merged.isEmpty) {
      throw UrlVideoImportException(
        apiKey.isEmpty
            ? '這支 YouTube 影片的資訊欄沒有寫出地址或章節店名。'
                '若要讓 App 直接看「影片畫面中的招牌與字幕」收集店名，請在下方展開「AI 精準收集」填入免費 Gemini API Key 再試一次！'
            : '這支影片沒有辨識到明確店名，建議將畫面中出現招牌或字幕的瞬間截圖，改用「影片畫面收集」辨識。',
      );
    }
    return UrlVideoImportOutcome(
      candidates: merged,
      note: apiKey.isEmpty
          ? '免 Key 模式從 YouTube 資訊欄／章節抓到 ${merged.length} 間。'
              '若要直接辨識影片畫面裡的招牌與字幕，請在下方填入免費 Gemini API Key。'
          : '已從 YouTube 資訊欄整理出 ${merged.length} 間候選。',
    );
  }

  /// 從 1～8 張影片畫面截圖中辨識招牌、字幕字卡、菜單與地址，收集所有店名。
  Future<UrlVideoImportOutcome> importFromVideoScreenshots({
    required List<({Uint8List bytes, String mimeType})> frames,
    required String apiKey,
    String countyHint = '',
    String sourceUrl = '',
    String sourceName = '',
    void Function(String message)? onProgress,
  }) async {
    if (frames.isEmpty) {
      throw const UrlVideoImportException('請先選擇至少 1 張影片畫面截圖。');
    }
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw const UrlVideoImportException(
        '辨識影片畫面招牌與字幕需要填寫免費的 Gemini API Key。'
        '請在下方展開「AI 精準收集（選填）」，貼上你在 aistudio.google.com 免費申請的 Key 後再試一次！',
      );
    }
    final limited = frames.take(maxScreenshots).toList();
    onProgress?.call('AI 正在辨識 ${limited.length} 張影片畫面中的店名與地址…');

    final parts = <Map<String, dynamic>>[
      for (final f in limited)
        {
          'inline_data': {
            'mime_type': f.mimeType,
            'data': base64Encode(f.bytes),
          },
        },
      {
        'text': _buildVideoPrompt(
          countyHint: countyHint,
          extraContext:
              '這是使用者從美食／旅遊影片中擷取的 ${limited.length} 張畫面截圖，請仔細辨識每張畫面中的招牌、店名、字幕字卡、菜單、地址、電話與特色。',
        ),
      },
    ];

    final sourceType =
        sourceUrl.trim().isNotEmpty ? detectSourceType(sourceUrl) : 'YouTube';
    final candidates = await _callGeminiJson(
      apiKey: cleanKey,
      parts: parts,
      sourceType: sourceType,
      sourceName: sourceName.trim().isNotEmpty ? sourceName.trim() : '影片畫面截圖',
      sourceUrl: sourceUrl.trim(),
      countyHint: countyHint,
      timeout: const Duration(seconds: 75),
    );
    final merged = _dedupeCandidates(candidates);
    if (merged.isEmpty) {
      throw const UrlVideoImportException(
        '在這些影片畫面裡沒有辨識到明確的店名或景點名稱，請確認畫面有拍到招牌或店名字幕。',
      );
    }
    return UrlVideoImportOutcome(
      candidates: merged,
      note: '已從 ${limited.length} 張影片畫面收集到 ${merged.length} 間店名！'
          '若畫面沒拍到地址，按每張卡片的「從 Google 地圖搜尋修正」即可自動補齊地址、電話與座標。',
    );
  }

  /// 從手機相簿挑選的短影片檔（如螢幕錄影、短影音，15MB 內）直接掃描畫面收集店名。
  Future<UrlVideoImportOutcome> importFromVideoFile({
    required Uint8List bytes,
    required String mimeType,
    required String apiKey,
    String countyHint = '',
    String sourceUrl = '',
    String sourceName = '',
    void Function(String message)? onProgress,
  }) async {
    if (bytes.isEmpty) {
      throw const UrlVideoImportException('影片檔案是空的，請重新選擇。');
    }
    if (bytes.length > maxVideoBytes) {
      final mb = (bytes.length / (1024 * 1024)).toStringAsFixed(1);
      throw UrlVideoImportException(
        '這支影片有 ${mb}MB，超過單次直接上傳上限（15MB）。'
        '建議：改用「選擇影片截圖（可多張）」，或先將影片裁切為 1 分鐘內短片再上傳。',
      );
    }
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw const UrlVideoImportException(
        '直接掃描影片畫面需要填寫免費的 Gemini API Key。'
        '請在下方展開「AI 精準收集（選填）」貼上你的 Key 後再試一次！',
      );
    }

    onProgress?.call('正在上傳短影片並請 AI 觀看畫面收集店名，約需 20～60 秒…');
    final parts = <Map<String, dynamic>>[
      {
        'inline_data': {
          'mime_type': mimeType,
          'data': base64Encode(bytes),
        },
      },
      {
        'text': _buildVideoPrompt(
          countyHint: countyHint,
          extraContext:
              '這是一段美食／旅遊短影片或螢幕錄影，請從頭到尾掃描影片畫面中的招牌、店名字幕、菜單與口白，列出所有出現的店家或景點。',
        ),
      },
    ];

    final sourceType =
        sourceUrl.trim().isNotEmpty ? detectSourceType(sourceUrl) : 'YouTube';
    final candidates = await _callGeminiJson(
      apiKey: cleanKey,
      parts: parts,
      sourceType: sourceType,
      sourceName: sourceName.trim().isNotEmpty ? sourceName.trim() : '影片畫面收集',
      sourceUrl: sourceUrl.trim(),
      countyHint: countyHint,
      timeout: const Duration(seconds: 95),
    );
    final merged = _dedupeCandidates(candidates);
    if (merged.isEmpty) {
      throw const UrlVideoImportException(
        '在這段影片畫面裡沒有辨識到明確的店名或景點，請確認畫面有拍到招牌或店名字卡。',
      );
    }
    return UrlVideoImportOutcome(
      candidates: merged,
      note: '已從影片畫面辨識出 ${merged.length} 間店名！'
          '可按每張卡片的「從 Google 地圖搜尋修正」自動補齊完整地址、電話與座標。',
    );
  }

  String _buildVideoPrompt({
    required String countyHint,
    String extraContext = '',
  }) {
    return '''
你是一位台灣美食與旅遊資料整理助手。請仔細觀察畫面中的招牌文字、字幕、字卡、菜單、地址與語音內容，列出所有被介紹或明確出現的餐廳、咖啡店、小吃攤或景點。
${countyHint.trim().isNotEmpty ? '使用者提示地區：$countyHint\n' : ''}${extraContext.trim().isNotEmpty ? '$extraContext\n' : ''}
規則：
1. 只列出有明確店名或景點名的地點，不要列出純地名（如「高雄市」）、純食物名（如「牛肉麵」）、人名或頻道名。
2. 看不到的地址、電話、營業時間就留空字串 ""，絕對不要猜測或捏造。
3. category 只能是「美食」「咖啡」「景點」「其他」四選一。
4. county 用標準台灣縣市名稱（例如 高雄市、台北市、台南市、台中市），district 用鄉鎮市區名稱（例如 鳳山區、大安區），不知道就留空 ""。
5. notes 可簡短寫 15～40 字的推薦必點品項或特色。

請只回傳 JSON 陣列，格式如下（不要加任何多餘解釋）：
[
  {
    "name": "真實店名",
    "category": "美食",
    "county": "高雄市",
    "district": "鳳山區",
    "address": "",
    "phone": "",
    "hours": "",
    "notes": "招牌必點..."
  }
]
''';
  }

  Future<List<WebImportCandidate>> _extractWithGeminiText({
    required String apiKey,
    required String sourceType,
    required String sourceName,
    required String sourceUrl,
    required String title,
    required String contentText,
    required String countyHint,
  }) async {
    final trimmedText = contentText.length > 16000
        ? contentText.substring(0, 16000)
        : contentText;
    final prompt = '''
請從以下網頁／文章內容中，整理出所有明確介紹的台灣餐廳、咖啡店、小吃或景點（若是懶人包請盡量全部列出，最多 25 間）。
${countyHint.trim().isNotEmpty ? '使用者提示地區：$countyHint\n' : ''}${title.isNotEmpty ? '網頁標題：$title\n' : ''}來源網址：$sourceUrl

規則：
1. name 必須是真實店名或景點名，絕不可填入文章標題或宣傳詞。
2. 文章沒寫到的地址、電話、營業時間一律留空 ""，不要編造。
3. category 只能是「美食」「咖啡」「景點」「其他」。
4. county 與 district 填入標準台灣縣市與鄉鎮市區，不確定就留空 ""。
5. notes 簡短摘錄推薦重點（30 字內）。

請只回傳 JSON 陣列：
[
  {
    "name": "店名",
    "category": "美食",
    "county": "",
    "district": "",
    "address": "",
    "phone": "",
    "hours": "",
    "notes": ""
  }
]

以下是文章內容：
$trimmedText
''';

    return _callGeminiJson(
      apiKey: apiKey,
      parts: [
        {'text': prompt},
      ],
      sourceType: sourceType,
      sourceName: sourceName,
      sourceUrl: sourceUrl,
      countyHint: countyHint,
      timeout: const Duration(seconds: 45),
    );
  }

  Future<List<WebImportCandidate>> _callGeminiJson({
    required String apiKey,
    required List<Map<String, dynamic>> parts,
    required String sourceType,
    required String sourceName,
    required String sourceUrl,
    required String countyHint,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    String? lastError;
    for (final model in _geminiModels) {
      final uri = Uri.https(
        'generativelanguage.googleapis.com',
        '/v1beta/models/$model:generateContent',
        {'key': apiKey},
      );
      final body = jsonEncode({
        'contents': [
          {'parts': parts},
        ],
        'generationConfig': {
          'temperature': 0.2,
          'responseMimeType': 'application/json',
        },
      });
      final response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json; charset=utf-8'},
            body: body,
          )
          .timeout(timeout);

      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        final text = _extractGeminiResponseText(decoded);
        return _parseGeminiCandidatesJson(
          text,
          sourceType: sourceType,
          sourceName: sourceName,
          sourceUrl: sourceUrl,
          countyHint: countyHint,
        );
      }

      final errBody = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (response.statusCode == 400 &&
          errBody.toLowerCase().contains('api key')) {
        throw const UrlVideoImportException(
          'Gemini API key 無效，請確認已完整複製你在 Google AI Studio 申請的金鑰。',
        );
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const UrlVideoImportException(
          'Gemini API key 沒有權限或已被停用，請到 Google AI Studio 檢查金鑰狀態。',
        );
      }
      if (response.statusCode == 429) {
        throw const UrlVideoImportException(
          'Gemini API 免費額度已達每分鐘／每日上限，請稍候 1 分鐘再試。',
        );
      }
      if (response.statusCode == 404) {
        lastError = '模型 $model 不可用';
        continue;
      }
      lastError = 'AI 服務回傳錯誤（HTTP ${response.statusCode}）';
      // 若第一個模型因不支援該影片 URI 回 400，直接跳出讓上層退回資訊欄模式
      if (response.statusCode == 400) {
        throw UrlVideoImportException(lastError);
      }
    }
    throw UrlVideoImportException(lastError ?? '無法連線至 Gemini AI 服務，請稍後再試。');
  }

  static String _extractGeminiResponseText(Object? decoded) {
    if (decoded is! Map<String, dynamic>) return '';
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) return '';
    final first = candidates.first;
    if (first is! Map<String, dynamic>) return '';
    final content = first['content'];
    if (content is! Map<String, dynamic>) return '';
    final parts = content['parts'];
    if (parts is! List) return '';
    final buffer = StringBuffer();
    for (final p in parts) {
      if (p is Map<String, dynamic> && p['text'] != null) {
        buffer.writeln(p['text'].toString());
      }
    }
    return buffer.toString().trim();
  }

  List<WebImportCandidate> _parseGeminiCandidatesJson(
    String rawText, {
    required String sourceType,
    required String sourceName,
    required String sourceUrl,
    required String countyHint,
  }) {
    var cleaned = rawText.trim();
    cleaned = cleaned.replaceAll(RegExp(r'^```(?:json)?\s*', multiLine: true), '');
    cleaned = cleaned.replaceAll(RegExp(r'\s*```$', multiLine: true), '');

    Object? decoded;
    try {
      decoded = jsonDecode(cleaned);
    } catch (_) {
      final arrMatch = RegExp(r'\[[\s\S]*\]').firstMatch(cleaned);
      if (arrMatch != null) {
        try {
          decoded = jsonDecode(arrMatch.group(0)!);
        } catch (_) {}
      }
    }

    List<dynamic>? items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map<String, dynamic>) {
      final inner = decoded['places'] ?? decoded['items'] ?? decoded['results'];
      if (inner is List) items = inner;
    }
    if (items == null) return [];

    final results = <WebImportCandidate>[];
    final hintSplit = _splitRegion(countyHint);

    for (final entry in items) {
      if (entry is! Map<String, dynamic>) continue;
      final name = entry['name']?.toString().trim() ?? '';
      if (name.isEmpty || name.length > 60) continue;
      final rawCat = entry['category']?.toString().trim() ?? '美食';
      final category = kCategories.contains(rawCat) ? rawCat : '美食';
      final address = entry['address']?.toString().trim() ?? '';
      var county = _normalizeCounty(entry['county']?.toString().trim() ?? '');
      var district = entry['district']?.toString().trim() ?? '';

      if (county.isEmpty && address.isNotEmpty) {
        final s = _splitRegion(address);
        county = s.county;
        if (district.isEmpty) district = s.district;
      }
      if (county.isEmpty && hintSplit.county.isNotEmpty) {
        county = hintSplit.county;
      }
      if (district.isEmpty &&
          county == hintSplit.county &&
          hintSplit.district.isNotEmpty) {
        district = hintSplit.district;
      }

      double? parseNum(Object? v) =>
          v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
      final lat = parseNum(entry['latitude']);
      final lng = parseNum(entry['longitude']);
      final validCoords = hasValidCoordinates(lat, lng);

      results.add(
        WebImportCandidate(
          name: name,
          category: category,
          county: county,
          district: district,
          address: address,
          phone: entry['phone']?.toString().trim() ?? '',
          hours: entry['hours']?.toString().trim() ?? '',
          notes: entry['notes']?.toString().trim() ?? '',
          sourceType: sourceType,
          sourceName: sourceName,
          sourceUrl: sourceUrl,
          latitude: validCoords ? lat : null,
          longitude: validCoords ? lng : null,
        ),
      );
    }
    return results;
  }

  /// 免 Key 讀取 YouTube 影片標題、頻道名與完整資訊欄。
  Future<({String title, String author, String description})>
      _fetchYouTubeMetadata(String videoId) async {
    var title = '';
    var author = '';
    var description = '';

    // 1. oEmbed（最穩定取得標題與頻道名）
    try {
      final oembedUri = Uri.https('www.youtube.com', '/oembed', {
        'url': 'https://www.youtube.com/watch?v=$videoId',
        'format': 'json',
      });
      final resp = await _client
          .get(oembedUri, headers: _webHeaders)
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        if (data is Map<String, dynamic>) {
          title = data['title']?.toString().trim() ?? '';
          author = data['author_name']?.toString().trim() ?? '';
        }
      }
    } catch (_) {}

    // 2. 抓網頁 HTML 裡的 shortDescription（完整資訊欄與時間軸章節）
    try {
      final html = await _fetchHtml('https://www.youtube.com/watch?v=$videoId');
      if (html.isNotEmpty) {
        final descMatch = RegExp(
          r'"shortDescription":"((?:\\.|[^"\\])*)"',
        ).firstMatch(html);
        if (descMatch != null) {
          try {
            description = jsonDecode('"${descMatch.group(1)!}"').toString();
          } catch (_) {
            description = descMatch
                .group(1)!
                .replaceAll(r'\n', '\n')
                .replaceAll(r'\"', '"');
          }
        }
        if (title.isEmpty) {
          title = _extractMeta(html, 'property', 'og:title') ??
              _extractHtmlTitle(html);
        }
      }
    } catch (_) {}

    return (title: title, author: author, description: description);
  }

  Future<String> _fetchHtml(String url) async {
    try {
      final uri = Uri.parse(url);
      final response = await _client
          .get(uri, headers: _webHeaders)
          .timeout(const Duration(seconds: 18));
      if (response.statusCode == 200) {
        return utf8.decode(response.bodyBytes, allowMalformed: true);
      }
    } catch (_) {}
    return '';
  }

  List<WebImportCandidate> _extractJsonLdCandidates(
    String html, {
    required String sourceType,
    required String sourceName,
    required String sourceUrl,
  }) {
    final results = <WebImportCandidate>[];
    final scripts = RegExp(
      r'<script[^>]+type=["\x27]application/ld\+json["\x27][^>]*>([\s\S]*?)</script>',
      caseSensitive: false,
    ).allMatches(html);

    const placeTypes = {
      'Restaurant',
      'CafeOrCoffeeShop',
      'FoodEstablishment',
      'Bakery',
      'BarOrPub',
      'FastFoodRestaurant',
      'IceCreamShop',
      'LocalBusiness',
      'TouristAttraction',
      'Park',
      'Museum',
    };

    void visit(Object? node) {
      if (node is List) {
        for (final item in node) {
          visit(item);
        }
        return;
      }
      if (node is! Map<String, dynamic>) return;
      final type = node['@type']?.toString() ?? '';
      if (placeTypes.any((t) => type.contains(t))) {
        final name = node['name']?.toString().trim() ?? '';
        if (name.isNotEmpty) {
          var address = '';
          final addrObj = node['address'];
          if (addrObj is String) {
            address = addrObj.trim();
          } else if (addrObj is Map<String, dynamic>) {
            address = [
              addrObj['postalCode'],
              addrObj['addressRegion'],
              addrObj['addressLocality'],
              addrObj['streetAddress'],
            ]
                .where((e) => e != null && e.toString().trim().isNotEmpty)
                .map((e) => e.toString().trim())
                .join('');
          }
          double? lat;
          double? lng;
          final geo = node['geo'];
          if (geo is Map<String, dynamic>) {
            lat = double.tryParse('${geo['latitude']}');
            lng = double.tryParse('${geo['longitude']}');
          }
          final validCoords = hasValidCoordinates(lat, lng);
          final split = _splitRegion(address);
          final cat = type.contains('Cafe')
              ? '咖啡'
              : (type.contains('Tourist') ||
                      type.contains('Park') ||
                      type.contains('Museum'))
                  ? '景點'
                  : '美食';
          results.add(
            WebImportCandidate(
              name: name,
              category: cat,
              county: split.county,
              district: split.district,
              address: address,
              phone: node['telephone']?.toString().trim() ?? '',
              sourceType: sourceType,
              sourceName: sourceName,
              sourceUrl: sourceUrl,
              latitude: validCoords ? lat : null,
              longitude: validCoords ? lng : null,
            ),
          );
        }
      }
      for (final v in node.values) {
        if (v is Map || v is List) visit(v);
      }
    }

    for (final m in scripts) {
      try {
        visit(jsonDecode(m.group(1)!.trim()));
      } catch (_) {}
    }
    return results;
  }

  /// 免 Key 規則解析：從內嵌 Google Maps 連結、YouTube 章節、台灣地址段落擷取候選店家。
  List<WebImportCandidate> _extractCandidatesByRules({
    required String title,
    required String bodyText,
    required List<String> mapsLinks,
    required String sourceType,
    required String sourceName,
    required String sourceUrl,
    required String countyHint,
    bool isYouTube = false,
  }) {
    final results = <WebImportCandidate>[];
    final hintSplit = _splitRegion(countyHint);

    // 1. 解析文章／資訊欄裡內嵌的 Google Maps /place/ 連結（常直接帶店名與座標）
    for (final link in mapsLinks) {
      final uri = Uri.tryParse(link);
      if (uri == null) continue;
      final parsed = MapsImportService.parseMapsUrl(uri, sourceUrl: sourceUrl);
      if (parsed.name.isEmpty && parsed.address.isEmpty) continue;
      final split =
          _splitRegion(parsed.region.isNotEmpty ? parsed.region : countyHint);
      results.add(
        WebImportCandidate(
          name: parsed.name.isNotEmpty ? parsed.name : parsed.address,
          category: _guessCategory(parsed.name),
          county: split.county,
          district: split.district,
          address: parsed.address,
          sourceType: sourceType,
          sourceName: sourceName,
          sourceUrl: sourceUrl,
          latitude: parsed.latitude,
          longitude: parsed.longitude,
        ),
      );
    }

    final lines = bodyText
        .split(RegExp(r'[\n\r]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    // 2. 針對每個含台灣地址的行，往前找最近的店名行、往後找電話與營業時間
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final addrMatch = _twAddrPattern.firstMatch(line);
      if (addrMatch == null) continue;
      final address = addrMatch.group(0)!.trim();
      var name = '';

      // 同行若像「店名：地址」或「店名 830高雄市...」
      final beforeAddr = line.substring(0, addrMatch.start).trim();
      final cleanedBefore = beforeAddr
          .replaceAll(RegExp(r'^(?:地址|門市地址|店家地址|地點|位置)\s*[:：]?\s*'), '')
          .replaceAll(RegExp(r'[\s:：\-–—·・|]+$'), '')
          .trim();
      if (_isPlausibleStoreName(cleanedBefore)) {
        name = cleanedBefore;
      }

      // 往前最多看 4 行找店名
      if (name.isEmpty) {
        for (var j = i - 1; j >= 0 && j >= i - 4; j--) {
          final prev = _cleanCandidateLineName(lines[j]);
          if (_isPlausibleStoreName(prev)) {
            name = prev;
            break;
          }
        }
      }
      if (name.isEmpty) {
        name = _cleanTitleAsName(title);
      }
      if (name.isEmpty) continue;

      // 往後最多看 3 行找電話
      var phone = '';
      for (var j = i; j < lines.length && j <= i + 3; j++) {
        final pm = _twPhonePattern.firstMatch(lines[j]);
        if (pm != null) {
          phone = pm.group(0)!.trim();
          break;
        }
      }

      final split = _splitRegion(address);
      results.add(
        WebImportCandidate(
          name: name,
          category: _guessCategory('$name $line'),
          county: split.county.isNotEmpty ? split.county : hintSplit.county,
          district: split.district,
          address: address,
          phone: phone,
          sourceType: sourceType,
          sourceName: sourceName,
          sourceUrl: sourceUrl,
        ),
      );
    }

    // 3. YouTube 時間軸章節（例如「02:15 某某牛肉麵」），常列滿整支影片的店名
    if (isYouTube && results.length < 3) {
      final chapterRe = RegExp(
        r'^(?:\d{1,2}:)?\d{1,2}:\d{2}\s+([^\n]{2,36})$',
      );
      for (final line in lines) {
        final m = chapterRe.firstMatch(line);
        if (m == null) continue;
        final label = _cleanCandidateLineName(m.group(1)!);
        if (!_isPlausibleStoreName(label)) continue;
        if (RegExp(r'^(開場|前言|片頭|結尾|片尾|總結|抽獎|業配|廣告|工商|intro|outro)$',
                caseSensitive: false)
            .hasMatch(label)) {
          continue;
        }
        results.add(
          WebImportCandidate(
            name: label,
            category: _guessCategory(label),
            county: hintSplit.county,
            district: hintSplit.district,
            sourceType: sourceType,
            sourceName: sourceName,
            sourceUrl: sourceUrl,
          ),
        );
      }
    }

    return results;
  }

  static String _cleanCandidateLineName(String raw) {
    var t = raw.trim();
    t = t.replaceFirst(RegExp(r'^(?:\d{1,2}[.、)）]\s*|#\d+\s*|[•●◆★☆▶▸➤📍🍜☕️]+\s*)'), '');
    t = t.replaceFirst(RegExp(r'^(?:店名|店家|餐廳|景點)\s*[:：]\s*'), '');
    t = t.replaceAll(RegExp(r'https?://\S+'), '').trim();
    t = t.replaceAll(RegExp(r'\s*[|｜]\s*.*$'), '').trim();
    return t;
  }

  static String _cleanTitleAsName(String title) {
    var t = title.trim();
    t = t.replaceAll(RegExp(r'\s*[-–—|｜].*$'), '').trim();
    t = t.replaceAll(RegExp(r'【[^】]*】'), '').trim();
    return t.length <= 28 ? t : '';
  }

  static bool _isPlausibleStoreName(String text) {
    final t = text.trim();
    if (t.length < 2 || t.length > 36) return false;
    if (t.startsWith('http') || _twAddrPattern.hasMatch(t)) return false;
    if (RegExp(r'^(電話|營業時間|地址|公休|粉專|官網|連結|菜單|價格|交通|停車|備註|評分|延伸閱讀|相關文章|標籤)').hasMatch(t)) {
      return false;
    }
    if (_twPhonePattern.hasMatch(t) && t.length <= 16) return false;
    return true;
  }

  static String _guessCategory(String text) {
    if (RegExp(r'咖啡|cafe|café|coffee|甜點|下午茶|茶館|烘焙', caseSensitive: false)
        .hasMatch(text)) {
      return '咖啡';
    }
    if (RegExp(r'公園|步道|博物館|美術館|老街|農場|牧場|瀑布|海灘|觀景|寺|廟|神社|城堡|園區|夜景|風景|秘境|景點')
        .hasMatch(text)) {
      return '景點';
    }
    return '美食';
  }

  static List<String> _extractMapsLinksFromText(String text) {
    final matches = RegExp(
      r'https?://(?:maps\.app\.goo\.gl|goo\.gl/maps|share\.google|(?:www\.|maps\.)?google\.[a-z.]+/maps)[^\s"\x27<>\\]+',
      caseSensitive: false,
    ).allMatches(text);
    final seen = <String>{};
    final out = <String>[];
    for (final m in matches) {
      final u = m.group(0)!.replaceAll('&amp;', '&');
      if (seen.add(u)) out.add(u);
    }
    return out;
  }

  static String _htmlToReadableText(String html) {
    var s = html;
    s = s.replaceAll(
      RegExp(r'<(script|style|noscript|svg|iframe)[^>]*>[\s\S]*?</\1>',
          caseSensitive: false),
      ' ',
    );
    s = s.replaceAll(
      RegExp(r'</(?:p|div|li|tr|h[1-6]|br|section|article)>',
          caseSensitive: false),
      '\n',
    );
    s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    s = s.replaceAll(RegExp(r'<[^>]+>'), ' ');
    s = _decodeEntities(s);
    s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
    s = s.replaceAll(RegExp(r'\n[ \t]+'), '\n');
    s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return s.trim();
  }

  static String _extractHtmlTitle(String html) {
    final og = _extractMeta(html, 'property', 'og:title');
    if (og != null && og.isNotEmpty) return og;
    final m = RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false)
        .firstMatch(html);
    return m != null ? _decodeEntities(m.group(1)!.trim()) : '';
  }

  static String? _extractMeta(String html, String attr, String value) {
    final tagPattern = RegExp(r'<meta\b[^>]*>', caseSensitive: false);
    final targetAttr = RegExp(
      '(?:^|\\s)${RegExp.escape(attr)}\\s*=\\s*(?:"${RegExp.escape(value)}"|\'${RegExp.escape(value)}\')',
      caseSensitive: false,
    );
    final contentAttr = RegExp(
      r'''(?:^|\s)content\s*=\s*(?:"([^"]*)"|'([^']*)')''',
      caseSensitive: false,
    );
    for (final m in tagPattern.allMatches(html)) {
      final tag = m.group(0)!;
      if (!targetAttr.hasMatch(tag)) continue;
      final cm = contentAttr.firstMatch(tag);
      final v = cm?.group(1) ?? cm?.group(2);
      if (v != null && v.trim().isNotEmpty) return _decodeEntities(v.trim());
    }
    return null;
  }

  static String _decodeEntities(String text) {
    var out = text
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ');
    out = out.replaceAllMapped(
      RegExp(r'&#x([0-9a-fA-F]+);'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );
    out = out.replaceAllMapped(
      RegExp(r'&#([0-9]+);'),
      (m) => String.fromCharCode(int.parse(m.group(1)!)),
    );
    return out;
  }

  static String _normalizeCounty(String raw) {
    final t = raw.trim().replaceAll('臺', '台');
    for (final c in kTaiwanRegions.keys) {
      if (c.replaceAll('臺', '台') == t) return c;
    }
    return raw.trim();
  }

  static ({String county, String district}) _splitRegion(String text) {
    final normalized = text.trim().replaceAll('臺', '台');
    for (final county in kTaiwanRegions.keys) {
      final normCounty = county.replaceAll('臺', '台');
      final idx = normalized.indexOf(normCounty);
      if (idx >= 0) {
        final after = normalized.substring(idx + normCounty.length).trim();
        final districts = kTaiwanRegions[county] ?? const <String>[];
        for (final d in districts) {
          if (after.startsWith(d.replaceAll('臺', '台'))) {
            return (county: county, district: d);
          }
        }
        final m = RegExp(r'^([\u4e00-\u9fff]{1,4}[區鄉鎮市])').firstMatch(after);
        return (county: county, district: m?.group(1) ?? '');
      }
    }
    return (county: '', district: '');
  }

  static List<WebImportCandidate> _dedupeCandidates(
    List<WebImportCandidate> input,
  ) {
    final seen = <String>{};
    final out = <WebImportCandidate>[];
    for (final c in input) {
      final key = c.name.trim().toLowerCase();
      if (key.isEmpty || !seen.add(key)) continue;
      out.add(c);
    }
    return out;
  }
}
