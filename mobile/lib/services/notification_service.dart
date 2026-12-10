import 'package:flutter_local_notifications/flutter_local_notifications.dart';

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
}
