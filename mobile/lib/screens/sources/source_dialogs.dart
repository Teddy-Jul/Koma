import 'package:flutter/material.dart';

import '../../engine/custom_source.dart';
import '../../engine/manga_source.dart';
import '../../models/manga.dart';
import '../../services/source_catalog_service.dart';

Future<bool> showAddSourceUrlDialog(BuildContext context) async {
  final urlCtrl = TextEditingController();
  final nameCtrl = TextEditingController();

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Add Website by URL'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: urlCtrl,
            decoration: const InputDecoration(
              labelText: 'Website URL',
              hintText: 'https://example.com',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: nameCtrl,
            decoration: const InputDecoration(
              labelText: 'Display Name (optional)',
            ),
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
  );

  if (confirmed != true || urlCtrl.text.trim().isEmpty) return false;

  try {
    await SourceCatalogService.instance.addCustomUrl(
      url: urlCtrl.text.trim(),
      name: nameCtrl.text.trim(),
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Website added!')),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to add website: $e')),
      );
    }
    return false;
  }
}

Future<bool> showEditSourceDialog(
  BuildContext context,
  SourceStatusInfo src,
) async {
  await SourceRegistry.instance.init();
  final registered = SourceRegistry.instance.get(src.id);
  final latestPath = registered is CustomSiteSource
      ? registered.config.selectors['latestPath']
      : null;
  final initialUrl = (latestPath != null && latestPath.isNotEmpty)
      ? '${src.baseUrl}/$latestPath'
      : src.baseUrl;

  final urlCtrl = TextEditingController(text: initialUrl);
  final nameCtrl = TextEditingController(text: src.name);
  final langsCtrl = TextEditingController(text: src.langs.join(', '));
  if (!context.mounted) return false;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Edit Source'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: urlCtrl,
            decoration: const InputDecoration(
              labelText: 'Website URL',
              hintText: 'https://example.com',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: nameCtrl,
            decoration: const InputDecoration(labelText: 'Display Name'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: langsCtrl,
            decoration: const InputDecoration(
              labelText: 'Languages (e.g. id, en)',
            ),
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
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (confirmed != true || urlCtrl.text.trim().isEmpty) return false;

  final parsedLangs = langsCtrl.text
      .split(',')
      .map((s) => s.trim().toLowerCase())
      .where((s) => s.isNotEmpty)
      .toList();

  try {
    await SourceCatalogService.instance.updateCustomUrl(
      existingId: src.id,
      url: urlCtrl.text.trim(),
      name: nameCtrl.text.trim(),
      langs: parsedLangs.isNotEmpty ? parsedLangs : null,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Source updated!')),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update source: $e')),
      );
    }
    return false;
  }
}
