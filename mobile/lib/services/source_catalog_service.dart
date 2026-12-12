import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/custom_source.dart';
import '../engine/manga_source.dart';
import '../engine/security.dart';
import '../models/manga.dart';
import 'app_logger.dart';
import 'local_db.dart';
import 'privacy_service.dart';

/// Manages installed sources, custom URL additions/updates, and removal.
class SourceCatalogService {
  SourceCatalogService._();
  static final SourceCatalogService instance = SourceCatalogService._();

  final ValueNotifier<int> sourcesRevision = ValueNotifier<int>(0);

  Future<List<SourceStatusInfo>> getSources() async {
    await SourceRegistry.instance.init();
    return SourceRegistry.instance.listInfos();
  }

  Future<void> addCustomUrl({
    required String url,
    String? name,
    List<String>? langs,
  }) async {
    await SourceRegistry.instance.init();
    final uri = SecurityGuard.validateExternalUrl(
      url.trim().contains('://') ? url.trim() : 'https://${url.trim()}',
    );
    final host = uri.host.replaceFirst(RegExp(r'^www\.'), '').toLowerCase();
    final duplicate = SourceRegistry.instance
        .listInfos()
        .cast<SourceStatusInfo?>()
        .firstWhere(
          (info) {
            if (info == null) return false;
            final existingHost = (Uri.tryParse(info.baseUrl)?.host ?? '')
                .replaceFirst(RegExp(r'^www\.'), '')
                .toLowerCase();
            return existingHost == host;
          },
          orElse: () => null,
        );
    if (duplicate != null) {
      throw Exception('Source "${duplicate.name}" ($host) is already added.');
    }
    final id = host.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final displayName =
        (name != null && name.trim().isNotEmpty) ? name.trim() : host;
    final cleanLangs = (langs == null || langs.isEmpty) ? ['en', 'id'] : langs;
    final initialCfg = CustomSourceConfig(
      id: id,
      name: displayName,
      baseUrl: '${uri.scheme}://${uri.host}',
      langs: cleanLangs,
      description: 'Custom site ($host)',
      preset: SitePreset.generic,
    );
    await SourceRegistry.instance.installCustom(initialCfg);
    sourcesRevision.value++;
    AppLogger.instance.info(
      'SOURCES',
      'Added custom site: ${initialCfg.name} (pending auto-detect)',
    );

    unawaited(() async {
      try {
        final detected = await buildCustomConfigFromUrl(
          rawUrl: url,
          name: name,
          langs: langs,
        ).timeout(const Duration(seconds: 15));
        await SourceRegistry.instance.installCustom(detected);
        sourcesRevision.value++;
        AppLogger.instance.info(
          'SOURCES',
          'Auto-detected custom site: ${detected.name} (${detected.preset.name})',
        );
      } catch (_) {
        // Keep initial config if background auto-detect is blocked.
      }
    }());
  }

  Future<void> updateCustomUrl({
    required String existingId,
    required String url,
    required String name,
    List<String>? langs,
  }) async {
    await SourceRegistry.instance.init();
    final existing = SourceRegistry.instance.get(existingId);
    final existingSelectors = existing is CustomSiteSource
        ? Map<String, String>.from(existing.config.selectors)
        : <String, String>{};
    final built = await buildCustomConfigFromUrl(
      rawUrl: url,
      name: name,
      langs: langs,
    );
    final mergedSelectors = <String, String>{
      if (existing is CustomSiteSource && existing.config.baseUrl == built.baseUrl)
        ...existingSelectors,
      ...built.selectors,
    };
    if (!built.selectors.containsKey('latestPath')) {
      mergedSelectors.remove('latestPath');
    }
    if (!built.selectors.containsKey('searchPath')) {
      mergedSelectors.remove('searchPath');
    }
    final updated = CustomSourceConfig(
      id: existingId,
      name: name.trim().isNotEmpty ? name.trim() : built.name,
      baseUrl: built.baseUrl,
      langs: built.langs,
      description: built.description,
      preset: built.preset,
      selectors: mergedSelectors,
    );
    await SourceRegistry.instance.installCustom(updated);
    PrivacyService.instance.clearSourceCaches(existingId);
    sourcesRevision.value++;
    AppLogger.instance.info(
      'SOURCES',
      'Updated source $existingId: ${updated.name} (${updated.baseUrl})',
    );
  }

  Future<void> removeSource(String id) async {
    final removed = await SourceRegistry.instance.removeCustom(id);
    if (!removed) {
      throw Exception('Source not found');
    }
    await LocalDb.instance.setSourceIncognito(id, false);
    PrivacyService.instance.clearSourceCaches(id);
    sourcesRevision.value++;
    AppLogger.instance.info('SOURCES', 'Removed source: $id');
  }
}
