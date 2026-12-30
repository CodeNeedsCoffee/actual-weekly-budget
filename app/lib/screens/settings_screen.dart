import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/reminders.dart';
import '../data/settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/site_links.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.data, required this.onDisconnect});
  final AppData data;
  final VoidCallback onDisconnect;
  BridgeClient get client => data.client;
  String get me => data.me;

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
          Text('Reminders', style: context.text.titleMedium),
          _Reminder(data: data, what: Repeating.wrap, title: 'Wrap up the week'),
          _Reminder(data: data, what: Repeating.month, title: 'Close the month'),
          _Reminder(data: data, what: Repeating.sort, title: 'Sort new purchases', daily: true, note: 'It also comes when nothing is waiting, because the app can’t look while it’s locked.'),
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

/// A repeating reminder: on or off, and when it is on, the day and the time.
class _Reminder extends StatelessWidget {
  const _Reminder({required this.data, required this.what, required this.title, this.note, this.daily = false});
  final AppData data;
  final Repeating what;
  final String title;
  final String? note;
  final bool daily; // can also come every day

  Future<void> _set(BuildContext context, ReminderPlan p) async {
    final ok = await data.setPlan(what, p);
    if (!ok && context.mounted) say(context, 'Allow notifications for Weekly Grind in your phone’s settings first.');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: data,
        builder: (context, _) {
          final p = data.plans[what]!;
          final muted = context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(title, style: context.text.bodyLarge),
              subtitle: Text(planWhen(p), style: muted),
              value: p.on,
              onChanged: (on) => _set(context, p.having(on: on)),
            ),
            if (p.on) ...[
              Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (p.day != ReminderPlan.monthEnd) DropdownButton<int>(
                  value: p.day,
                  isExpanded: largeText(context), // as wide as the page, so a long day still fits
                  itemHeight: null,
                  underline: const SizedBox.shrink(),
                  style: context.text.bodyLarge,
                  items: [
                    if (daily) const DropdownMenuItem(value: 0, child: Text('Every day')),
                    for (final day in const [7, 1, 2, 3, 4, 5, 6]) DropdownMenuItem(value: day, child: Text(weekday(DateTime(2024, 1, day)))), // January 2024 began on a Monday
                  ],
                  onChanged: (day) => _set(context, p.having(day: day)),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: p.minutes ~/ 60, minute: p.minutes % 60));
                    if (t != null && context.mounted) await _set(context, p.having(minutes: t.hour * 60 + t.minute));
                  },
                  child: Text(clockTime(DateTime(2000, 1, 1, p.minutes ~/ 60, p.minutes % 60)), semanticsLabel: 'Change the time, now ${clockTime(DateTime(2000, 1, 1, p.minutes ~/ 60, p.minutes % 60))}'),
                ),
              ]),
              if (note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(note!, style: muted)),
            ],
          ]);
        },
      );
}
