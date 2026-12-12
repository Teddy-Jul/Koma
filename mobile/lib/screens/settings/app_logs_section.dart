import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_logger.dart';
import '../../services/local_db.dart';
import 'settings_section_card.dart';

class AppLogsSection extends StatefulWidget {
  const AppLogsSection({super.key});

  @override
  State<AppLogsSection> createState() => _AppLogsSectionState();
}

class _AppLogsSectionState extends State<AppLogsSection> {
  List<Map<String, dynamic>> _logs = [];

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
    final rows = await LocalDb.instance.getLogs(level: 'ALL');
    if (mounted) setState(() => _logs = rows);
  }

  @override
  Widget build(BuildContext context) {
    final errorCount =
        _logs.where((l) => (l['level'] as String?) == 'ERROR').length;
    final warnCount =
        _logs.where((l) => (l['level'] as String?) == 'WARN').length;
    final summary = _logs.isEmpty
        ? 'No logs recorded yet'
        : '${_logs.length} entries ($errorCount errors, $warnCount warnings)';

    return SettingsSectionCard(
      child: ListTile(
        leading: const Icon(Icons.receipt_long_outlined),
        title: const Text('App Logs'),
        subtitle: Text(summary),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const AppLogsScreen()),
          );
        },
      ),
    );
  }
}

class AppLogsScreen extends StatefulWidget {
  const AppLogsScreen({super.key});

  @override
  State<AppLogsScreen> createState() => _AppLogsScreenState();
}

class _AppLogsScreenState extends State<AppLogsScreen> {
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
