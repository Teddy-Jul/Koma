import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../engine/security.dart';
import '../engine/webview_fetcher.dart';

/// Visible in-app WebView so the user can inspect a site or complete a manual
/// Cloudflare / human verification check directly.
class WebViewScreen extends StatefulWidget {
  final String url;
  final String title;

  const WebViewScreen({
    super.key,
    required this.url,
    required this.title,
  });

  @override
  State<WebViewScreen> createState() => _WebViewScreenState();
}

class _WebViewScreenState extends State<WebViewScreen> {
  late final WebViewController _ctrl;
  late final String _rootHost;
  late String _currentUrl;
  int _progress = 0;

  bool _isAllowedHost(String rawUrl) {
    if (!SecurityGuard.isSafeNavigationUrl(rawUrl)) return false;
    final host = (Uri.tryParse(rawUrl)?.host ?? '')
        .toLowerCase()
        .replaceFirst('www.', '');
    if (host.isEmpty) return false;
    if (host == _rootHost ||
        host.endsWith('.$_rootHost') ||
        _rootHost.endsWith('.$host')) {
      return true;
    }
    const authAndChallengeHosts = [
      'cloudflare.com',
      'challenges.cloudflare.com',
      'hcaptcha.com',
      'recaptcha.net',
      'gstatic.com',
      'accounts.google.com',
    ];
    return authAndChallengeHosts.any(
      (h) => host == h || host.endsWith('.$h'),
    );
  }

  @override
  void initState() {
    super.initState();
    final uri = SecurityGuard.validateExternalUrl(widget.url);
    _rootHost = uri.host.toLowerCase().replaceFirst('www.', '');
    _currentUrl = uri.toString();
    _ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(WebViewFetcher.sharedUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            if (!req.isMainFrame) {
              return _isAllowedHost(req.url)
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            }
            return _isAllowedHost(req.url)
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageStarted: (u) {
            if (mounted && u.isNotEmpty) {
              setState(() => _currentUrl = u);
            }
          },
          onPageFinished: (u) {
            if (mounted && u.isNotEmpty) {
              setState(() => _currentUrl = u);
            }
            _ctrl
                .runJavaScript(
                  'window.open = function() { return null; };',
                )
                .ignore();
          },
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        ),
      )
      ..loadRequest(uri);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _ctrl.canGoBack()) {
          await _ctrl.goBack();
        } else if (mounted) {
          Navigator.of(context).pop(true);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Close WebView',
            onPressed: () => Navigator.of(context).pop(true),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
              Text(
                _currentUrl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.white70,
                  fontWeight: FontWeight.normal,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'Back',
              onPressed: () async {
                if (await _ctrl.canGoBack()) {
                  await _ctrl.goBack();
                }
              },
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Reload',
              onPressed: () => _ctrl.reload(),
            ),
            TextButton.icon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.check),
              label: const Text('Done'),
            ),
          ],
          bottom: _progress < 100
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(value: _progress / 100),
                )
              : null,
        ),
        body: WebViewWidget(controller: _ctrl),
      ),
    );
  }
}
