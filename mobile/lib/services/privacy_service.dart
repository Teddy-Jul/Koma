import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import '../engine/manga_source.dart';
import '../engine/webview_fetcher.dart';
import 'app_logger.dart';

/// Manages per-source and global WebView cookie & session cleanup.
class PrivacyService {
  PrivacyService._();
  static final PrivacyService instance = PrivacyService._();
  static const MethodChannel _cacheChannel = MethodChannel('koma/cache');
  static const int maxDiskCacheBytes = 150 * 1024 * 1024;
  static const int targetDiskCacheBytes = 90 * 1024 * 1024;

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

  Future<int> getCacheSizeBytes() async {
    try {
      final bytes = await _cacheChannel.invokeMethod<int>('getCacheSizeBytes');
      return bytes ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> pruneAppCache() async {
    try {
      await _cacheChannel.invokeMethod<int>('pruneAppCache', {
        'maxBytes': maxDiskCacheBytes,
        'targetBytes': targetDiskCacheBytes,
      });
    } catch (_) {}
  }

  Future<void> clearImageAndWebCache() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    try {
      await _cacheChannel.invokeMethod<bool>('clearAppCache');
    } catch (_) {}
    AppLogger.instance.info('PRIVACY', 'Cleared image and WebView disk cache');
  }
}
