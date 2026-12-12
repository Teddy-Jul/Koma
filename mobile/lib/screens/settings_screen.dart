import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_client.dart';
import '../services/app_logger.dart';
import '../services/backup_service.dart';
import '../services/local_db.dart';
import '../services/notification_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<Map<String, dynamic>> _logs = [];
  List<String> _langs = ['id', 'en'];
  String _readerMode = 'vertical';
  bool _hideNsfw = false;
  BackupFolderInfo _folderInfo = const BackupFolderInfo();
  int _intervalHours = 0;
  DateTime? _lastBackupAt;
  bool _hasBackupPassword = false;
  bool _backupBusy = false;
  final TextEditingController _backendUrlCtrl = TextEditingController();
  final TextEditingController _notifyUrlCtrl = TextEditingController();
  bool _syncBusy = false;
  bool _blockedCheck12h = false;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
    _loadLogs();
    _loadBackupSettings();
    AppLogger.instance.revision.addListener(_loadLogs);
  }

  @override
  void dispose() {
    AppLogger.instance.revision.removeListener(_loadLogs);
    _backendUrlCtrl.dispose();
    _notifyUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    final savedLangs = await LocalDb.instance.getSetting('langs', 'id,en');
    final mode = await LocalDb.instance.getSetting('reader_mode', 'vertical');
    final hideNsfw = await LocalDb.instance.getSetting('hide_nsfw', 'false');
    final backendUrl = await LocalDb.instance.getSetting('backend_url', '');
    final notifyUrl = await LocalDb.instance.getSetting('notify_url', '');
    final blockedCheck12h =
        await LocalDb.instance.getSetting('workmanager_403_enabled', 'false');
    final parsedLangs = savedLangs
        .split(',')
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toList();
    if (!mounted) return;
    _backendUrlCtrl.text = backendUrl;
    _notifyUrlCtrl.text = notifyUrl;
    setState(() {
      _langs = parsedLangs.isNotEmpty ? parsedLangs : ['id', 'en'];
      _readerMode = mode == 'paged' ? 'paged' : 'vertical';
      _hideNsfw = hideNsfw == 'true';
      _blockedCheck12h = blockedCheck12h == 'true';
    });
  }

  Future<void> _toggleLang(String code) async {
    final next = List<String>.from(_langs);
    if (next.contains(code)) {
      if (next.length > 1) {
        next.remove(code);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('At least one language must stay enabled.')),
        );
        return;
      }
    } else {
      next.add(code);
    }
    setState(() => _langs = next);
    await LocalDb.instance.setSetting('langs', next.join(','));
    ApiClient.instance.langsRevision.value++;
  }

  Future<void> _setReaderMode(String mode) async {
    setState(() => _readerMode = mode);
    await LocalDb.instance.setSetting('reader_mode', mode);
  }

  Future<void> _loadLogs() async {
    final rows = await LocalDb.instance.getLogs(level: 'ALL');
    if (mounted) setState(() => _logs = rows);
  }

  Future<void> _loadBackupSettings() async {
    final folder = await BackupService.instance.getFolderInfo();
    final interval = await BackupService.instance.getIntervalHours();
    final last = await BackupService.instance.getLastBackupAt();
    final hasPwd = await BackupService.instance.hasBackupPassword();
    if (!mounted) return;
    setState(() {
      _folderInfo = folder;
      _intervalHours = interval;
      _lastBackupAt = last;
      _hasBackupPassword = hasPwd;
    });
  }

  String _intervalLabel(int hours) {
    switch (hours) {
      case 0:
        return 'Off';
      case 6:
        return 'Every 6 hours';
      case 12:
        return 'Every 12 hours';
      case 24:
        return 'Daily';
      case 168:
        return 'Weekly';
      default:
        return 'Every ${hours}h';
    }
  }

  String _formatLastBackup(DateTime? dt) {
    if (dt == null) return 'Never';
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  Future<void> _pickBackupFolder() async {
    setState(() => _backupBusy = true);
    try {
      final info = await BackupService.instance.pickFolder();
      if (info != null && mounted) {
        setState(() => _folderInfo = info);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup folder set: ${info.name}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not set folder: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<String?> _promptBackupPasswordDialog({
    required String title,
    required String helperText,
    required String confirmLabel,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => _BackupPasswordDialog(
        title: title,
        helperText: helperText,
        confirmLabel: confirmLabel,
      ),
    );
  }

  Future<void> _configureBackupPassword() async {
    final pwd = await _promptBackupPasswordDialog(
      title: _hasBackupPassword
          ? 'Change Backup Password'
          : 'Set Backup Password',
      helperText:
          'Backups are encrypted with AES-256-GCM. Remember this password to restore on another device.',
      confirmLabel: 'Save',
    );
    if (pwd == null || pwd.isEmpty) return;
    await BackupService.instance.setBackupPassword(pwd);
    await _loadBackupSettings();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Backup encryption password saved')),
      );
    }
  }

  Future<void> _runBackupNow() async {
    if (!_hasBackupPassword) {
      final pwd = await _promptBackupPasswordDialog(
        title: 'Set Backup Password',
        helperText:
            'Backups are encrypted with AES-256-GCM so raw data is never exposed. Set a password to continue.',
        confirmLabel: 'Encrypt & Backup',
      );
      if (pwd == null || pwd.isEmpty) return;
      await BackupService.instance.setBackupPassword(pwd);
    }
    setState(() => _backupBusy = true);
    try {
      final fileName = await BackupService.instance.backupNow();
      await _loadBackupSettings();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved encrypted $fileName')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _restoreBackup() async {
    setState(() => _backupBusy = true);
    try {
      final counts = await BackupService.instance.restoreFromPicker(
        onPasswordRequired: () => _promptBackupPasswordDialog(
          title: 'Decrypt Backup',
          helperText: 'Enter the password used to encrypt this backup file.',
          confirmLabel: 'Decrypt & Restore',
        ),
      );
      if (counts != null) {
        await _loadPreferences();
        ApiClient.instance.langsRevision.value++;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Restored ${counts['bookmarks']} bookmarks, ${counts['history']} history, ${counts['read_chapters']} read chapters',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildSectionCard({required Widget child}) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: child,
    );
  }

  Widget _buildLanguageSection() {
    return _buildSectionCard(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Content Languages',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
            ),
            const SizedBox(height: 4),
            Text(
              'Choose which languages appear in Dashboard and update checks.',
              style: TextStyle(fontSize: 12, color: Colors.grey[400]),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  label: const Text('Indonesian (ID)'),
                  selected: _langs.contains('id'),
                  onSelected: (_) => _toggleLang('id'),
                ),
                FilterChip(
                  label: const Text('English (EN)'),
                  selected: _langs.contains('en'),
                  onSelected: (_) => _toggleLang('en'),
                ),
              ],
            ),
            const Divider(height: 22),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Hide NSFW / 18+ Content',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              ),
              subtitle: const Text(
                'Hide adult, ecchi, smut, and 18+ comics from Dashboard and Sources',
                style: TextStyle(fontSize: 12),
              ),
              value: _hideNsfw,
              onChanged: (v) async {
                setState(() => _hideNsfw = v);
                await LocalDb.instance.setSetting('hide_nsfw', v.toString());
                ApiClient.instance.nsfwRevision.value++;
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBackendSyncSection() {
    final fcmReady = (NotificationService.instance.fcmToken ?? '').isNotEmpty;
    return _buildSectionCard(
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
                          if (!mounted) return;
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
                          if (!mounted) return;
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

  Widget _buildReaderSection() {
    return _buildSectionCard(
      child: ListTile(
        leading: const Icon(Icons.chrome_reader_mode_outlined),
        title: const Text('Default Reading Mode'),
        subtitle: Text(
          _readerMode == 'vertical' ? 'Webtoon (Vertical)' : 'Paged',
        ),
        trailing: DropdownButton<String>(
          value: _readerMode,
          underline: const SizedBox.shrink(),
          items: const [
            DropdownMenuItem(value: 'vertical', child: Text('Webtoon')),
            DropdownMenuItem(value: 'paged', child: Text('Paged')),
          ],
          onChanged: (v) {
            if (v != null) _setReaderMode(v);
          },
        ),
      ),
    );
  }

  Widget _buildSavesSection() {
    return _buildSectionCard(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Saves bookmarks, history, read chapters, sources, and settings to your phone (keeps latest 5 files).',
              style: TextStyle(fontSize: 12, color: Colors.grey[400]),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Backup Folder',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      Text(
                        _folderInfo.isConfigured
                            ? (_folderInfo.name ?? 'Selected')
                            : 'Not set',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _backupBusy ? null : _pickBackupFolder,
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('Pick Folder'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Backup Encryption',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      Text(
                        _hasBackupPassword
                            ? 'AES-256-GCM (Password set)'
                            : 'Password not set',
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _backupBusy ? null : _configureBackupPassword,
                  icon: const Icon(Icons.lock_outline, size: 18),
                  label: Text(_hasBackupPassword ? 'Change' : 'Set Password'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Auto-Backup'),
                DropdownButton<int>(
                  value: BackupService.intervalOptionsHours
                          .contains(_intervalHours)
                      ? _intervalHours
                      : 0,
                  underline: const SizedBox.shrink(),
                  items: BackupService.intervalOptionsHours
                      .map(
                        (h) => DropdownMenuItem<int>(
                          value: h,
                          child: Text(_intervalLabel(h)),
                        ),
                      )
                      .toList(),
                  onChanged: _backupBusy
                      ? null
                      : (val) async {
                          if (val == null) return;
                          await BackupService.instance.setIntervalHours(val);
                          if (mounted) setState(() => _intervalHours = val);
                          if (val > 0 && _folderInfo.isConfigured) {
                            await BackupService.instance.checkAndRunAutoBackup();
                            await _loadBackupSettings();
                          }
                        },
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Last backup: ${_formatLastBackup(_lastBackupAt)}',
              style: TextStyle(fontSize: 12, color: Colors.grey[400]),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (_backupBusy || !_folderInfo.isConfigured)
                        ? null
                        : _runBackupNow,
                    icon: const Icon(Icons.save_alt, size: 18),
                    label: const Text('Backup Now'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _backupBusy ? null : _restoreBackup,
                    icon: const Icon(Icons.restore, size: 18),
                    label: const Text('Restore'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrivacySection() {
    return _buildSectionCard(
      child: ListTile(
        leading: const Icon(Icons.cookie_outlined),
        title: const Text('Clear Cookies & Session Cache'),
        subtitle: const Text(
          'Clear cookies for specific sources or exclude sources to keep',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final sources = await ApiClient.instance.getSources();
          if (!mounted) return;
          final selectedIds = sources.map((s) => s.id).toSet();
          final action = await showModalBottomSheet<String>(
            context: context,
            isScrollControlled: true,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, setSheetState) {
                final maxH = MediaQuery.of(ctx).size.height * 0.45;
                return SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Colors.grey[600],
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            const Icon(Icons.cookie_outlined, size: 22),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'Clear Cookies & Cache',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (sources.isNotEmpty)
                              TextButton(
                                onPressed: () => setSheetState(() {
                                  if (selectedIds.length == sources.length) {
                                    selectedIds.clear();
                                  } else {
                                    selectedIds
                                      ..clear()
                                      ..addAll(sources.map((s) => s.id));
                                  }
                                }),
                                child: Text(
                                  selectedIds.length == sources.length
                                      ? 'Uncheck All'
                                      : 'Select All',
                                ),
                              ),
                          ],
                        ),
                        Text(
                          'Checked sources will be cleared. Uncheck sources you want to keep.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey[400],
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (sources.isNotEmpty)
                          ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: maxH),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: sources.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (_, idx) {
                                final s = sources[idx];
                                final checked = selectedIds.contains(s.id);
                                return Material(
                                  color: Theme.of(ctx)
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(12),
                                  child: CheckboxListTile(
                                    dense: true,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    value: checked,
                                    title: Text(
                                      s.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    subtitle: Text(
                                      Uri.tryParse(s.baseUrl)?.host ?? s.baseUrl,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.grey[400],
                                      ),
                                    ),
                                    onChanged: (val) {
                                      setSheetState(() {
                                        if (val == true) {
                                          selectedIds.add(s.id);
                                        } else {
                                          selectedIds.remove(s.id);
                                        }
                                      });
                                    },
                                  ),
                                );
                              },
                            ),
                          ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.redAccent,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                          ),
                          onPressed: sources.isEmpty
                              ? () => Navigator.of(ctx).pop('all')
                              : (selectedIds.isEmpty
                                  ? null
                                  : () => Navigator.of(ctx).pop('selected')),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: Text(
                            sources.isEmpty
                                ? 'Clear All Cookies'
                                : 'Clear Selected (${selectedIds.length})',
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
          if (action == 'all') {
            await ApiClient.instance.clearAllCookies();
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('All WebView and source cookies cleared'),
              ),
            );
          } else if (action == 'selected' && selectedIds.isNotEmpty) {
            await ApiClient.instance.clearCookiesForSources(selectedIds);
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Cleared cookies for ${selectedIds.length} source(s)',
                ),
              ),
            );
          }
        },
      ),
    );
  }

  Widget _buildLogsSection() {
    final errorCount =
        _logs.where((l) => (l['level'] as String?) == 'ERROR').length;
    final warnCount =
        _logs.where((l) => (l['level'] as String?) == 'WARN').length;
    final summary = _logs.isEmpty
        ? 'No logs recorded yet'
        : '${_logs.length} entries ($errorCount errors, $warnCount warnings)';

    return _buildSectionCard(
      child: ListTile(
        leading: const Icon(Icons.receipt_long_outlined),
        title: const Text('App Logs'),
        subtitle: Text(summary),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const _AppLogsScreen()),
          );
        },
      ),
    );
  }

  Widget _buildAboutSection() {
    return _buildSectionCard(
      child: const ListTile(
        leading: Icon(Icons.info_outline),
        title: Text('Koma'),
        subtitle: Text('Version 1.0.1'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
        children: [
          _sectionHeader('Language'),
          _buildLanguageSection(),
          _sectionHeader('Reader'),
          _buildReaderSection(),
          _sectionHeader('Saves & Backup'),
          _buildSavesSection(),
          _sectionHeader('Bookmark Update Server (Optional)'),
          _buildBackendSyncSection(),
          _sectionHeader('Privacy & Cookies'),
          _buildPrivacySection(),
          _sectionHeader('Logs & Diagnostics'),
          _buildLogsSection(),
          _sectionHeader('About'),
          _buildAboutSection(),
        ],
      ),
    );
  }
}

class _AppLogsScreen extends StatefulWidget {
  const _AppLogsScreen();

  @override
  State<_AppLogsScreen> createState() => _AppLogsScreenState();
}

class _AppLogsScreenState extends State<_AppLogsScreen> {
  List<Map<String, dynamic>> _logs = [];
  String _levelFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _loadLogs();
    AppLogger.instance.revision.addListener(_loadLogs);
  }

  @override
  void dispose() {
    AppLogger.instance.revision.removeListener(_loadLogs);
    super.dispose();
  }

  Future<void> _loadLogs() async {
    final rows = await LocalDb.instance.getLogs(level: _levelFilter);
    if (mounted) setState(() => _logs = rows);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('App Logs'),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy, size: 20),
            tooltip: 'Copy all logs',
            onPressed: () async {
              final text = _logs
                  .map((l) => '[${l['level']}][${l['tag']}] ${l['message']}')
                  .join('\n');
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Logs copied')),
                );
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep, size: 20),
            tooltip: 'Clear logs',
            onPressed: () async {
              await LocalDb.instance.clearLogs();
              await _loadLogs();
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Wrap(
            spacing: 6,
            children: ['ALL', 'ERROR', 'WARN', 'INFO'].map((lvl) {
              return ChoiceChip(
                label: Text(lvl),
                selected: _levelFilter == lvl,
                onSelected: (_) {
                  setState(() => _levelFilter = lvl);
                  _loadLogs();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          if (_logs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('No logs recorded yet.')),
            )
          else
            ..._logs.map((log) {
              final level = log['level'] as String? ?? 'INFO';
              final color = level == 'ERROR'
                  ? Colors.redAccent
                  : level == 'WARN'
                      ? Colors.amber
                      : Colors.lightBlueAccent;
              final ts = DateTime.fromMillisecondsSinceEpoch(
                log['created_at'] as int? ?? 0,
              ).toLocal().toString().substring(11, 19);

              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '[$level]',
                          style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${log['tag']} • $ts',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      log['message'] as String? ?? '',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _BackupPasswordDialog extends StatefulWidget {
  final String title;
  final String helperText;
  final String confirmLabel;

  const _BackupPasswordDialog({
    required this.title,
    required this.helperText,
    required this.confirmLabel,
  });

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final TextEditingController _ctrl = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.helperText,
            style: TextStyle(fontSize: 12, color: Colors.grey[400]),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            obscureText: _obscure,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Backup Password',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure ? Icons.visibility : Icons.visibility_off,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final val = _ctrl.text.trim();
            if (val.isEmpty) return;
            Navigator.pop(context, val);
          },
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
