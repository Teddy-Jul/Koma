import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/local_db.dart';
import 'settings_section_card.dart';

class PreferencesSection extends StatefulWidget {
  const PreferencesSection({super.key});

  @override
  State<PreferencesSection> createState() => _PreferencesSectionState();
}

class _PreferencesSectionState extends State<PreferencesSection> {
  List<String> _langs = ['id', 'en'];
  String _readerMode = 'vertical';
  bool _hideNsfw = false;

  @override
  void initState() {
    super.initState();
    _load();
    ApiClient.instance.langsRevision.addListener(_load);
  }

  @override
  void dispose() {
    ApiClient.instance.langsRevision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final savedLangs = await LocalDb.instance.getSetting('langs', 'id,en');
    final mode = await LocalDb.instance.getSetting('reader_mode', 'vertical');
    final hideNsfw = await LocalDb.instance.getSetting('hide_nsfw', 'false');
    final parsedLangs = savedLangs
        .split(',')
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toList();
    if (!mounted) return;
    setState(() {
      _langs = parsedLangs.isNotEmpty ? parsedLangs : ['id', 'en'];
      _readerMode = mode == 'paged' ? 'paged' : 'vertical';
      _hideNsfw = hideNsfw == 'true';
    });
  }

  Future<void> _toggleLang(String code) async {
    final next = List<String>.from(_langs);
    if (next.contains(code)) {
      if (next.length > 1) {
        next.remove(code);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('At least one language must stay enabled.'),
          ),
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

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionHeader('Language'),
        SettingsSectionCard(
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
        ),
        const SettingsSectionHeader('Reader'),
        SettingsSectionCard(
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
        ),
      ],
    );
  }
}
