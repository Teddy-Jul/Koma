import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_client.dart';
import '../services/app_logger.dart';
import '../services/local_db.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _urlCtrl = TextEditingController();
  List<Map<String, dynamic>> _logs = [];
  String _levelFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = ApiClient.instance.baseUrl;
    _loadLogs();
    AppLogger.instance.revision.addListener(_loadLogs);
  }

  @override
  void dispose() {
    AppLogger.instance.revision.removeListener(_loadLogs);
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLogs() async {
    final rows = await LocalDb.instance.getLogs(level: _levelFilter);
    if (mounted) setState(() => _logs = rows);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings & Logs')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          const Text(
            'Rust Backend Server URL',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _urlCtrl,
                  decoration: const InputDecoration(
                    hintText: 'http://10.0.2.2:3001',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () async {
                  await ApiClient.instance.setBaseUrl(_urlCtrl.text);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Backend URL saved')),
                    );
                  }
                },
                child: const Text('Save'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Use http://10.0.2.2:3001 on Android Emulator, or your PC LAN IP (e.g. http://192.168.1.10:3001) on a physical phone.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const Divider(height: 28),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'App Logs (Crash-Proof Diagnostics)',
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
