import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/backup_service.dart';
import '../../services/source_catalog_service.dart';
import 'settings_section_card.dart';

class BackupSection extends StatefulWidget {
  const BackupSection({super.key});

  @override
  State<BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends State<BackupSection> {
  BackupFolderInfo _folderInfo = const BackupFolderInfo();
  int _intervalHours = 0;
  DateTime? _lastBackupAt;
  bool _hasBackupPassword = false;
  bool _backupBusy = false;

  @override
  void initState() {
    super.initState();
    _loadBackupSettings();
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
        return 'Off';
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
        ApiClient.instance.langsRevision.value++;
        SourceCatalogService.instance.sourcesRevision.value++;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Restored ${counts['bookmarks']} bookmarks, ${counts['history']} history, ${counts['read_chapters']} read chapters, ${counts['custom_sources'] ?? 0} sources',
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

  @override
  Widget build(BuildContext context) {
    return SettingsSectionCard(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Saves library, history, read chapters, sources, Render URL, and settings to your phone (keeps latest 5 files).',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const SizedBox(height: 12),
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
                            await BackupService.instance
                                .checkAndRunAutoBackup();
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
