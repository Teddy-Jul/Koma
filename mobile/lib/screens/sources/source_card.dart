import 'package:flutter/material.dart';

import '../../models/manga.dart';
import '../../services/local_db.dart';
import '../../services/privacy_service.dart';
import '../../services/source_catalog_service.dart';
import '../../widgets/group_dialogs.dart';
import '../source_browse_screen.dart';
import '../webview_screen.dart';
import 'source_dialogs.dart';

class SourceCard extends StatelessWidget {
  const SourceCard({
    super.key,
    required this.source,
    required this.incognito,
    required this.selecting,
    required this.selected,
    required this.groups,
    required this.currentGroup,
    required this.groupMode,
    required this.onToggleSelect,
    required this.onReload,
  });

  final SourceStatusInfo source;
  final bool incognito;
  final bool selecting;
  final bool selected;
  final List<String> groups;
  final String? currentGroup;
  final String groupMode;
  final VoidCallback onToggleSelect;
  final Future<void> Function() onReload;

  @override
  Widget build(BuildContext context) {
    final paused = source.pausedReason != null;
    return Card(
      child: ListTile(
        selected: selected,
        title: Text(source.name),
        subtitle: Text(
          paused
              ? 'Paused (Safety): ${source.pausedReason}'
              : '${source.langs.join(', ').toUpperCase()} • ${source.baseUrl}',
        ),
        leading: Icon(
          paused ? Icons.warning_amber : Icons.public,
          color: paused ? Colors.orange : Colors.tealAccent,
        ),
        trailing: selecting
            ? Checkbox(
                value: selected,
                onChanged: (_) => onToggleSelect(),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.public),
                    tooltip: 'Open in WebView',
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => WebViewScreen(
                            url: source.baseUrl,
                            title: source.name,
                          ),
                        ),
                      );
                      PrivacyService.instance.clearSourceCaches(source.id);
                      await onReload();
                    },
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
        onTap: () async {
          if (selecting) {
            onToggleSelect();
            return;
          }
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SourceBrowseScreen(source: source),
            ),
          );
          await onReload();
        },
        onLongPress: () => _showSourceActions(context),
      ),
    );
  }

  Future<void> _showSourceActions(BuildContext context) async {
    if (selecting) {
      onToggleSelect();
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.check_box_outlined),
              title: const Text('Select'),
              subtitle: const Text('Select multiple sources'),
              onTap: () => Navigator.of(ctx).pop('select'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit Source'),
              subtitle: const Text('Update URL, display name, or languages'),
              onTap: () => Navigator.of(ctx).pop('edit'),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_move_outlined),
              title: const Text('Move to Group'),
              subtitle: Text(
                currentGroup?.isNotEmpty == true
                    ? 'Current: $currentGroup'
                    : 'Current: Ungrouped',
              ),
              onTap: () => Navigator.of(ctx).pop('group'),
            ),
            ListTile(
              leading: Icon(
                incognito ? Icons.visibility : Icons.visibility_off,
                color: Colors.purpleAccent,
              ),
              title: Text(
                incognito ? 'Disable Incognito Mode' : 'Enable Incognito Mode',
              ),
              subtitle: const Text(
                'Do not save bookmarks or history for this source',
              ),
              onTap: () => Navigator.of(ctx).pop('incognito'),
            ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline,
                color: Colors.redAccent,
              ),
              title: const Text('Remove Source'),
              onTap: () => Navigator.of(ctx).pop('remove'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'select') {
      onToggleSelect();
    } else if (action == 'edit') {
      final updated = await showEditSourceDialog(context, source);
      if (updated) await onReload();
    } else if (action == 'group') {
      final res = await showPickGroupSheet(
        context,
        namespace: 'sources',
        groups: groups,
        currentGroup: currentGroup,
      );
      if (res.picked) {
        await LocalDb.instance.setItemGroup('sources', source.id, res.group);
        if (groupMode == 'none' && res.group != null) {
          await LocalDb.instance.setSetting('sources_group_mode', 'custom');
        }
        await onReload();
      }
    } else if (action == 'incognito') {
      await LocalDb.instance.setSourceIncognito(source.id, !incognito);
      await onReload();
    } else if (action == 'remove') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Remove Source?'),
          content: Text('Remove ${source.name} from installed sources?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Remove'),
            ),
          ],
        ),
      );
      if (confirmed == true) {
        await SourceCatalogService.instance.removeSource(source.id);
        await onReload();
      }
    }
  }
}
