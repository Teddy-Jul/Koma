import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../services/app_logger.dart';
import 'security.dart';

/// Invisible WebView fallback for JavaScript-rendered websites when static HTML
/// scraping returns no comics or no chapter panels.
class WebViewFetcher {
  WebViewFetcher._();
  static final WebViewFetcher instance = WebViewFetcher._();

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  static const String sharedUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  static const MethodChannel _cookieChannel = MethodChannel('koma/cookies');

  Future<void> _queue = Future<void>.value();

  Future<String> getCookiesForUrl(String url) async {
    if (kIsWeb || !Platform.isAndroid) return '';
    try {
      final cookie = await _cookieChannel.invokeMethod<String>(
        'getCookies',
        {'url': url},
      );
      return cookie?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> clearAllCookies() async {
    if (kIsWeb) return;
    try {
      await WebViewCookieManager().clearCookies();
    } catch (_) {}
    if (Platform.isAndroid) {
      try {
        await _cookieChannel.invokeMethod<bool>('clearCookies');
      } catch (_) {}
    }
  }

  bool get isSupported =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS) &&
      navigatorKey.currentState?.overlay != null;

  Future<String?> fetchRenderedHtml(
    String url, {
    Duration timeout = const Duration(seconds: 15),
    Duration waitAfterLoad = const Duration(milliseconds: 500),
    Duration maxContentWait = const Duration(seconds: 5),
  }) {
    final task = _queue.then(
      (_) => _runFetch(
        url,
        timeout: timeout,
        waitAfterLoad: waitAfterLoad,
        maxContentWait: maxContentWait,
      ),
    );
    // Keep queue moving even if one request throws
    _queue = task.then((_) {}, onError: (_) {});
    return task;
  }

  Future<String?> _runFetch(
    String url, {
    required Duration timeout,
    required Duration waitAfterLoad,
    required Duration maxContentWait,
  }) async {
    if (!isSupported) return null;
    final uri = SecurityGuard.validateExternalUrl(url);

    final overlay = navigatorKey.currentState?.overlay;
    if (overlay == null) return null;

    final loadCompleter = Completer<void>();
    late final WebViewController ctrl;
    ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(sharedUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) => SecurityGuard.isSafeNavigationUrl(req.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageFinished: (_) {
            if (!loadCompleter.isCompleted) loadCompleter.complete();
          },
          onWebResourceError: (_) {
            if (!loadCompleter.isCompleted) loadCompleter.complete();
          },
        ),
      );

    final entry = OverlayEntry(
      builder: (_) => Positioned(
        left: 0,
        top: 0,
        width: 1,
        height: 1,
        child: IgnorePointer(
          child: Opacity(
            opacity: 0.01,
            child: WebViewWidget(controller: ctrl),
          ),
        ),
      ),
    );

    overlay.insert(entry);
    try {
      await ctrl.loadRequest(uri);
      await loadCompleter.future.timeout(timeout, onTimeout: () {});
      await Future<void>.delayed(waitAfterLoad);
      final deadline = DateTime.now().add(maxContentWait);
      while (DateTime.now().isBefore(deadline)) {
        final countRaw = await ctrl.runJavaScriptReturningResult(
          "document.querySelectorAll('a[href*=\"/series/\"], a[href*=\"/manga/\"], a[href*=\"/komik/\"], a[href*=\"/comic/\"], a[href*=\"/title/\"], a[href*=\"/chapter\"], main img, article img').length",
        );
        final count = int.tryParse(countRaw.toString()) ?? 0;
        if (count >= 5) break;
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
      final raw = await ctrl.runJavaScriptReturningResult(
        'document.documentElement.outerHTML',
      );
      if (raw is String) {
        if (raw.startsWith('"') && raw.endsWith('"')) {
          final decoded = jsonDecode(raw);
          return decoded?.toString();
        }
        return raw;
      }
      return raw.toString();
    } catch (e) {
      AppLogger.instance.warn('WEBVIEW', 'Fallback failed for $url: $e');
      return null;
    } finally {
      entry.remove();
    }
  }
}
