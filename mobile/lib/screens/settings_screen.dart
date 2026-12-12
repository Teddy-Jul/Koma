import 'package:flutter/material.dart';

import 'settings/app_logs_section.dart';
import 'settings/backup_section.dart';
import 'settings/notification_sync_section.dart';
import 'settings/preferences_section.dart';
import 'settings/privacy_section.dart';
import 'settings/settings_section_card.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: const [
          PreferencesSection(),
          SettingsSectionHeader('Saves & Backup'),
          BackupSection(),
          SettingsSectionHeader('Bookmark Update Server (Optional)'),
          NotificationSyncSection(),
          SettingsSectionHeader('Privacy & Cookies'),
          PrivacySection(),
          SettingsSectionHeader('Logs & Diagnostics'),
          AppLogsSection(),
          SettingsSectionHeader('About'),
          SettingsSectionCard(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Koma'),
              subtitle: Text('Version 1.0.1'),
            ),
          ),
        ],
      ),
    );
  }
}
