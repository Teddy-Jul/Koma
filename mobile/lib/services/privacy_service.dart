import 'package:flutter/foundation.dart';

import '../engine/manga_source.dart';
import '../engine/webview_fetcher.dart';
import 'app_logger.dart';

/// Manages per-source and global WebView cookie & session cleanup.
class PrivacyService {
  PrivacyService._();
  static final PrivacyService instance = PrivacyService._();

  final List<VoidCallback> _clearAllCacheHooks = [];
  final List<void Function(String sourceId)> _clearSourceCacheHooks = [];

  void registerCacheHooks({
    VoidCallback? onClearAll,
    void Function(String sourceId)? onClearSource,
  }) {
    if (onClearAll != null && !_clearAllCacheHooks.contains(onClearAll)) {
      _clearAllCacheHooks.add(onClearAll);
    }
    if (onClearSource != null &&
        !_clearSourceCacheHooks.contains(onClearSource)) {
      _clearSourceCacheHooks.add(onClearSource);
    }
  }

  void clearSourceCaches(String sourceId) {
    SourceRegistry.instance.breaker.recordSuccess(sourceId);
    for (final hook in _clearSourceCacheHooks) {
      hook(sourceId);
    }
  }

  Future<void> clearAllCookies() async {
    await WebViewFetcher.instance.clearAllCookies();
    SourceRegistry.instance.clearAllCachedCookies();
    for (final hook in _clearAllCacheHooks) {
      hook();
    }
    AppLogger.instance.info('PRIVACY', 'Cleared all WebView and source cookies');
  }

  Future<void> clearCookiesForSources(Set<String> sourceIds) async {
    if (sourceIds.isEmpty) return;
    await SourceRegistry.instance.init();
    final allInfos = SourceRegistry.instance.listInfos();
    final clearUrls = <String>[];
    final keepUrls = <String>[];
    for (final info in allInfos) {
      if (sourceIds.contains(info.id)) {
        clearUrls.add(info.baseUrl);
      } else {
        keepUrls.add(info.baseUrl);
      }
    }
    await WebViewFetcher.instance.clearCookiesExcept(
      clearUrls: clearUrls,
      keepUrls: keepUrls,
    );
    var cleared = 0;
    for (final id in sourceIds) {
      final src = SourceRegistry.instance.get(id);
      if (src == null) continue;
      src.clearCachedCookies();
      SourceRegistry.instance.breaker.recordSuccess(id);
      for (final hook in _clearSourceCacheHooks) {
        hook(id);
      }
      cleared++;
    }
    AppLogger.instance.info(
      'PRIVACY',
      'Cleared cookies and cache for $cleared selected source(s)',
    );
  }
}
