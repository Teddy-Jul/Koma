import '../models/manga.dart';
import '../services/local_db.dart';
import 'custom_source.dart';
import 'security.dart';

abstract class MangaSource {
  SourceStatusInfo get info;

  Map<String, String> get imageHeaders => const {
        'User-Agent': 'KomaReader/1.0',
      };

  void clearCachedCookies() {}

  String activeSort = 'Default';
  String activeType = 'All';

  List<String> availableSortsFor(List<MangaSummary> items) => <String>[
        'Default',
        if (items.any((m) => m.latestChapter != null && m.latestChapter!.isNotEmpty))
          'Last Updated',
        if (items.any((m) => m.chapterNumber > 0)) 'Most Chapters',
      ];

  bool hasServerSort(String sort) => false;
  bool hasServerType(String type) => false;

  Future<List<MangaSummary>> getLatest(int page, List<String> langs);
  Future<List<MangaSummary>> search(String query, int page, List<String> langs);
  Future<MangaDetail> getMangaDetails(
    String mangaId,
    List<String> langs, {
    void Function(MangaDetail partial)? onChaptersUpdated,
  });
  Future<ChapterPages> getChapterPages(String chapterId, {String? mangaId});
}

class SourceRegistry {
  SourceRegistry._();
  static final SourceRegistry instance = SourceRegistry._();

  final CircuitBreaker breaker = CircuitBreaker();
  final Map<String, MangaSource> _byId = {};
  final List<CustomSourceConfig> _installedConfigs = [];
  bool _initialized = false;

  MangaSource _instantiate(CustomSourceConfig cfg) => CustomSiteSource(cfg);

  Future<void> init() async {
    if (_initialized) return;
    final saved = await LocalDb.instance.getCustomSources();
    for (final map in saved) {
      final cfg = CustomSourceConfig.fromMap(map);
      _installedConfigs.add(cfg);
      _byId[cfg.id] = _instantiate(cfg);
    }
    _initialized = true;
  }

  MangaSource? get(String id) => _byId[id];

  void clearAllCachedCookies() {
    for (final src in _byId.values) {
      src.clearCachedCookies();
    }
  }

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
