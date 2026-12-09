import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_logger.dart';
import '../services/backup_service.dart';
import '../services/local_db.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<Map<String, dynamic>> _logs = [];
  String _levelFilter = 'ALL';
  BackupFolderInfo _folderInfo = const BackupFolderInfo();
  int _intervalHours = 0;
  DateTime? _lastBackupAt;
  bool _backupBusy = false;

  @override
  void initState() {
    super.initState();
    _loadLogs();
    _loadBackupSettings();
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

  Future<void> _loadBackupSettings() async {
    final folder = await BackupService.instance.getFolderInfo();
    final interval = await BackupService.instance.getIntervalHours();
    final last = await BackupService.instance.getLastBackupAt();
    if (!mounted) return;
    setState(() {
      _folderInfo = folder;
      _intervalHours = interval;
      _lastBackupAt = last;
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

  Future<void> _runBackupNow() async {
    setState(() => _backupBusy = true);
    try {
      final fileName = await BackupService.instance.backupNow();
      await _loadBackupSettings();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved $fileName')),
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
      final counts = await BackupService.instance.restoreFromPicker();
      if (counts != null && mounted) {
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

  Widget _buildBackupCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Library Backup',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            'Saves bookmarks, history, read chapters, sources, and settings to a folder on your phone (keeps latest 5 files).',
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
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Auto-Backup'),
              DropdownButton<int>(
                value: BackupService.intervalOptionsHours.contains(_intervalHours)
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
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings & Logs')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          _buildBackupCard(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'App Logs',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.copy, size: 20),
                    tooltip: 'Copy all logs',
                    onPressed: () async {
                      final text = _logs
                          .map((l) =>
                              '[${l['level']}][${l['tag']}] ${l['message']}')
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
            ],
          ),
          const SizedBox(height: 6),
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
