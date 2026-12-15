import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import 'engine/webview_fetcher.dart';
import 'screens/dashboard_screen.dart';
import 'screens/library_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/sources_screen.dart';
import 'services/api_client.dart';
import 'services/app_logger.dart';
import 'services/backup_service.dart';
import 'services/local_db.dart';
import 'services/notification_service.dart';
import 'services/privacy_service.dart';

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    PaintingBinding.instance.imageCache.maximumSize = 80;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 64 * 1024 * 1024;
    unawaited(PrivacyService.instance.pruneAppCache());

    // Clear previous session logs so Settings -> Logs starts fresh each launch
    await LocalDb.instance.clearLogs();

    // Catch Flutter framework errors without crashing the app
    FlutterError.onError = (details) {
      AppLogger.instance.error(
        'FLUTTER',
        details.exceptionAsString(),
        details.stack,
      );
    };

    // Catch platform/async errors without force-closing
    PlatformDispatcher.instance.onError = (error, stack) {
      AppLogger.instance.error('PLATFORM', error.toString(), stack);
      return true;
    };

    await ApiClient.instance.init();
    await NotificationService.instance.init();

    runApp(const KomikReaderApp());
  }, (error, stack) {
    AppLogger.instance.error('ZONE', error.toString(), stack);
  });
}

class KomikReaderApp extends StatelessWidget {
  const KomikReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Koma',
      navigatorKey: WebViewFetcher.navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0E0F12),
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  Timer? _autoBackupTimer;

  final List<Widget> _pages = const [
    DashboardScreen(),
    LibraryScreen(),
    SourcesScreen(),
    SettingsScreen(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(BackupService.instance.checkAndRunAutoBackup());
    _autoBackupTimer = Timer.periodic(
      const Duration(minutes: 30),
      (_) => unawaited(BackupService.instance.checkAndRunAutoBackup()),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(BackupService.instance.checkAndRunAutoBackup());
    }
  }

  @override
  void dispose() {
    _autoBackupTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.bookmarks_outlined),
            selectedIcon: Icon(Icons.bookmarks),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.extension_outlined),
            selectedIcon: Icon(Icons.extension),
            label: 'Sources',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
