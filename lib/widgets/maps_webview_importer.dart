import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../services/maps_import_service.dart';
import '../utils/coordinates.dart';

/// WebView 解析 Google 地圖的結果封裝
class MapsWebViewOutcome {
  final MapsImportResult? result;
  final bool fallbackToHttp;
  final bool cancelled;

  const MapsWebViewOutcome({
    this.result,
    this.fallbackToHttp = false,
    this.cancelled = false,
  });
}

/// 透過內建瀏覽器（webview_flutter）載入 Google 地圖分享連結或以地址搜尋，
/// 等網頁 JavaScript 執行完成後擷取真實店名、地址、精準圖釘座標、電話與營業時間。
/// 完全免費、不需申請 API key；若遇不支援平台自動退回 HTTP 解析。
class MapsWebViewImporter {
  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// 解析 Google 地圖分享連結
  static Future<MapsWebViewOutcome> import(
    BuildContext context, {
    required String url,
    String shareText = '',
  }) async {
    if (!isSupported) {
      return const MapsWebViewOutcome(fallbackToHttp: true);
    }
    final outcome = await showDialog<MapsWebViewOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _MapsWebViewImportDialog(
        sourceUrl: url,
        shareText: shareText,
        dialogTitle: '解析 Google 地圖',
      ),
    );
    return outcome ?? const MapsWebViewOutcome(cancelled: true);
  }

  /// 依地址或店名直接開 Google 地圖修正店名、地址、精準座標、電話與營業時間。
  /// [isAddressQuery] 為 false 時代表以「店名＋地區」搜尋，不會把查詢字當成地址從店名中濾掉。
  static Future<MapsWebViewOutcome> lookupByAddress(
    BuildContext context, {
    required String address,
    bool isAddressQuery = true,
  }) async {
    final trimmed = address.trim();
    if (trimmed.isEmpty) {
      return const MapsWebViewOutcome(cancelled: true);
    }
    if (!isSupported) {
      return const MapsWebViewOutcome(fallbackToHttp: true);
    }
    final searchUrl = MapsImportService.buildAddressSearchUrl(trimmed);
    final outcome = await showDialog<MapsWebViewOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _MapsWebViewImportDialog(
        sourceUrl: searchUrl,
        shareText: '',
        dialogTitle: isAddressQuery ? '依地址從 Google 地圖修正' : '從 Google 地圖補齊店家資料',
        searchedAddress: isAddressQuery ? trimmed : '',
        lookupByAddressMode: true,
      ),
    );
    return outcome ?? const MapsWebViewOutcome(cancelled: true);
  }
}

class _MapsWebViewImportDialog extends StatefulWidget {
  const _MapsWebViewImportDialog({
    required this.sourceUrl,
    required this.shareText,
    required this.dialogTitle,
    this.searchedAddress = '',
    this.lookupByAddressMode = false,
  });

  final String sourceUrl;
  final String shareText;
  final String dialogTitle;
  final String searchedAddress;
  final bool lookupByAddressMode;

  @override
  State<_MapsWebViewImportDialog> createState() =>
      _MapsWebViewImportDialogState();
}

class _MapsWebViewImportDialogState extends State<_MapsWebViewImportDialog> {
  static const _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  static const _extractScript = r'''
(() => {
  try {
    const clean = (s) => (s || '').replace(/[\uE000-\uF8FF]/g, '').replace(/\s+/g, ' ').trim();
    const meta = (sel) => {
      const el = document.querySelector(sel);
      return el ? (el.getAttribute('content') || '') : '';
    };
    const hrefNow = window.location.href || '';
    const isMapsPage = /google\.[^/]+\/maps/i.test(hrefNow);
    const isGoogleSearch = /google\.[^/]+\/search/i.test(hrefNow);
    const canonicalEl = document.querySelector('link[rel="canonical"]');
    const canonical = canonicalEl ? (canonicalEl.getAttribute('href') || '') : '';

    // 若 share.google 轉到 Google 搜尋頁，尋找頁面裡的 Google 地圖連結自動跳過去
    let mapsRedirectUrl = '';
    if (isGoogleSearch) {
      const mapLinks = Array.from(document.querySelectorAll('a[href*="/maps/place/"], a[href*="maps.google."], a[data-url*="/maps/"]'));
      for (const a of mapLinks) {
        const u = a.getAttribute('href') || a.getAttribute('data-url') || '';
        if (u && (u.startsWith('http://') || u.startsWith('https://') || u.startsWith('/maps/'))) {
          mapsRedirectUrl = u.startsWith('/maps/') ? ('https://www.google.com' + u) : u;
          break;
        }
      }
    }

    // 1. 店名：只抓 Google 地圖側邊欄主標題（或知識卡標題），絕不亂抓網頁抬頭或搜尋頁標題
    let name = '';
    let hasPlacePanel = false;
    if (isMapsPage) {
      const primaryH1 = document.querySelector('h1.DUwDvf') ||
        document.querySelector('h1[class*="fontHeadline"]');
      if (primaryH1) {
        const t = clean(primaryH1.innerText || primaryH1.textContent);
        if (t && !/^(google\s*(maps|地圖|搜尋|search)|結果|搜尋結果|results|無障礙連結)$/i.test(t)) {
          name = t;
          hasPlacePanel = true;
        }
      }
    } else if (isGoogleSearch) {
      const kpTitle = document.querySelector('[data-attrid="title"] span, h2[data-attrid="title"]');
      if (kpTitle) {
        const t = clean(kpTitle.innerText || kpTitle.textContent);
        if (t) name = t;
      }
    }

    // 2. 地址
    let address = '';
    const addrEl = document.querySelector('button[data-item-id="address"]') ||
      document.querySelector('[data-item-id="address"]') ||
      document.querySelector('button[aria-label^="地址:"]') ||
      document.querySelector('button[aria-label^="地址："]') ||
      document.querySelector('button[aria-label^="Address:"]');
    if (addrEl) {
      hasPlacePanel = true;
      const aria = clean(addrEl.getAttribute('aria-label') || '');
      const txt = clean(addrEl.innerText || addrEl.textContent || '');
      address = aria.replace(/^(地址|Address)\s*[:：]\s*/i, '') || txt;
    }

    // 3. 電話
    let phone = '';
    const phoneEl = document.querySelector('button[data-item-id^="phone:tel:"]') ||
      document.querySelector('[data-item-id^="phone:tel:"]') ||
      document.querySelector('a[href^="tel:"]') ||
      document.querySelector('button[aria-label^="電話:"]') ||
      document.querySelector('button[aria-label^="電話："]') ||
      document.querySelector('button[aria-label^="Phone:"]');
    if (phoneEl) {
      const dataId = phoneEl.getAttribute('data-item-id') || '';
      const href = phoneEl.getAttribute('href') || '';
      const aria = clean(phoneEl.getAttribute('aria-label') || '');
      const txt = clean(phoneEl.innerText || phoneEl.textContent || '');
      if (dataId.startsWith('phone:tel:')) {
        phone = dataId.slice('phone:tel:'.length);
      } else if (href.startsWith('tel:')) {
        phone = href.slice(4);
      } else {
        phone = aria.replace(/^(電話|Phone)\s*[:：]\s*/i, '') || txt;
      }
    }

    // 4. 營業時間（優先完整每週時間表，再退回折疊摘要）
    let hours = '';
    const rows = Array.from(document.querySelectorAll('table.eK4R0e tr, table[class*="eK4R0e"] tr, table[class*="WgFkxc"] tr'));
    if (rows.length > 0) {
      const parts = [];
      for (const r of rows) {
        const cells = Array.from(r.querySelectorAll('td, th')).map(c => clean(c.innerText || c.textContent)).filter(Boolean);
        if (cells.length >= 2) {
          parts.push(cells[0] + ' ' + cells.slice(1).join(' '));
        }
      }
      if (parts.length > 0) hours = parts.join('；');
    }
    if (!hours) {
      const ariaHoursEls = Array.from(document.querySelectorAll('[aria-label]'));
      for (const el of ariaHoursEls) {
        const a = clean(el.getAttribute('aria-label') || '');
        if ((a.includes('星期一') || a.includes('星期日') || a.includes('星期二')) && a.length >= 12 && a.length <= 400) {
          hours = a;
          break;
        }
      }
    }
    if (!hours) {
      const ohEl = document.querySelector('[data-item-id="oh"]') ||
        document.querySelector('[aria-label*="營業時間"]');
      if (ohEl) {
        hours = clean(ohEl.getAttribute('aria-label') || ohEl.innerText || '');
      }
    }

    // 5. 檢查是否有列出多間店家（例如搜尋地址時下方「在這個地點」或清單）
    const hasResultList = Boolean(
      document.querySelector('a.hfpxzc') ||
      document.querySelector('[role="feed"] a[href*="/maps/place/"]') ||
      document.querySelector('div[aria-label*="這個地點"], div[aria-label*="At this location"]')
    );

    // 6. 嘗試從連結補找含 !8m2!3d!4d 的網址
    let pinUrl = '';
    if (!/!3d-?[0-9.]+!4d-?[0-9.]+/.test(hrefNow)) {
      const links = Array.from(document.querySelectorAll('a[href*="!8m2!3d"], a[href*="!3d"], a[href*="%213d"]'));
      if (links.length > 0) {
        pinUrl = links[0].getAttribute('href') || '';
      }
    }

    const bodyText = (document.body ? document.body.innerText : '').slice(0, 600);
    const isConsent = /consent\.google\./i.test(hrefNow) ||
      /Before you continue|繼續使用 Google/i.test(bodyText);

    return JSON.stringify({
      href: hrefNow,
      isMapsPage: isMapsPage,
      hasPlacePanel: hasPlacePanel,
      hasResultList: hasResultList,
      mapsRedirectUrl: mapsRedirectUrl,
      title: document.title || '',
      ogTitle: meta('meta[itemprop="name"]') || meta('meta[property="og:title"]'),
      ogImage: meta('meta[itemprop="image"]') || meta('meta[property="og:image"]'),
      canonical: canonical,
      pinUrl: pinUrl,
      name: name,
      address: address,
      phone: phone,
      hours: hours,
      isConsent: isConsent
    });
  } catch (e) {
    return JSON.stringify({ href: window.location.href || '', error: String(e) });
  }
})();
''';

  WebViewController? _controller;
  Timer? _pollTimer;
  Timer? _timeoutTimer;
  bool _closed = false;
  bool _pollingInFlight = false;
  bool _isConsentPage = false;
  bool _followedSearchToMaps = false;
  int _stableTicks = 0;
  String _status = '正在載入 Google 地圖頁面…';
  MapsImportResult? _latestResult;

  @override
  void initState() {
    super.initState();
    _initWebView();
  }

  void _initWebView() {
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(_desktopUserAgent)
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final url = request.url;
              final lower = url.toLowerCase();
              if (lower.startsWith('http://') ||
                  lower.startsWith('https://') ||
                  lower == 'about:blank') {
                return NavigationDecision.navigate;
              }
              if (lower.startsWith('intent://')) {
                final fallback = _extractIntentFallbackUrl(url);
                if (fallback != null) {
                  _controller?.loadRequest(Uri.parse(fallback));
                }
              }
              return NavigationDecision.prevent;
            },
            onUrlChange: (change) {
              final url = change.url;
              if (url != null && url.isNotEmpty) {
                _stableTicks = 0;
                _scheduleQuickPoll();
              }
            },
            onPageFinished: (_) {
              if (!mounted || _closed) return;
              setState(() => _status = '網頁載入完成，正在讀取 Google 地圖資料…');
              _startPolling();
            },
            onWebResourceError: (error) {
              if (error.isForMainFrame == true && mounted && !_closed) {
                setState(() => _status = '網頁載入異常，請確認網路或改用快速解析');
              }
            },
          ),
        );

      _controller = controller;
      final startUri = Uri.parse(widget.sourceUrl);
      controller.loadRequest(
        startUri,
        headers: const {'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8'},
      );

      final waitSeconds = widget.lookupByAddressMode ? 45 : 18;
      _timeoutTimer = Timer(Duration(seconds: waitSeconds), () {
        if (!mounted || _closed) return;
        final result = _latestResult;
        if (!widget.lookupByAddressMode &&
            result != null &&
            result.hasAnyInfo) {
          _finish(MapsWebViewOutcome(result: result));
        } else {
          setState(() {
            _status = widget.lookupByAddressMode
                ? '請在下方點選正確店家，或直接按「套用目前資料」套用座標與地址。'
                : '載入逾時，請確認畫面、點選店家或改按「改用快速解析」';
          });
        }
      });
    } catch (_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _finish(const MapsWebViewOutcome(fallbackToHttp: true));
      });
    }
  }

  static String? _extractIntentFallbackUrl(String intentUrl) {
    final m = RegExp(r'S\.browser_fallback_url=([^;]+)').firstMatch(intentUrl);
    if (m == null) return null;
    try {
      final decoded = Uri.decodeComponent(m.group(1)!);
      if (decoded.startsWith('http://') || decoded.startsWith('https://')) {
        return decoded;
      }
    } catch (_) {}
    return null;
  }

  void _scheduleQuickPoll() {
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      if (mounted && !_closed) _pollDom();
    });
  }

  void _startPolling() {
    _pollDom();
    _pollTimer ??= Timer.periodic(const Duration(milliseconds: 850), (_) {
      if (mounted && !_closed) _pollDom();
    });
  }

  Future<void> _pollDom() async {
    final controller = _controller;
    if (controller == null || _closed || _pollingInFlight) return;
    _pollingInFlight = true;
    try {
      final raw = await controller.runJavaScriptReturningResult(_extractScript);
      if (!mounted || _closed) return;
      final data = _decodeJsResult(raw);
      if (data == null) return;

      // 若 share.google 落在 Google 搜尋頁且找到地圖連結，自動跳進 Google 地圖頁面
      final mapsRedirectUrl = data['mapsRedirectUrl']?.toString() ?? '';
      if (!_followedSearchToMaps && mapsRedirectUrl.isNotEmpty) {
        _followedSearchToMaps = true;
        setState(() => _status = '已找到對應 Google 地圖頁面，正在開啟…');
        await controller.loadRequest(Uri.parse(mapsRedirectUrl));
        return;
      }

      final isConsent = data['isConsent'] == true;
      final isMapsPage = data['isMapsPage'] == true;
      final hasPlacePanel = data['hasPlacePanel'] == true;
      final hasResultList = data['hasResultList'] == true;
      final href = data['href']?.toString() ?? '';

      final result = MapsImportService.buildResultFromWebView(
        sourceUrl: widget.sourceUrl,
        finalUrl: href.isNotEmpty ? href : widget.sourceUrl,
        shareText: widget.shareText,
        rawName: data['name']?.toString() ?? '',
        rawAddress: data['address']?.toString() ?? '',
        rawPhone: data['phone']?.toString() ?? '',
        rawHours: data['hours']?.toString() ?? '',
        pageTitle: data['title']?.toString() ?? '',
        ogTitle: data['ogTitle']?.toString() ?? '',
        ogImage: data['ogImage']?.toString() ?? '',
        canonicalUrl: data['canonical']?.toString() ?? '',
        pinUrl: data['pinUrl']?.toString() ?? '',
        // 只有在真正的 Google 地圖單店頁面才允許用 title 備援，絕不把搜尋頁或文章頁抬頭當店名
        allowTitleFallback:
            isMapsPage && hasPlacePanel && !widget.lookupByAddressMode,
        searchedAddress: widget.searchedAddress,
      );

      final hasExactCoords =
          hasValidCoordinates(result.latitude, result.longitude) &&
              !result.isViewportCoordinate;
      final hasRealName = result.name.isNotEmpty;
      final hasCore =
          hasRealName && (result.address.isNotEmpty || hasExactCoords);
      final hasExtras = result.phone.isNotEmpty || result.hours.isNotEmpty;

      setState(() {
        _isConsentPage = isConsent;
        if (result.hasAnyInfo) _latestResult = result;
        if (isConsent) {
          _status = '下方出現 Google 同意畫面，請點「全部接受」繼續載入';
        } else if (hasCore && hasExactCoords && hasExtras) {
          _status = '已取得真實店名與完整資訊，即將自動代入…';
        } else if (widget.lookupByAddressMode && !hasRealName) {
          if (hasResultList || hasPlacePanel) {
            _status = '已定位到此地址！請在下方點選「在這個地點」或清單裡的店家名稱，'
                '若該地址沒有登記店家也可按「套用目前資料」更新座標。';
          } else {
            _status = '正在 Google 地圖查詢此地址的店家資料…';
          }
        } else if (hasCore) {
          _status = '已抓到店名「${result.name}」，正在等待電話／營業時間與精準座標…';
        } else {
          _status = '正在等待 Google 地圖渲染店家卡片…';
        }
      });

      if (hasCore && hasExactCoords && result.address.isNotEmpty && hasExtras) {
        _finish(MapsWebViewOutcome(result: result));
        return;
      }
      if (hasCore && hasExactCoords) {
        _stableTicks++;
        if (_stableTicks >= 3) {
          _finish(MapsWebViewOutcome(result: result));
          return;
        }
      } else if (!widget.lookupByAddressMode &&
          hasCore &&
          result.address.isNotEmpty) {
        _stableTicks++;
        if (_stableTicks >= 5) {
          _finish(MapsWebViewOutcome(result: result));
          return;
        }
      }
    } catch (_) {
      // 網頁跳轉瞬間執行 JS 可能失敗，下次輪詢再試即可
    } finally {
      _pollingInFlight = false;
    }
  }

  static Map<String, dynamic>? _decodeJsResult(Object? raw) {
    if (raw == null) return null;
    if (raw is Map<String, dynamic>) return raw;
    final text = raw.toString().trim();
    if (text.isEmpty || text == 'null') return null;
    try {
      final first = jsonDecode(text);
      if (first is Map<String, dynamic>) return first;
      if (first is String) {
        final second = jsonDecode(first);
        if (second is Map<String, dynamic>) return second;
      }
    } catch (_) {}
    return null;
  }

  void _finish(MapsWebViewOutcome outcome) {
    if (_closed) return;
    _closed = true;
    _pollTimer?.cancel();
    _timeoutTimer?.cancel();
    if (mounted) {
      Navigator.of(context).pop(outcome);
    }
  }

  @override
  void dispose() {
    _closed = true;
    _pollTimer?.cancel();
    _timeoutTimer?.cancel();
    super.dispose();
  }

  Widget _statusChip(String label, bool ok) {
    final colorScheme = Theme.of(context).colorScheme;
    return Chip(
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      avatar: Icon(
        ok ? Icons.check_circle : Icons.hourglass_empty,
        size: 16,
        color: ok ? const Color(0xFF0E7C7B) : colorScheme.outline,
      ),
      label: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final latest = _latestResult;
    final hasPin = latest != null &&
        hasValidCoordinates(latest.latitude, latest.longitude);
    final controller = _controller;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final webHeight = (screenHeight * 0.42).clamp(260.0, 380.0);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
              child: Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.dialogTitle,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: '取消',
                    onPressed: () =>
                        _finish(const MapsWebViewOutcome(cancelled: true)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                _status,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _isConsentPage
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _statusChip('店名', latest?.name.isNotEmpty == true),
                  _statusChip('地址', latest?.address.isNotEmpty == true),
                  _statusChip('座標', hasPin),
                  _statusChip('電話', latest?.phone.isNotEmpty == true),
                  _statusChip('營業時間', latest?.hours.isNotEmpty == true),
                ],
              ),
            ),
            const SizedBox(height: 10),
            const Divider(height: 1),
            SizedBox(
              height: webHeight,
              child: controller == null
                  ? const Center(child: CircularProgressIndicator())
                  : WebViewWidget(controller: controller),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (!widget.lookupByAddressMode)
                    TextButton(
                      onPressed: () => _finish(
                        const MapsWebViewOutcome(fallbackToHttp: true),
                      ),
                      child: const Text('改用快速解析'),
                    ),
                  FilledButton(
                    onPressed: latest != null && latest.hasAnyInfo
                        ? () => _finish(MapsWebViewOutcome(result: latest))
                        : null,
                    child: const Text('套用目前資料'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
