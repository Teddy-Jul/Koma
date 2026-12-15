import 'package:flutter/material.dart';

import '../../services/privacy_service.dart';
import '../../services/source_catalog_service.dart';
import 'settings_section_card.dart';

class PrivacySection extends StatelessWidget {
  const PrivacySection({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSectionCard(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.cookie_outlined),
        title: const Text('Clear Cookies & Session Cache'),
        subtitle: const Text(
          'Clear cookies for specific sources or exclude sources to keep',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final sources = await SourceCatalogService.instance.getSources();
          if (!context.mounted) return;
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
                                      Uri.tryParse(s.baseUrl)?.host ??
                                          s.baseUrl,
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
            await PrivacyService.instance.clearAllCookies();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('All WebView and source cookies cleared'),
              ),
            );
          } else if (action == 'selected' && selectedIds.isNotEmpty) {
            await PrivacyService.instance.clearCookiesForSources(selectedIds);
            if (!context.mounted) return;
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
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Clear Image & WebView Cache'),
            subtitle: const Text(
              'Disk cache is auto-capped at 150 MB on launch. Tap to clear now.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final beforeBytes =
                  await PrivacyService.instance.getCacheSizeBytes();
              await PrivacyService.instance.clearImageAndWebCache();
              if (!context.mounted) return;
              final mb = (beforeBytes / (1024 * 1024)).toStringAsFixed(1);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Cleared $mb MB of image & WebView cache'),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
