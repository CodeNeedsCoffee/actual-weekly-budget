import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';

/// Every change the wrap-up and the tidy-up made, each with a way back.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.data});
  final AppData data;
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String? _busy;

  static String _name(BalanceLogEntry e) => switch (e.kind) {
        'apply' => 'Used ${dollars(e.total)} of extra income',
        'rebalance' => 'Moved ${dollars(e.total)} to catch up',
        'wrap' => 'Covered ${dollars(e.total)} from last week',
        'move' => e.names.length == 2 ? 'Moved ${money(e.total)} from ${e.names[0]} to ${e.names[1]}' : 'Moved ${money(e.total)} between budgets',
        'sweep' => 'Added ${dollars(e.total)} to Savings',
        _ => 'Marked ${dollars(e.total)} of extra income as used',
      };

  Future<void> _undo(BalanceLogEntry e) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Undo this change?'),
        content: Text(e.kind == 'manual' ? 'Closing the month will offer this money again.' : e.kind == 'wrap' || e.kind == 'move' ? 'The money goes back to the budgets it came from.' : 'Your budgets go back to how they were before it.', style: context.text.bodyLarge),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Undo')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _busy = e.id);
    String message;
    try {
      final left = await widget.data.client.revertBalancing(e.id);
      message = left == 0 ? 'Undone' : '${plural(left, 'budget')} changed since, so ${left == 1 ? 'it was' : 'they were'} left alone';
    } on BridgeException catch (err) {
      message = '${err.message}.';
    }
    await widget.data.budgetsChanged();
    if (!mounted) return;
    setState(() => _busy = null);
    say(context, message);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.data,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Undo a past change'), actions: [RefreshButton(data: widget.data, slot: widget.data.history), const SizedBox(width: 4)]),
          body: SlotView(
            slot: widget.data.history,
            onRetry: widget.data.loadHistory,
            builder: (context, entries) => Refreshable(
              data: widget.data,
              child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: entries.isEmpty
                ? [Padding(padding: const EdgeInsets.all(32), child: Text('Money moved between budgets, by you, the weekly wrap-up or closing a month, shows up here.', textAlign: TextAlign.center, style: context.text.bodyLarge))]
                : [
                    for (final e in entries)
                      ListTile(
                        minVerticalPadding: 14,
                        contentPadding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
                        title: Text(_name(e), style: context.text.titleMedium),
                        subtitle: Text('${pastDay(DateTime.parse(e.at).toLocal())}${e.by.isEmpty ? '' : e.by == widget.data.me ? ', by you' : ', by ${e.by}'}', style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
                        trailing: _busy == e.id
                            ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)))
                            : TextButton(onPressed: _busy != null ? null : () => _undo(e), child: const Text('Undo')),
                        shape: Border(bottom: BorderSide(color: context.scheme.outlineVariant)),
                      ),
                  ]),
            ),
          ),
        ),
      );
}
