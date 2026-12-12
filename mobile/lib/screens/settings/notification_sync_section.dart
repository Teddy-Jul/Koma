import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/local_db.dart';
import '../../services/notification_service.dart';
import 'settings_section_card.dart';

class NotificationSyncSection extends StatefulWidget {
  const NotificationSyncSection({super.key});

  @override
  State<NotificationSyncSection> createState() =>
      _NotificationSyncSectionState();
}

class _NotificationSyncSectionState extends State<NotificationSyncSection> {
  final TextEditingController _backendUrlCtrl = TextEditingController();
  final TextEditingController _notifyUrlCtrl = TextEditingController();
  bool _syncBusy = false;
  bool _blockedCheck12h = false;

  @override
  void initState() {
    super.initState();
    _load();
    ApiClient.instance.langsRevision.addListener(_load);
  }

  @override
  void dispose() {
    ApiClient.instance.langsRevision.removeListener(_load);
    _backendUrlCtrl.dispose();
    _notifyUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final backendUrl = await LocalDb.instance.getSetting('backend_url', '');
    final notifyUrl = await LocalDb.instance.getSetting('notify_url', '');
    final blockedCheck12h =
        await LocalDb.instance.getSetting('workmanager_403_enabled', 'false');
    if (!mounted) return;
    _backendUrlCtrl.text = backendUrl;
    _notifyUrlCtrl.text = notifyUrl;
    setState(() => _blockedCheck12h = blockedCheck12h == 'true');
  }

  @override
  Widget build(BuildContext context) {
    final fcmReady = (NotificationService.instance.fcmToken ?? '').isNotEmpty;
    return SettingsSectionCard(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  fcmReady ? Icons.notifications_active : Icons.notifications_off,
                  size: 16,
                  color: fcmReady ? Colors.tealAccent : Colors.orangeAccent,
                ),
                const SizedBox(width: 6),
                Text(
                  fcmReady
                      ? 'FCM Direct Push: Active'
                      : 'FCM Direct Push: Not initialized',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: fcmReady ? Colors.tealAccent : Colors.orangeAccent,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Sync all Library bookmarks (grouped or ungrouped) so your Render backend sends direct Koma push notifications when new chapters release.',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _backendUrlCtrl,
              decoration: const InputDecoration(
                labelText: 'Backend URL (Render)',
                hintText: 'https://koma-o19g.onrender.com',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notifyUrlCtrl,
              decoration: const InputDecoration(
                labelText: 'Fallback Notification URL (Optional)',
                hintText: 'https://ntfy.sh/koma-yourname',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: _syncBusy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
                label: const Text('Save & Sync Bookmarks'),
                onPressed: _syncBusy
                    ? null
                    : () async {
                        setState(() => _syncBusy = true);
                        try {
                          await LocalDb.instance.setSetting(
                            'backend_url',
                            _backendUrlCtrl.text.trim(),
                          );
                          await LocalDb.instance.setSetting(
                            'notify_url',
                            _notifyUrlCtrl.text.trim(),
                          );
                          final count = await NotificationService.instance
                              .syncBookmarksToBackend(throwOnError: true);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                count == null
                                    ? 'Saved (enter Backend URL to enable sync).'
                                    : 'Synced $count bookmark(s) to server!',
                              ),
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Sync failed: $e')),
                          );
                        } finally {
                          if (mounted) setState(() => _syncBusy = false);
                        }
                      },
              ),
            ),
            const Divider(height: 22),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Check 403-Blocked Sites (Every 12h)',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
              subtitle: const Text(
                'Run a lightweight 12-hour check on-device only for bookmarks blocked (403) on the server',
                style: TextStyle(fontSize: 12),
              ),
              value: _blockedCheck12h,
              onChanged: (v) async {
                setState(() => _blockedCheck12h = v);
                await NotificationService.instance.setBlockedCheckEnabled(v);
              },
            ),
          ],
        ),
      ),
    );
  }
}
