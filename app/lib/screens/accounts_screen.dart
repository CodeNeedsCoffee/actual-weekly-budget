import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';

/// Whether each bank is still sending purchases, and a button to ask again.
class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key, required this.data});
  final AppData data;

  Future<void> _sync(BuildContext context) async {
    final problem = await data.sync();
    if (context.mounted) say(context, problem ?? 'Your banks are up to date');
  }

  String _note(AccountSync a) {
    final h = a.hoursAgo;
    final last = a.latestTransaction;
    return [
      if (h == null) 'Has never updated' else if (a.stale) 'Hasn’t updated in ${span(h)}' else 'Updated ${span(h)} ago',
      if (last != null) 'Last purchase: ${pastDayInline(DateTime.parse(last))}',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: data,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Bank accounts'), actions: [RefreshButton(data: data, slot: data.accounts), const SizedBox(width: 4)]),
          body: SlotView(
            slot: data.accounts,
            onRetry: data.loadAccounts,
            builder: (context, accounts) => Refreshable(
              data: data,
              child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: accounts.isEmpty
                  ? const [Padding(padding: EdgeInsets.all(32), child: Text('No bank accounts are linked in Actual', textAlign: TextAlign.center))]
                  : [
                    OfflineNote(data: data, slot: data.accounts),
                    for (final a in accounts)
                      ListTile(
                        minVerticalPadding: 14,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                        leading: Icon(a.stale ? Icons.warning_amber_rounded : Icons.check_circle_outline, size: 26, color: a.stale ? context.tones.over : context.tones.good),
                        title: Text(a.name, style: context.text.titleMedium),
                        subtitle: Text(_note(a), style: context.text.bodyMedium!.copyWith(color: a.stale ? context.tones.over : context.scheme.onSurfaceVariant)),
                      ),
                    if (data.staleAccounts > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                        child: Text('If updating doesn’t help, the bank may want you to sign in again. You can do that in Actual.', style: context.text.bodyMedium),
                      )
                    else if (data.bankHours > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                        child: Text('Your server asks your banks every ${plural(data.bankHours, 'hour')}.', style: context.text.bodyMedium),
                      ),
                  ]),
            ),
          ),
          bottomNavigationBar: BottomAction(
            child: FilledButton(
              onPressed: data.syncing ? null : () => _sync(context),
              child: Text(data.syncing ? 'Asking your banks. This can take a minute…' : 'Update now', textAlign: TextAlign.center),
            ),
          ),
        ),
      );
}
