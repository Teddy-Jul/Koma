import 'package:flutter/material.dart';

import 'settings/app_logs_section.dart';
import 'settings/backup_section.dart';
import 'settings/notification_sync_section.dart';
import 'settings/preferences_section.dart';
import 'settings/privacy_section.dart';
import 'settings/settings_section_card.dart';
import 'sources/extension_repos_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const PreferencesSection(),
          const SettingsSectionHeader('Extensions'),
          SettingsSectionCard(
            child: ListTile(
              leading: const Icon(Icons.extension_outlined),
              title: const Text('Extension Repositories'),
              subtitle: const Text('Add or remove in-app source repositories'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ExtensionReposScreen()),
              ),
            ),
          ),
          const SettingsSectionHeader('Saves & Backup'),
          const BackupSection(),
          const SettingsSectionHeader('Bookmark Update Server (Optional)'),
          const NotificationSyncSection(),
          const SettingsSectionHeader('Privacy & Cookies'),
          const PrivacySection(),
          const SettingsSectionHeader('Logs & Diagnostics'),
          const AppLogsSection(),
          const SettingsSectionHeader('About'),
          const SettingsSectionCard(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Koma'),
              subtitle: Text('Version 1.1.0'),
            ),
          ),
        ],
      ),
    );
  }
}
