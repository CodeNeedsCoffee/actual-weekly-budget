import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'accounts_screen.dart';
import 'deposits_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';
import 'tidy_screen.dart';
import 'wrap_screen.dart';

/// The things that are not needed every day, each with a line on how it stands.
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key, required this.data, required this.onDisconnect, required this.onSort});
  final AppData data;
  final VoidCallback onDisconnect, onSort;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: data,
        builder: (context, _) {
          final tidy = data.tidy, accounts = data.accounts, history = data.history;
          final stale = accounts.value?.where((a) => a.stale).toList() ?? const [];
          String waiting(Slot<Object?> s) => s.error ?? 'Checking…';
          final questions = tidy.value?.questions ?? 0;
          return Scaffold(
            appBar: AppBar(title: const Text('More'), actions: [RefreshButton(data: data, slot: accounts), const SizedBox(width: 4)]),
            body: Refreshable(data: data, child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
              _Row(
                icon: Icons.event_available_outlined,
                title: 'Weekly wrap-up',
                note: data.wrap.value == null ? waiting(data.wrap) : WrapScreen.note(data.wrap.value!),
                onTap: () => open(context, WrapScreen(data: data, onSort: onSort)),
              ),
              _Row(
                icon: Icons.auto_awesome_outlined,
                title: 'Monthly tidy-up',
                note: tidy.value == null
                    ? waiting(tidy)
                    : questions == 0
                        ? 'Nothing to do right now'
                        : '${plural(questions, 'quick question')} for you',
                onTap: () => open(context, TidyScreen(data: data)),
              ),
              _Row(
                icon: Icons.call_split,
                title: 'Money in',
                note: 'Put a deposit into one or more budgets',
                onTap: () => open(context, DepositsScreen(data: data)),
              ),
              _Row(
                icon: stale.isEmpty ? Icons.account_balance_outlined : Icons.warning_amber_rounded,
                title: 'Bank accounts',
                note: accounts.value == null
                    ? waiting(accounts)
                    : stale.isEmpty
                        ? 'All up to date'
                        : stale.length == 1
                            ? '${stale[0].name} ${stale[0].hoursAgo == null ? 'has never updated' : 'hasn’t updated in ${span(stale[0].hoursAgo!)}'}'
                            : '${stale.length} accounts haven’t updated lately',
                alert: stale.isNotEmpty,
                onTap: () => open(context, AccountsScreen(data: data)),
              ),
              _Row(
                icon: Icons.undo,
                title: 'Undo a past change',
                note: history.value == null
                    ? waiting(history)
                    : history.value!.isEmpty
                        ? 'No changes yet'
                        : 'Last one was ${pastDayInline(DateTime.parse(history.value!.first.at).toLocal())}',
                onTap: () => open(context, HistoryScreen(data: data)),
              ),
              _Row(
                icon: Icons.tune,
                title: 'Settings',
                note: 'Light or dark, connection',
                onTap: () => open(context, SettingsScreen(client: data.client, me: data.me, onDisconnect: onDisconnect)),
              ),
            ])),
          );
        },
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, required this.note, required this.onTap, this.alert = false});
  final IconData icon;
  final String title, note;
  final bool alert;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final color = alert ? context.tones.over : context.scheme.onSurfaceVariant;
    return ListTile(
      minVerticalPadding: 16,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      horizontalTitleGap: 18,
      leading: Icon(icon, size: 26, color: color),
      title: Text(title, style: context.text.titleMedium),
      subtitle: Text(note, style: context.text.bodyMedium!.copyWith(color: color)),
      trailing: const Icon(Icons.chevron_right),
      shape: Border(bottom: BorderSide(color: context.scheme.outlineVariant)),
      onTap: onTap,
    );
  }
}
