import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../engine/custom_source.dart';
import '../engine/http_client.dart';
import '../engine/manga_source.dart';
import '../engine/security.dart';
import '../models/manga.dart';
import 'api_client.dart';
import 'app_logger.dart';
import 'local_db.dart';

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    try {
      const androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidSettings);
      await _plugin.initialize(initSettings);

      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.requestNotificationsPermission();
      _initialized = true;
      LocalDb.instance.libraryRevision.addListener(_onLibraryChanged);
      AppLogger.instance.info('NOTIFY', 'Notification service initialized');
    } catch (e) {
      AppLogger.instance.error('NOTIFY', 'Notification init failed', e);
    }
  }

  Future<void> showUpdateNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_initialized) await init();
    try {
      const androidDetails = AndroidNotificationDetails(
        'manga_updates',
        'Manga Updates',
        channelDescription: 'Notifications when bookmarked manga get new chapters',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );
      await _plugin.show(
        id,
        title,
        body,
        const NotificationDetails(android: androidDetails),
      );
    } catch (e) {
      AppLogger.instance.error('NOTIFY', 'Failed to show notification', e);
    }
  }

  /// Checks all bookmarked manga for newer chapters and notifies if found.
  /// Returns the number of updated manga found.
  Future<int> checkBookmarkUpdates({List<String> langs = const ['id', 'en']}) async {
    int updatesCount = 0;
    try {
      final bookmarks = await LocalDb.instance.getBookmarks();
      if (bookmarks.isEmpty) return 0;

      for (final bm in bookmarks) {
        try {
          final detail = await ApiClient.instance.getMangaDetail(
            sourceId: bm.sourceId,
            mangaId: bm.mangaId,
            langs: langs,
            forceRefresh: true,
          );
          if (detail.chapters.isEmpty) continue;
          final latest = detail.chapters.first;
          final latestNum = double.tryParse(latest.number) ?? 0.0;

          if (latestNum > bm.lastChapterNumber) {
            updatesCount++;
            await LocalDb.instance.upsertBookmark(
              BookmarkItem(
                mangaId: bm.mangaId,
                sourceId: bm.sourceId,
                sourceName: bm.sourceName,
                title: bm.title,
                coverUrl: bm.coverUrl,
                lastKnownChapter: 'Ch. ${latest.number}',
                lastChapterNumber: latestNum,
                updatedAt: DateTime.now().millisecondsSinceEpoch,
              ),
            );
            await showUpdateNotification(
              id: bm.mangaId.hashCode,
              title: 'New Chapter: ${bm.title}',
              body: 'Chapter ${latest.number} is now available on ${bm.sourceName}',
            );
            AppLogger.instance.info(
              'UPDATES',
              'New chapter for ${bm.title}: Ch. ${latest.number}',
            );
          }
        } catch (e) {
          AppLogger.instance.warn(
            'UPDATES',
            'Skipped update check for ${bm.title}: $e',
          );
        }
      }
    } catch (e) {
      AppLogger.instance.error('UPDATES', 'Bookmark update check failed', e);
    }
    return updatesCount;
  }

  void _onLibraryChanged() {
    syncBookmarksToBackend().catchError((_) => null);
  }

  /// Sync all Library bookmarks (both grouped and ungrouped) to the optional
  /// external update-checker backend so it can push notifications when new
  /// chapters are released.
  Future<int?> syncBookmarksToBackend({bool throwOnError = false}) async {
    try {
      final rawBackend =
          (await LocalDb.instance.getSetting('backend_url', '')).trim();
      final rawNotify =
          (await LocalDb.instance.getSetting('notify_url', '')).trim();
      if (rawBackend.isEmpty || rawNotify.isEmpty) return null;

      final backendUri = SecurityGuard.validateExternalUrl(
        rawBackend.endsWith('/')
            ? rawBackend.substring(0, rawBackend.length - 1)
            : rawBackend,
      );
      SecurityGuard.validateExternalUrl(rawNotify);

      var deviceId =
          (await LocalDb.instance.getSetting('device_id', '')).trim();
      if (deviceId.isEmpty) {
        deviceId = 'koma_${DateTime.now().millisecondsSinceEpoch}';
        await LocalDb.instance.setSetting('device_id', deviceId);
      }

      await SourceRegistry.instance.init();
      final bookmarks = await LocalDb.instance.getBookmarks();
      final items = <Map<String, dynamic>>[];
      for (final bm in bookmarks) {
        final src = SourceRegistry.instance.get(bm.sourceId);
        if (src is! CustomSiteSource) continue;
        final detailUrl = src.resolveDetailUrl(bm.mangaId);
        if (detailUrl.isEmpty) continue;
        items.add({
          'source_id': bm.sourceId,
          'manga_id': bm.mangaId,
          'title': bm.title,
          'detail_url': detailUrl,
          'last_chapter_number': bm.lastChapterNumber,
        });
      }

      final syncUri = Uri.parse('${backendUri.toString()}/api/subscriptions/sync');
      final res = await AppHttpClient.instance.client
          .post(
            syncUri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'device_id': deviceId,
              'notify_url': rawNotify,
              'items': items,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('HTTP ${res.statusCode}: ${res.body}');
      }
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final synced = (decoded['synced'] as num?)?.toInt() ?? items.length;
      AppLogger.instance.info(
        'SYNC',
        'Synced $synced bookmark(s) to update backend',
      );
      return synced;
    } catch (e) {
      AppLogger.instance.warn('SYNC', 'Backend bookmark sync failed: $e');
      if (throwOnError) rethrow;
      return null;
    }
  }
}
