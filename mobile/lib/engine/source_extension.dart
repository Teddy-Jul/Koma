import 'dart:convert';

import 'custom_source.dart';
import 'security.dart';

/// Data-driven extension definition installed inside Koma without external APKs.
class SourceExtensionConfig {
  static const int maxPayloadBytes = 5 * 1024 * 1024;
  static const int maxEntries = 3000;
  static const int maxSelectors = 25;
  static const int maxHeaders = 10;

  static const Set<String> allowedTemplateKeys = {
    'popular',
    'latest',
    'search',
    'detail',
    'page',
  };

  static const Set<String> allowedSelectorKeys = {
    'card',
    'title',
    'link',
    'cover',
    'latestChapter',
    'mangaType',
    'synopsis',
    'genres',
    'status',
    'author',
    'chapterItem',
    'chapterLink',
    'chapterDate',
    'pageImage',
    'imageAttr',
    'nextPage',
  };

  final String id;
  final String name;
  final String baseUrl;
  final List<String> langs;
  final String version;
  final String? iconUrl;
  final String description;
  final bool nsfw;
  final SitePreset preset;
  final Map<String, String> urlTemplates;
  final Map<String, String> selectors;
  final Map<String, String> headers;
  final int rateLimitMs;

  const SourceExtensionConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.langs,
    this.version = '1.0.0',
    this.iconUrl,
    this.description = '',
    this.nsfw = false,
    this.preset = SitePreset.generic,
    this.urlTemplates = const {},
    this.selectors = const {},
    this.headers = const {},
    this.rateLimitMs = 0,
  });

  /// Validates and parses a Koma extension JSON object.
  factory SourceExtensionConfig.fromJson(Map<String, dynamic> json) {
    final id = _cleanString(json['id'], maxLen: 80);
    final name = _cleanString(json['name'], maxLen: 120);
    final rawBase = _cleanString(
      json['base_url'] ?? json['baseUrl'],
      maxLen: 300,
    );
    if (id.isEmpty || name.isEmpty || rawBase.isEmpty) {
      throw const FormatException('Extension requires id, name, and baseUrl');
    }
    final validatedBase = SecurityGuard.validateExternalUrl(
      rawBase.endsWith('/') ? rawBase.substring(0, rawBase.length - 1) : rawBase,
    ).toString();

    final rawIcon = _cleanString(json['icon_url'] ?? json['iconUrl'], maxLen: 400);
    String? iconUrl;
    if (rawIcon.isNotEmpty) {
      iconUrl = SecurityGuard.validateExternalUrl(rawIcon).toString();
    }

    final version = _cleanString(json['version'], maxLen: 32);
    final description = _cleanString(json['description'], maxLen: 500);
    final nsfw = json['nsfw'] == true || json['nsfw'] == 1;

    final rawLangs = json['langs'];
    final langs = <String>[];
    if (rawLangs is List) {
      for (final item in rawLangs.take(10)) {
        final l = _cleanString(item, maxLen: 16).toLowerCase();
        if (l.isNotEmpty && !langs.contains(l)) langs.add(l);
      }
    } else if (json['lang'] is String) {
      final l = _cleanString(json['lang'], maxLen: 16).toLowerCase();
      if (l.isNotEmpty) langs.add(l);
    }
    if (langs.isEmpty) langs.add('en');

    final presetStr = _cleanString(json['preset'], maxLen: 32);
    final preset = SitePreset.values.firstWhere(
      (p) => p.name == presetStr,
      orElse: () => SitePreset.generic,
    );

    final urlTemplates = _parseTemplates(
      json['url_templates'] ?? json['urlTemplates'],
    );
    final selectors = _parseSelectors(json['selectors']);
    final headers = _parseHeaders(json['headers']);

    final rawRate = json['rate_limit_ms'] ?? json['rateLimitMs'];
    final rateLimitMs = rawRate is num ? rawRate.toInt().clamp(0, 10000) : 0;

    return SourceExtensionConfig(
      id: id,
      name: name,
      baseUrl: validatedBase,
      langs: langs,
      version: version.isEmpty ? '1.0.0' : version,
      iconUrl: iconUrl,
      description: description,
      nsfw: nsfw,
      preset: preset,
      urlTemplates: urlTemplates,
      selectors: selectors,
      headers: headers,
      rateLimitMs: rateLimitMs,
    );
  }

  /// Parses either a Koma extension pack JSON or a standard `index.min.json`
  /// repository index (reading source metadata without downloading APKs).
  static List<SourceExtensionConfig> parseIndexJson(
    String rawJson, {
    String? repoBaseUrl,
  }) {
    if (utf8.encode(rawJson).length > maxPayloadBytes) {
      throw const FormatException('Extension index exceeds 5 MB limit');
    }
    final decoded = jsonDecode(rawJson);
    final List<dynamic> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map && decoded['extensions'] is List) {
      items = decoded['extensions'] as List<dynamic>;
    } else if (decoded is Map && decoded['sources'] is List) {
      items = decoded['sources'] as List<dynamic>;
    } else {
      throw const FormatException('Unsupported extension index format');
    }

    final results = <SourceExtensionConfig>[];
    final seenIds = <String>{};

    for (final item in items.take(maxEntries)) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);

      // Standard index.min.json entry: { pkg, name, lang, version, nsfw, sources: [...] }
      if (map['sources'] is List) {
        final pkg = _cleanString(map['pkg'], maxLen: 120);
        final version = _cleanString(map['version'], maxLen: 32);
        final nsfw = map['nsfw'] == true || map['nsfw'] == 1;
        String? iconUrl;
        if (pkg.isNotEmpty && repoBaseUrl != null && repoBaseUrl.isNotEmpty) {
          final cleanRepo = repoBaseUrl.endsWith('/')
              ? repoBaseUrl.substring(0, repoBaseUrl.length - 1)
              : repoBaseUrl;
          try {
            iconUrl = SecurityGuard.validateExternalUrl(
              '$cleanRepo/icon/$pkg.png',
            ).toString();
          } catch (_) {}
        }

        for (final sub in (map['sources'] as List).take(25)) {
          if (sub is! Map) continue;
          final subMap = Map<String, dynamic>.from(sub);
          final srcId = _cleanString(subMap['id'], maxLen: 64);
          final srcName = _cleanString(subMap['name'], maxLen: 120);
          final rawBase = _cleanString(
            subMap['baseUrl'] ?? subMap['base_url'],
            maxLen: 300,
          );
          final lang = _cleanString(subMap['lang'] ?? map['lang'], maxLen: 16);
          if (srcName.isEmpty || rawBase.isEmpty) continue;
          final normalizedId =
              srcId.isNotEmpty ? 'ext_$srcId' : _deriveId(rawBase);
          if (!seenIds.add(normalizedId)) continue;
          try {
            results.add(
              SourceExtensionConfig.fromJson({
                'id': normalizedId,
                'name': srcName,
                'base_url': rawBase,
                'langs': [if (lang.isNotEmpty) lang else 'en'],
                'version': version.isNotEmpty ? version : '1.0.0',
                if (iconUrl != null) 'icon_url': iconUrl,
                'nsfw': nsfw,
                'preset': 'generic',
              }),
            );
          } catch (_) {
            // Skip invalid/SSRF entries safely.
          }
        }
        continue;
      }

      try {
        final cfg = SourceExtensionConfig.fromJson(map);
        if (seenIds.add(cfg.id)) {
          results.add(cfg);
        }
      } catch (_) {
        // Skip invalid/SSRF entries safely.
      }
    }

    return results;
  }

  /// Converts to `CustomSourceConfig` for runtime engine & SQLite persistence.
  CustomSourceConfig toCustomSourceConfig() {
    final mergedSelectors = <String, String>{...selectors};
    if (urlTemplates.isNotEmpty) {
      mergedSelectors['_templates'] = jsonEncode(urlTemplates);
    }
    if (headers.isNotEmpty) {
      mergedSelectors['_headers'] = jsonEncode(headers);
    }
    if (rateLimitMs > 0) {
      mergedSelectors['_rateLimitMs'] = rateLimitMs.toString();
    }
    if (nsfw) {
      mergedSelectors['_nsfw'] = 'true';
    }
    return CustomSourceConfig(
      id: id,
      name: name,
      baseUrl: baseUrl,
      langs: langs,
      description: description,
      preset: preset,
      selectors: mergedSelectors,
      version: version,
      iconUrl: iconUrl,
    );
  }

  static String _deriveId(String baseUrl) {
    final host = Uri.tryParse(baseUrl)?.host ?? 'source';
    final clean = host.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
    return 'ext_$clean';
  }

  static String _cleanString(dynamic value, {required int maxLen}) {
    if (value == null) return '';
    final s = value.toString().replaceAll(RegExp(r'[\r\n\x00]'), ' ').trim();
    return s.length > maxLen ? s.substring(0, maxLen) : s;
  }

  static Map<String, String> _parseTemplates(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, String>{};
    for (final entry in raw.entries) {
      final k = _cleanString(entry.key, maxLen: 32);
      if (!allowedTemplateKeys.contains(k)) continue;
      final v = _cleanString(entry.value, maxLen: 512);
      if (v.isEmpty) continue;
      final lower = v.toLowerCase();
      if (lower.startsWith('javascript:') ||
          lower.startsWith('data:') ||
          v.contains('..')) {
        continue;
      }
      if (lower.startsWith('http://') || lower.startsWith('https://')) {
        try {
          // Validate template URL after replacing placeholders with safe tokens.
          final probe = v
              .replaceAll('{page}', '1')
              .replaceAll('{query}', 'test')
              .replaceAll('{id}', 'sample');
          SecurityGuard.validateExternalUrl(probe);
        } catch (_) {
          continue;
        }
      } else if (!v.startsWith('/')) {
        continue;
      }
      out[k] = v;
    }
    return out;
  }

  static Map<String, String> _parseSelectors(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, String>{};
    for (final entry in raw.entries) {
      if (out.length >= maxSelectors) break;
      final k = _cleanString(entry.key, maxLen: 32);
      if (!allowedSelectorKeys.contains(k)) continue;
      final v = _cleanString(entry.value, maxLen: 300);
      if (v.isNotEmpty) out[k] = v;
    }
    return out;
  }

  static Map<String, String> _parseHeaders(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, String>{};
    for (final entry in raw.entries) {
      if (out.length >= maxHeaders) break;
      final k = _cleanString(entry.key, maxLen: 48);
      final kLower = k.toLowerCase();
      if (k.isEmpty || kLower == 'cookie' || kLower == 'authorization') {
        continue;
      }
      final v = _cleanString(entry.value, maxLen: 300);
      if (v.isNotEmpty) out[k] = v;
    }
    return out;
  }
}
