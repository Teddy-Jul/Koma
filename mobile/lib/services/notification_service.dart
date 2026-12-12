import 'dart:convert';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import '../engine/custom_source.dart';
import '../engine/http_client.dart';
import '../engine/manga_source.dart';
import '../engine/security.dart';
import '../engine/webview_fetcher.dart';
import '../models/manga.dart';
import '../screens/manga_detail_screen.dart';
import 'api_client.dart';
import 'app_logger.dart';
import 'local_db.dart';

const String _kBlockedCheckTask = 'koma_blocked_403_check';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

@pragma('vm:entry-point')
void _workmanagerCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      await NotificationService.instance.init(background: true);
      final savedLangs = await LocalDb.instance.getSetting('langs', 'id,en');
      final langs = savedLangs
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final blocked = await NotificationService.instance.fetchBlockedDetailUrls();
      await NotificationService.instance.checkBookmarkUpdates(
        langs: langs.isNotEmpty ? langs : const ['id', 'en'],
        onlyDetailUrls: blocked.isNotEmpty ? blocked : null,
      );
    } catch (_) {}
    return true;
  });
}

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  String? _fcmToken;

  String? get fcmToken => _fcmToken;

  Future<void> init({bool background = false}) async {
    if (_initialized) return;
    try {
      const androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidSettings);
      await _plugin.initialize(initSettings);

      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (!background) {
        await androidPlugin?.requestNotificationsPermission();
      }
      _initialized = true;

      if (!background) {
        LocalDb.instance.libraryRevision.addListener(_onLibraryChanged);
        await _initFcm();
        await _initWorkmanager();
      }
      AppLogger.instance.info('NOTIFY', 'Notification service initialized');
    } catch (e) {
      AppLogger.instance.error('NOTIFY', 'Notification init failed', e);
    }
  }

  Future<void> _initFcm() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(
        _firebaseMessagingBackgroundHandler,
      );
      final fm = FirebaseMessaging.instance;
      await fm.requestPermission();
      _fcmToken = await fm.getToken();
      fm.onTokenRefresh.listen((token) {
        _fcmToken = token;
        syncBookmarksToBackend().catchError((_) => null);
      });
      FirebaseMessaging.onMessage.listen((msg) {
        final notif = msg.notification;
        final title = notif?.title ?? msg.data['title']?.toString() ?? 'Koma';
        final body = notif?.body ?? 'New chapter available';
        showUpdateNotification(
          id: msg.hashCode,
          title: title,
          body: body,
        );
      });
      FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);
      final initial = await fm.getInitialMessage();
      if (initial != null) {
        _handleNotificationTap(initial);
      }
      if (_fcmToken != null && _fcmToken!.isNotEmpty) {
        syncBookmarksToBackend().catchError((_) => null);
      }
    } catch (e) {
      AppLogger.instance.warn('FCM', 'Firebase Messaging init skipped: $e');
    }
  }

  void _handleNotificationTap(RemoteMessage msg) {
    final sourceId = msg.data['source_id']?.toString() ?? '';
    final mangaId = msg.data['manga_id']?.toString() ?? '';
    final title = msg.data['title']?.toString() ?? 'Manga';
    if (sourceId.isEmpty || mangaId.isEmpty) return;
    WebViewFetcher.navigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (_) => MangaDetailScreen(
          sourceId: sourceId,
          mangaId: mangaId,
          initialTitle: title,
          initialCover: '',
        ),
      ),
    );
  }

  Future<void> _initWorkmanager() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await Workmanager().initialize(_workmanagerCallbackDispatcher);
      final enabled =
          await LocalDb.instance.getSetting('workmanager_403_enabled', 'false');
      await setBlockedCheckEnabled(enabled == 'true');
    } catch (e) {
      AppLogger.instance.warn('WORKMANAGER', 'Workmanager init skipped: $e');
    }
  }

  Future<void> setBlockedCheckEnabled(bool enabled) async {
    await LocalDb.instance
        .setSetting('workmanager_403_enabled', enabled.toString());
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      if (enabled) {
        await Workmanager().registerPeriodicTask(
          _kBlockedCheckTask,
          _kBlockedCheckTask,
          frequency: const Duration(hours: 12),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
      } else {
        await Workmanager().cancelByUniqueName(_kBlockedCheckTask);
      }
    } catch (e) {
      AppLogger.instance.warn('WORKMANAGER', 'Failed to update schedule: $e');
    }
  }

  Future<Set<String>> fetchBlockedDetailUrls() async {
    try {
      final rawBackend =
          (await LocalDb.instance.getSetting('backend_url', '')).trim();
      final deviceId =
          (await LocalDb.instance.getSetting('device_id', '')).trim();
      if (rawBackend.isEmpty || deviceId.isEmpty) return {};
      final cleanBase = rawBackend.endsWith('/')
          ? rawBackend.substring(0, rawBackend.length - 1)
          : rawBackend;
      final uri = SecurityGuard.validateExternalUrl(
        '$cleanBase/api/subscriptions/blocked?device_id=${Uri.encodeQueryComponent(deviceId)}',
      );
      final res = await AppHttpClient.instance.client
          .get(uri)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode < 200 || res.statusCode >= 300) return {};
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      return (decoded['blocked_urls'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toSet();
    } catch (_) {
      return {};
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

  /// Checks bookmarked manga for newer chapters and notifies if found.
  /// When [onlyDetailUrls] is provided, only checks bookmarks matching those URLs.
  /// Returns the number of updated manga found.
  Future<int> checkBookmarkUpdates({
    List<String> langs = const ['id', 'en'],
    Set<String>? onlyDetailUrls,
  }) async {
    int updatesCount = 0;
    try {
      await SourceRegistry.instance.init();
      final bookmarks = await LocalDb.instance.getBookmarks();
      if (bookmarks.isEmpty) return 0;

      for (final bm in bookmarks) {
        if (onlyDetailUrls != null && onlyDetailUrls.isNotEmpty) {
          final src = SourceRegistry.instance.get(bm.sourceId);
          final detailUrl =
              src is CustomSiteSource ? src.resolveDetailUrl(bm.mangaId) : '';
          if (!onlyDetailUrls.contains(detailUrl)) continue;
        }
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
      final hasFcm = _fcmToken != null && _fcmToken!.isNotEmpty;
      if (rawBackend.isEmpty || (rawNotify.isEmpty && !hasFcm)) return null;

      final backendUri = SecurityGuard.validateExternalUrl(
        rawBackend.endsWith('/')
            ? rawBackend.substring(0, rawBackend.length - 1)
            : rawBackend,
      );
      if (rawNotify.isNotEmpty) {
        SecurityGuard.validateExternalUrl(rawNotify);
      }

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
              if (hasFcm) 'fcm_token': _fcmToken,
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
