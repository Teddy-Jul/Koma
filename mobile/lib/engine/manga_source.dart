import '../models/manga.dart';
import '../services/local_db.dart';
import 'custom_source.dart';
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

  final CircuitBreaker breaker = CircuitBreaker();
  final List<MangaSource> _builtin = [
    MangaDexSource(),
    KomikuSource(),
  ];
  final Map<String, MangaSource> _byId = {};
  final List<CustomSourceConfig> _customConfigs = [];
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    for (final src in _builtin) {
      _byId[src.info.id] = src;
    }
    final saved = await LocalDb.instance.getCustomSources();
    for (final map in saved) {
      final cfg = CustomSourceConfig.fromMap(map);
      _customConfigs.add(cfg);
      _byId[cfg.id] = CustomSiteSource(cfg);
    }
    _initialized = true;
  }

  MangaSource? get(String id) => _byId[id];

  List<SourceStatusInfo> listInfos() {
    final result = <SourceStatusInfo>[];
    for (final src in _builtin) {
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
    for (final cfg in _customConfigs) {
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

  List<CustomSourceConfig> getCatalog() => builtinCatalog();

  bool isInstalled(String id) => _byId.containsKey(id);

  Future<void> installCustom(CustomSourceConfig cfg) async {
    _byId[cfg.id] = CustomSiteSource(cfg);
    _customConfigs.removeWhere((c) => c.id == cfg.id);
    _customConfigs.add(cfg);
    await LocalDb.instance.saveCustomSource(cfg.toMap());
  }

  Future<bool> removeCustom(String id) async {
    if (_builtin.any((s) => s.info.id == id)) return false;
    _byId.remove(id);
    _customConfigs.removeWhere((c) => c.id == id);
    await LocalDb.instance.deleteCustomSource(id);
    return true;
  }
}
