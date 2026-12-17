import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 透過內建瀏覽器讀取網頁渲染後的純文字與內嵌地圖連結（突破防爬蟲與純 JS 網頁）。
class WebPageSnapshot {
  const WebPageSnapshot({
    required this.url,
    required this.title,
    required this.text,
    this.mapsLinks = const [],
  });

  final String url;
  final String title;
  final String text;
  final List<String> mapsLinks;
}

class WebPageReaderDialog {
  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  static Future<WebPageSnapshot?> read(
    BuildContext context, {
    required String url,
  }) async {
    if (!isSupported) return null;
    return showDialog<WebPageSnapshot>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _WebPageReaderDialogWidget(url: url),
    );
  }
}

class _WebPageReaderDialogWidget extends StatefulWidget {
  const _WebPageReaderDialogWidget({required this.url});

  final String url;

  @override
  State<_WebPageReaderDialogWidget> createState() =>
      _WebPageReaderDialogWidgetState();
}

class _WebPageReaderDialogWidgetState
    extends State<_WebPageReaderDialogWidget> {
  static const _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  static const _extractPageScript = r'''
(() => {
  try {
    const title = document.title || '';
    const href = window.location.href || '';
    const article = document.querySelector('article, main, [role="main"]') || document.body;
    const rawText = article ? (article.innerText || article.textContent || '') : '';
    const text = rawText.replace(/\r/g, '').replace(/\n{3,}/g, '\n\n').trim().slice(0, 22000);
    const links = Array.from(document.querySelectorAll('a[href]'))
      .map(a => a.getAttribute('href') || '')
      .filter(u => /maps\.app\.goo\.gl|goo\.gl\/maps|google\.[^/]+\/maps|share\.google/i.test(u));
    const uniqueLinks = Array.from(new Set(links)).slice(0, 30);
    return JSON.stringify({
      url: href,
      title: title,
      text: text,
      mapsLinks: uniqueLinks
    });
  } catch (e) {
    return JSON.stringify({ url: window.location.href || '', title: '', text: '', mapsLinks: [] });
  }
})();
''';

  WebViewController? _controller;
  bool _loaded = false;
  bool _extracting = false;
  String _status = '正在載入網頁，等文章或影片資訊顯示後即可擷取…';

  @override
  void initState() {
    super.initState();
    _initController();
  }

  void _initController() {
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(_desktopUserAgent)
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (req) {
              final lower = req.url.toLowerCase();
              if (lower.startsWith('http://') ||
                  lower.startsWith('https://') ||
                  lower == 'about:blank') {
                return NavigationDecision.navigate;
              }
              return NavigationDecision.prevent;
            },
            onPageFinished: (_) {
              if (!mounted) return;
              setState(() {
                _loaded = true;
                _status = '網頁已載入！若文章還沒展開可先往下滑或關閉廣告，好了按「擷取網頁內容」。';
              });
            },
          ),
        );
      _controller = controller;
      controller.loadRequest(
        Uri.parse(widget.url),
        headers: const {'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8'},
      );
    } catch (_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || _extracting) return;
    setState(() {
      _extracting = true;
      _status = '正在讀取網頁文字與連結…';
    });
    try {
      final raw =
          await controller.runJavaScriptReturningResult(_extractPageScript);
      final map = _decodeJs(raw);
      if (!mounted) return;
      if (map == null) {
        setState(() {
          _extracting = false;
          _status = '讀取不到內容，請稍等網頁載完再試一次。';
        });
        return;
      }
      final linksRaw = map['mapsLinks'];
      final links = linksRaw is List
          ? linksRaw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
          : <String>[];
      Navigator.of(context).pop(
        WebPageSnapshot(
          url: (map['url']?.toString().isNotEmpty == true)
              ? map['url'].toString()
              : widget.url,
          title: map['title']?.toString() ?? '',
          text: map['text']?.toString() ?? '',
          mapsLinks: links,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _extracting = false;
        _status = '擷取失敗：$e';
      });
    }
  }

  static Map<String, dynamic>? _decodeJs(Object? raw) {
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

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final screenH = MediaQuery.sizeOf(context).height;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
              child: Row(
                children: [
                  const Icon(Icons.language_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '內建瀏覽器讀取網頁',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: '取消',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                _status,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const Divider(height: 1),
            SizedBox(
              height: (screenH * 0.48).clamp(280.0, 420.0),
              child: controller == null
                  ? const Center(child: CircularProgressIndicator())
                  : WebViewWidget(controller: controller),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed:
                        _extracting ? null : () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _extracting ? null : _capture,
                    icon: _extracting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_done_outlined),
                    label: Text(_loaded ? '擷取網頁內容' : '直接擷取'),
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
