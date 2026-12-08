import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({super.key});

  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> {
  List<SourceStatusInfo> _installed = [];
  List<CatalogSourceItem> _catalog = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        ApiClient.instance.getSources(),
        ApiClient.instance.getCatalog(),
      ]);
      if (mounted) {
        setState(() {
          _installed = results[0] as List<SourceStatusInfo>;
          _catalog = results[1] as List<CatalogSourceItem>;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _showAddUrlDialog() async {
    final urlCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    String selectedLang = 'id';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Add Website by URL'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Website URL',
                  hintText: 'https://komiku.org',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Display Name (optional)',
                  hintText: 'Komiku Org',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Language: '),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('ID'),
                    selected: selectedLang == 'id',
                    onSelected: (_) => setModalState(() => selectedLang = 'id'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('EN'),
                    selected: selectedLang == 'en',
                    onSelected: (_) => setModalState(() => selectedLang = 'en'),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || urlCtrl.text.trim().isEmpty) return;

    try {
      await ApiClient.instance.addCustomUrl(
        url: urlCtrl.text.trim(),
        name: nameCtrl.text.trim(),
        langs: [selectedLang],
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Website added & auto-detected!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to add website: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sources & Extensions'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_link),
            tooltip: 'Add website by URL',
            onPressed: _showAddUrlDialog,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      const SizedBox(height: 10),
                      FilledButton(onPressed: _load, child: const Text('Retry')),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      const Text(
                        'Installed Websites',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      ..._installed.map((src) {
                        final paused = src.pausedReason != null;
                        final isBuiltin =
                            src.id == 'mangadex' || src.id == 'komiku';
                        return Card(
                          child: ListTile(
                            title: Text(src.name),
                            subtitle: Text(
                              paused
                                  ? 'Paused (Safety): ${src.pausedReason}'
                                  : '${src.langs.join(', ').toUpperCase()} • ${src.baseUrl}',
                            ),
                            leading: Icon(
                              paused ? Icons.warning_amber : Icons.check_circle,
                              color: paused ? Colors.orange : Colors.green,
                            ),
                            trailing: isBuiltin
                                ? const Chip(label: Text('Built-in'))
                                : IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      await ApiClient.instance
                                          .removeSource(src.id);
                                      await _load();
                                    },
                                  ),
                          ),
                        );
                      }),
                      const SizedBox(height: 18),
                      const Text(
                        'Downloadable Source Catalog',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      ..._catalog.map((cat) => Card(
                            child: ListTile(
                              title: Text(cat.name),
                              subtitle: Text(
                                '${cat.langs.join(', ').toUpperCase()} • ${cat.description}',
                              ),
                              trailing: cat.installed
                                  ? const Chip(label: Text('Installed'))
                                  : FilledButton.tonal(
                                      onPressed: () async {
                                        await ApiClient.instance
                                            .installCatalogSource(cat.id);
                                        await _load();
                                      },
                                      child: const Text('Install'),
                                    ),
                            ),
                          )),
                    ],
                  ),
                ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddUrlDialog,
        icon: const Icon(Icons.add),
        label: const Text('Add URL'),
      ),
    );
  }
}
