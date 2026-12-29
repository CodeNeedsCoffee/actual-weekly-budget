import 'package:flutter/material.dart';

import '../data/bridge_client.dart';
import '../data/settings.dart';
import '../theme.dart';
import '../widgets/site_links.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.client, required this.onDisconnect, this.me = ''});
  final BridgeClient client;
  final VoidCallback onDisconnect;
  final String me;

  Future<void> _change(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Connect to another server?'),
        content: Text('This phone forgets the address and token, so have them ready. Your budget stays as it is.', style: context.text.bodyLarge),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Forget and change')),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    Navigator.of(context).pop();
    onDisconnect();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), children: [
          Text('Light or dark', style: context.text.titleMedium),
          const SizedBox(height: 4),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: themeMode,
            builder: (_, mode, _) => RadioGroup<ThemeMode>(
              groupValue: mode,
              onChanged: (m) => setThemeMode(m!),
              child: Column(children: [
                for (final (m, name) in const [(ThemeMode.system, 'Same as my phone'), (ThemeMode.light, 'Light'), (ThemeMode.dark, 'Dark')])
                  RadioListTile(value: m, title: Text(name, style: context.text.bodyLarge), contentPadding: EdgeInsets.zero),
              ]),
            ),
          ),
          const SizedBox(height: 20),
          Text('Connection', style: context.text.titleMedium),
          const SizedBox(height: 6),
          if (client.demo) ...[
            Text('You’re in the demo. The numbers are made up, nothing is saved, and nothing is sent anywhere.', style: context.text.bodyLarge),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.tonal(
                onPressed: () {
                  Navigator.of(context).pop();
                  onDisconnect();
                },
                child: const Text('Leave the demo'),
              ),
            ),
          ] else ...[
          if (me.isNotEmpty) Text('Signed in as $me', style: context.text.bodyLarge),
          Text(client.baseUrl, style: context.text.bodyLarge!.copyWith(color: context.scheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonal(onPressed: () => _change(context), child: const Text('Connect to another server')),
          ),
          ],
          const SizedBox(height: 28),
          Text('Privacy and help', style: context.text.titleMedium),
          const SizedBox(height: 4),
          const SiteLinks(),
        ]),
      );
}
