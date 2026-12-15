import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../engine/custom_source.dart';
import '../engine/http_client.dart';
import '../engine/manga_source.dart';
import '../engine/security.dart';
import '../engine/source_extension.dart';
import '../models/manga.dart';
import 'app_logger.dart';
import 'local_db.dart';
import 'privacy_service.dart';

/// Manages installed sources, custom URL additions/updates, and removal.
class SourceCatalogService {
  SourceCatalogService._();
  static final SourceCatalogService instance = SourceCatalogService._();

  final ValueNotifier<int> sourcesRevision = ValueNotifier<int>(0);
  final ValueNotifier<int> reposRevision = ValueNotifier<int>(0);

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
    await PrivacyService.instance.clearCookiesForSources({id});
    final removed = await SourceRegistry.instance.removeCustom(id);
    if (!removed) {
      throw Exception('Source not found');
    }
    await LocalDb.instance.setSourceIncognito(id, false);
    sourcesRevision.value++;
    AppLogger.instance.info('SOURCES', 'Removed source: $id');
  }

  // --- In-App Extension Repositories ---
  Future<List<String>> getExtensionRepos() async {
    final raw = await LocalDb.instance.getSetting('extension_repos', '[]');
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<void> addExtensionRepo(String repoUrl) async {
    final clean = repoUrl.trim();
    if (clean.isEmpty) return;
    final uri = SecurityGuard.validateExternalUrl(
      clean.contains('://') ? clean : 'https://$clean',
    );
    final normalized = uri.toString().endsWith('/')
        ? uri.toString().substring(0, uri.toString().length - 1)
        : uri.toString();
    final repos = await getExtensionRepos();
    if (!repos.contains(normalized)) {
      repos.add(normalized);
      await LocalDb.instance.setSetting('extension_repos', jsonEncode(repos));
      reposRevision.value++;
    }
  }

  Future<void> removeExtensionRepo(String repoUrl) async {
    final repos = await getExtensionRepos();
    repos.removeWhere((r) => r == repoUrl);
    await LocalDb.instance.setSetting('extension_repos', jsonEncode(repos));
    reposRevision.value++;
  }

  /// Fetches and validates an extension repository index (`index.pb`,
  /// `index.min.json`, `index.json`, or `repo.json` manifest).
  Future<List<SourceExtensionConfig>> fetchExtensionIndex(String repoUrl) async {
    final clean = repoUrl.trim().endsWith('/')
        ? repoUrl.trim().substring(0, repoUrl.trim().length - 1)
        : repoUrl.trim();
    final baseUri = SecurityGuard.validateExternalUrl(
      clean.contains('://') ? clean : 'https://$clean',
    );
    final baseStr = baseUri.toString();
    final lowerBase = baseStr.toLowerCase();
    final candidates = (lowerBase.endsWith('.json') || lowerBase.endsWith('.pb'))
        ? <String>[baseStr]
        : <String>[
            '$baseStr/index.pb',
            '$baseStr/index.min.json',
            '$baseStr/index.json',
            '$baseStr/repo.json',
          ];

    Object? lastErr;
    for (final url in candidates) {
      try {
        final uri = SecurityGuard.validateExternalUrl(url);
        final res = await AppHttpClient.instance.client
            .get(
              uri,
              headers: const {
                'Accept': 'application/json, application/octet-stream, */*',
              },
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) {
          lastErr = Exception('HTTP ${res.statusCode}');
          continue;
        }
        if (res.bodyBytes.length > SourceExtensionConfig.maxPayloadBytes) {
          throw const FormatException('Extension index exceeds 5 MB limit');
        }
        final repoBase = (url.toLowerCase().endsWith('.json') ||
                url.toLowerCase().endsWith('.pb'))
            ? url.substring(0, url.lastIndexOf('/'))
            : baseStr;
        if (url.toLowerCase().endsWith('.pb') ||
            (res.bodyBytes.length >= 2 &&
                res.bodyBytes[0] == 0x1f &&
                res.bodyBytes[1] == 0x8b)) {
          final rawBytes = res.bodyBytes;
          return await compute(
            (args) => SourceExtensionConfig.parseProtobufIndex(
              args.$1,
              repoBaseUrl: args.$2,
            ),
            (rawBytes, repoBase),
          );
        }
        final body = utf8.decode(res.bodyBytes, allowMalformed: true);
        final trimmed = body.trimLeft();
        if (trimmed.startsWith('{')) {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map && decoded['index_v2'] is String) {
            final nextUrl = decoded['index_v2'] as String;
            return await fetchExtensionIndex(nextUrl);
          }
        }
        return await compute(
          (args) => SourceExtensionConfig.parseIndexJson(
            args.$1,
            repoBaseUrl: args.$2,
          ),
          (body, repoBase),
        );
      } catch (e) {
        lastErr = e;
      }
    }
    throw lastErr ?? Exception('Could not fetch extension repository');
  }

  /// Installs or updates an extension directly inside Koma (no external APKs).
  Future<void> installExtension(
    SourceExtensionConfig ext, {
    bool autoDetectIfGeneric = true,
  }) async {
    await SourceRegistry.instance.init();
    final initial = ext.toCustomSourceConfig();
    await SourceRegistry.instance.installCustom(initial);
    sourcesRevision.value++;
    AppLogger.instance.info(
      'SOURCES',
      'Installed in-app extension: ${ext.name} (v${ext.version})',
    );

    if (autoDetectIfGeneric &&
        ext.preset == SitePreset.generic &&
        ext.selectors.isEmpty) {
      unawaited(() async {
        try {
          final detected = await buildCustomConfigFromUrl(
            rawUrl: ext.baseUrl,
            name: ext.name,
            langs: ext.langs,
          ).timeout(const Duration(seconds: 15));
          final merged = CustomSourceConfig(
            id: initial.id,
            name: initial.name,
            baseUrl: initial.baseUrl,
            langs: initial.langs,
            description: detected.description,
            preset: detected.preset,
            selectors: {
              ...initial.selectors,
              ...detected.selectors,
            },
            version: initial.version,
            iconUrl: initial.iconUrl,
          );
          await SourceRegistry.instance.installCustom(merged);
          sourcesRevision.value++;
        } catch (_) {}
      }());
    }
  }

  /// Imports one or more extensions from raw JSON into Koma.
  Future<int> importExtensionJson(String rawJson) async {
    final list = SourceExtensionConfig.parseIndexJson(rawJson);
    for (final ext in list) {
      await installExtension(ext, autoDetectIfGeneric: false);
    }
    return list.length;
  }
}
