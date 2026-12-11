import 'package:flutter/material.dart';

import '../services/local_db.dart';

Future<String?> showCreateGroupDialog(
  BuildContext context, {
  String title = 'New Group',
}) async {
  final ctrl = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(
          labelText: 'Group Name',
          hintText: 'e.g. Reading, Favorites, ID...',
        ),
        onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
          child: const Text('Create'),
        ),
      ],
    ),
  );
  Future.delayed(const Duration(milliseconds: 400), ctrl.dispose);
  if (name == null || name.isEmpty) return null;
  return name;
}

Future<bool> showManageGroupsDialog(
  BuildContext context, {
  required String namespace,
}) async {
  var changed = false;
  var groups = await LocalDb.instance.getGroups(namespace);
  if (!context.mounted) return false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: const Text('Manage Groups'),
        content: SizedBox(
          width: double.maxFinite,
          child: groups.isEmpty
              ? const Text('No custom groups yet. Tap Add Group to create one.')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: groups.length,
                  itemBuilder: (_, idx) {
                    final g = groups[idx];
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(g),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20),
                        onPressed: () async {
                          await LocalDb.instance.removeGroup(namespace, g);
                          groups = await LocalDb.instance.getGroups(namespace);
                          changed = true;
                          setDialogState(() {});
                        },
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.create_new_folder_outlined, size: 18),
            label: const Text('Add Group'),
            onPressed: () async {
              final created = await showCreateGroupDialog(ctx);
              if (created != null) {
                await LocalDb.instance.addGroup(namespace, created);
                groups = await LocalDb.instance.getGroups(namespace);
                changed = true;
                setDialogState(() {});
              }
            },
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    ),
  );
  return changed;
}

Future<({bool picked, String? group})> showPickGroupSheet(
  BuildContext context, {
  required String namespace,
  required List<String> groups,
  String? currentGroup,
}) async {
  const ungroupedSentinel = '__ungrouped__';
  const createSentinel = '__create__';

  final res = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            title: Text(
              'Move to Group',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.folder_off_outlined),
            title: const Text('Ungrouped'),
            trailing: (currentGroup == null || currentGroup.isEmpty)
                ? const Icon(Icons.check, size: 18)
                : null,
            onTap: () => Navigator.of(ctx).pop(ungroupedSentinel),
          ),
          for (final g in groups)
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(g),
              trailing: currentGroup == g
                  ? const Icon(Icons.check, size: 18)
                  : null,
              onTap: () => Navigator.of(ctx).pop(g),
            ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_outlined),
            title: const Text('New Group...'),
            onTap: () => Navigator.of(ctx).pop(createSentinel),
          ),
        ],
      ),
    ),
  );

  if (res == null) return (picked: false, group: null);
  if (res == ungroupedSentinel) return (picked: true, group: null);
  if (res == createSentinel) {
    if (!context.mounted) return (picked: false, group: null);
    final created = await showCreateGroupDialog(context);
    if (created == null) return (picked: false, group: null);
    await LocalDb.instance.addGroup(namespace, created);
    return (picked: true, group: created);
  }
  return (picked: true, group: res);
}
