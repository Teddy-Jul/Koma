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
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    final uri = SecurityGuard.validateExternalUrl(widget.url);
    _ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(WebViewFetcher.sharedUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) => SecurityGuard.isSafeNavigationUrl(req.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        ),
      )
      ..loadRequest(uri);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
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
    );
  }
}
