import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../services/app_logger.dart';
import 'security.dart';

class CloudflareChallengeException implements Exception {
  final String url;
  final String message;
  const CloudflareChallengeException(
    this.url, {
    this.message =
        'Cloudflare Turnstile / verification required. Tap "Open in WebView" to complete the check.',
  });

  @override
  String toString() => message;
}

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

  Future<void> clearCookiesForUrl(String url) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _cookieChannel.invokeMethod<bool>(
        'clearCookiesForUrl',
        {'url': url},
      );
    } catch (_) {}
  }

  Future<void> clearCookiesExcept({
    required List<String> clearUrls,
    required List<String> keepUrls,
  }) async {
    if (kIsWeb) return;
    if (!Platform.isAndroid) {
      await clearAllCookies();
      return;
    }
    try {
      await _cookieChannel.invokeMethod<bool>('clearCookiesExcept', {
        'clearUrls': clearUrls,
        'keepUrls': keepUrls,
      });
    } catch (_) {}
  }

  bool get isSupported =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS) &&
      navigatorKey.currentState?.overlay != null;

  bool _running = false;
  final List<_WebViewJob> _highQueue = [];
  final List<_WebViewJob> _lowQueue = [];

  Future<String?> fetchRenderedHtml(
    String url, {
    Duration timeout = const Duration(seconds: 15),
    Duration waitAfterLoad = const Duration(milliseconds: 500),
    Duration maxContentWait = const Duration(seconds: 8),
    bool waitForChapters = false,
    bool waitForImages = false,
    bool priority = false,
  }) {
    final completer = Completer<String?>();
    final job = _WebViewJob(
      url: url,
      timeout: timeout,
      waitAfterLoad: waitAfterLoad,
      maxContentWait: maxContentWait,
      waitForChapters: waitForChapters,
      waitForImages: waitForImages,
      completer: completer,
    );
    if (priority) {
      _highQueue.add(job);
    } else {
      _lowQueue.add(job);
    }
    _pumpQueue();
    return completer.future;
  }

  void _pumpQueue() {
    if (_running) return;
    final job = _highQueue.isNotEmpty
        ? _highQueue.removeAt(0)
        : (_lowQueue.isNotEmpty ? _lowQueue.removeAt(0) : null);
    if (job == null) return;
    _running = true;
    _runFetch(
      job.url,
      timeout: job.timeout,
      waitAfterLoad: job.waitAfterLoad,
      maxContentWait: job.maxContentWait,
      waitForChapters: job.waitForChapters,
      waitForImages: job.waitForImages,
    ).then(
      (res) {
        if (!job.completer.isCompleted) job.completer.complete(res);
      },
      onError: (Object e, StackTrace st) {
        if (!job.completer.isCompleted) job.completer.completeError(e, st);
      },
    ).whenComplete(() {
      _running = false;
      _pumpQueue();
    });
  }

  Future<String?> _runFetch(
    String url, {
    required Duration timeout,
    required Duration waitAfterLoad,
    required Duration maxContentWait,
    required bool waitForChapters,
    required bool waitForImages,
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
        width: 360,
        height: 800,
        child: IgnorePointer(
          child: Opacity(
            opacity: 0.0,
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

      const challengeCheckJs = r'''
        (function(){
          const t = (document.title || '').toLowerCase();
          const hasHardInterstitial = t.includes('just a moment') ||
            t.includes('attention required') ||
            !!document.querySelector('#challenge-form, #challenge-stage');
          const contentImgs = Array.from(document.querySelectorAll('img')).filter(el => {
            if (el.closest('nav, header, footer')) return false;
            const s = (el.getAttribute('src') || el.getAttribute('data-src') || '').toLowerCase();
            return s && !s.includes('icon') && !s.includes('logo') && !s.includes('avatar') && !s.endsWith('.svg');
          }).length;
          const hasReaderContent = !!document.querySelector(
            '#readerarea, .reading-content, .chapter-list, .wp-manga-chapter, a[href*="chapter"]'
          );
          if (!hasHardInterstitial && (contentImgs >= 3 || hasReaderContent)) {
            return 0;
          }
          const hasCfWidget = !!document.querySelector(
            '#challenge-form, #challenge-stage, .cf-turnstile, iframe[src*="challenges.cloudflare.com"]'
          );
          if (hasHardInterstitial || hasCfWidget) return 1;
          const bodyText = (document.body ? document.body.innerText : '').toLowerCase();
          const hasAgeInput = !!document.querySelector(
            'input[name*="year" i], input[name*="birth" i], select[name*="year" i], input[type="number"], input[type="date"], input[placeholder*="YYYY" i], input[placeholder*="YY" i], input[placeholder*="DD" i], input[placeholder*="MM" i], #age-gate, .age-gate, .age-verification'
          );
          const hasAgeButton = Array.from(document.querySelectorAll('button, a')).some(el => {
            const txt = (el.innerText || '').trim().toLowerCase();
            return /^(?:yes,?\s*i\s*am\s*18\+?.*|i\s*am\s*18\s*(?:or\s*older|\+)?|enter|confirm)$/.test(txt);
          });
          const hasAgeText = bodyText.includes('date of birth') ||
            bodyText.includes('enter your birthday') ||
            bodyText.includes('confirm your age') ||
            bodyText.includes('age verification') ||
            bodyText.includes('18 or older') ||
            bodyText.includes('are you 18') ||
            bodyText.includes('over 18') ||
            bodyText.includes('18 years');
          const fewLinks = document.querySelectorAll('a[href]').length < 15;
          if (hasAgeText && (hasAgeInput || (hasAgeButton && fewLinks))) return 2;
          return 0;
        })()
      ''';
      final firstCfRaw = await ctrl
          .runJavaScriptReturningResult(challengeCheckJs)
          .timeout(const Duration(seconds: 2), onTimeout: () => 0);
      final firstGate = int.tryParse(firstCfRaw.toString()) ?? 0;
      if (firstGate == 2) {
        AppLogger.instance.warn(
          'WebView',
          'Age verification gate detected; user WebView confirmation required',
        );
        throw CloudflareChallengeException(
          url,
          message:
              'Age verification required. Tap "Open in WebView" to confirm your age.',
        );
      }
      if (firstGate == 1) {
        // Allow brief window (3s) for invisible JS challenge to auto-pass;
        // if still challenged (interactive Turnstile), fail fast for WebView.
        var stillChallenged = true;
        for (var i = 0; i < 6; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          final retryRaw = await ctrl
              .runJavaScriptReturningResult(challengeCheckJs)
              .timeout(const Duration(seconds: 2), onTimeout: () => 1);
          if ((int.tryParse(retryRaw.toString()) ?? 1) == 0) {
            stillChallenged = false;
            break;
          }
        }
        if (stillChallenged) {
          AppLogger.instance.warn(
            'WebView',
            'Cloudflare Turnstile challenge detected; user WebView verification required',
          );
          throw CloudflareChallengeException(url);
        }
      }
      final deadline = DateTime.now().add(maxContentWait);
      var prevImgCount = -1;
      var stablePolls = 0;
      var scrollStep = 0;
      while (DateTime.now().isBefore(deadline)) {
        if (!waitForChapters) {
          scrollStep++;
          final frac = ((scrollStep % 4) + 1) / 4.0;
          await ctrl
              .runJavaScript(
                'window.scrollTo(0, Math.floor(document.body.scrollHeight * $frac));',
              )
              .timeout(const Duration(seconds: 3), onTimeout: () {});
        }
        final pollJs = waitForChapters
            ? "Array.from(document.querySelectorAll('a[href*=\"chapter\"], a[href*=\"/ch-\"], a[href*=\"/ch/\"], .wp-manga-chapter a')).filter(el => !el.closest('nav, header, footer')).length"
            : waitForImages
                ? "Array.from(document.querySelectorAll('img')).filter(el => { if (el.closest('nav, header, footer')) return false; const s = (el.getAttribute('src') || el.getAttribute('data-src') || '').toLowerCase(); return s && !s.includes('icon') && !s.includes('logo') && !s.includes('avatar') && !s.endsWith('.svg'); }).length"
                : "Array.from(document.querySelectorAll('a[href*=\"/series/\"], a[href*=\"/manga/\"], a[href*=\"/komik/\"], a[href*=\"/comic/\"], a[href*=\"/title/\"], a[href*=\"/chapter\"], img')).filter(el => { if (el.closest('nav, header, footer')) return false; if (el.tagName === 'IMG') { const s = (el.getAttribute('src') || '').toLowerCase(); return s && !s.includes('icon') && !s.includes('logo') && !s.endsWith('.svg'); } const h = el.getAttribute('href') || ''; return !h.includes('/type/') && !h.endsWith('/list') && !h.includes('/library') && !h.includes('/genre'); }).length";
        final countRaw = await ctrl
            .runJavaScriptReturningResult(pollJs)
            .timeout(const Duration(seconds: 3), onTimeout: () => 0);
        final count = int.tryParse(countRaw.toString()) ?? 0;
        if (waitForImages) {
          if (count >= 8 && count == prevImgCount && scrollStep >= 4) {
            stablePolls++;
            if (stablePolls >= 2) {
              await Future<void>.delayed(const Duration(milliseconds: 400));
              break;
            }
          } else {
            stablePolls = 0;
          }
          prevImgCount = count;
        } else if (count >= (waitForChapters ? 1 : 8)) {
          await Future<void>.delayed(const Duration(milliseconds: 600));
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
      final raw = await ctrl
          .runJavaScriptReturningResult('document.documentElement.outerHTML')
          .timeout(const Duration(seconds: 4));
      if (raw is String) {
        if (raw.startsWith('"') && raw.endsWith('"')) {
          final decoded = jsonDecode(raw);
          return decoded?.toString();
        }
        return raw;
      }
      return raw.toString();
    } on CloudflareChallengeException {
      rethrow;
    } catch (e) {
      AppLogger.instance.warn('WEBVIEW', 'Fallback failed for $url: $e');
      return null;
    } finally {
      entry.remove();
    }
  }
}

class _WebViewJob {
  final String url;
  final Duration timeout;
  final Duration waitAfterLoad;
  final Duration maxContentWait;
  final bool waitForChapters;
  final bool waitForImages;
  final Completer<String?> completer;

  _WebViewJob({
    required this.url,
    required this.timeout,
    required this.waitAfterLoad,
    required this.maxContentWait,
    required this.waitForChapters,
    required this.waitForImages,
    required this.completer,
  });
}
