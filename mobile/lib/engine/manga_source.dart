import 'dart:convert';

import '../models/manga.dart';
import '../services/app_logger.dart';
import '../services/local_db.dart';
import 'custom_source.dart';
import 'http_client.dart';
import 'komiku_source.dart';
import 'mangadex_source.dart';
import 'security.dart';

abstract class MangaSource {
  SourceStatusInfo get info;

  Map<String, String> get imageHeaders => const {
        'User-Agent': 'KomaReader/1.0',
      };

  Future<List<MangaSummary>> getLatest(int page, List<String> langs);
  Future<List<MangaSummary>> search(String query, int page, List<String> langs);
  Future<MangaDetail> getMangaDetails(String mangaId, List<String> langs);
  Future<ChapterPages> getChapterPages(String chapterId, {String? mangaId});
}

class SourceRegistry {
  SourceRegistry._();
  static final SourceRegistry instance = SourceRegistry._();

  static const String officialRepoUrl =
      'https://raw.githubusercontent.com/Teddy-Jul/Koma/main/extensions.json';

  final CircuitBreaker breaker = CircuitBreaker();
  final Map<String, MangaSource> _byId = {};
  final List<CustomSourceConfig> _installedConfigs = [];
  List<CustomSourceConfig> _remoteCatalog = [];
  bool _initialized = false;

  MangaSource _instantiate(CustomSourceConfig cfg) {
    if (cfg.id == 'mangadex') return MangaDexSource();
    if (cfg.id == 'komiku') return KomikuSource();
    return CustomSiteSource(cfg);
  }

  Future<void> init() async {
    if (_initialized) return;
    final catalogById = {for (final c in builtinCatalog()) c.id: c};
    final saved = await LocalDb.instance.getCustomSources();
    for (final map in saved) {
      var cfg = CustomSourceConfig.fromMap(map);
      // Auto-migrate known catalog entries when URLs or selectors are updated
      final latestCatalog = catalogById[cfg.id];
      if (latestCatalog != null &&
          (latestCatalog.baseUrl != cfg.baseUrl ||
              latestCatalog.toMap()['preset'] != cfg.toMap()['preset'])) {
        cfg = latestCatalog;
        await LocalDb.instance.saveCustomSource(cfg.toMap());
      }
      _installedConfigs.add(cfg);
      _byId[cfg.id] = _instantiate(cfg);
    }
    _initialized = true;
  }

  MangaSource? get(String id) => _byId[id];

  List<SourceStatusInfo> listInfos() {
    final result = <SourceStatusInfo>[];
    for (final cfg in _installedConfigs) {
      final src = _byId[cfg.id];
      if (src != null) {
        final i = src.info;
        result.add(
          SourceStatusInfo(
            id: i.id,
            name: i.name,
            baseUrl: i.baseUrl,
            langs: i.langs,
            description: i.description,
            enabled: i.enabled,
            pausedReason: breaker.isTripped(i.id),
          ),
        );
      }
    }
    return result;
  }

  List<MangaSource> enabledForLangs(List<String> langs) {
    return _byId.values.where((src) {
      if (!src.info.enabled) return false;
      if (langs.isEmpty) return true;
      return src.info.langs.any(
        (sl) => langs.any((ul) => ul.toLowerCase() == sl.toLowerCase()),
      );
    }).toList();
  }

  List<CustomSourceConfig> getCatalog() {
    final merged = <String, CustomSourceConfig>{
      for (final c in builtinCatalog()) c.id: c,
      for (final c in _remoteCatalog) c.id: c,
    };
    return merged.values.toList();
  }

  Future<void> refreshRemoteCatalog() async {
    final savedRepos = await LocalDb.instance.getSetting('extension_repos', '');
    final repoUrls = <String>[
      officialRepoUrl,
      ...savedRepos
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty),
    ];

    final loaded = <CustomSourceConfig>[];
    for (final repoUrl in repoUrls) {
      try {
        final uri = SecurityGuard.validateExternalUrl(repoUrl);
        final res = await AppHttpClient.instance.client
            .get(uri)
            .timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) continue;
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final list = data['extensions'] as List<dynamic>? ?? [];
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            loaded.add(CustomSourceConfig.fromJson(item));
          }
        }
      } catch (e) {
        AppLogger.instance.warn('REPO', 'Failed to fetch repo $repoUrl: $e');
      }
    }

    if (loaded.isNotEmpty) {
      _remoteCatalog = loaded;
      // Update any already-installed sources if the remote repo has newer URLs/selectors
      for (final cfg in loaded) {
        if (_byId.containsKey(cfg.id)) {
          _byId[cfg.id] = _instantiate(cfg);
          _installedConfigs.removeWhere((c) => c.id == cfg.id);
          _installedConfigs.add(cfg);
          await LocalDb.instance.saveCustomSource(cfg.toMap());
        }
      }
    }
  }

  bool isInstalled(String id) => _byId.containsKey(id);

  Future<void> installCustom(CustomSourceConfig cfg) async {
    _byId[cfg.id] = _instantiate(cfg);
    _installedConfigs.removeWhere((c) => c.id == cfg.id);
    _installedConfigs.add(cfg);
    await LocalDb.instance.saveCustomSource(cfg.toMap());
  }

  Future<bool> removeCustom(String id) async {
    final existed = _byId.remove(id) != null;
    _installedConfigs.removeWhere((c) => c.id == id);
    await LocalDb.instance.deleteCustomSource(id);
    return existed;
  }
}
