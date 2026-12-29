import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// "Can I afford it?" was not a plain yes: another budget can give what is missing. Pops with the id of the change,
/// for the undo, or null when nothing was moved.
class GiveScreen extends StatefulWidget {
  const GiveScreen({super.key, required this.data, required this.budgetId, required this.amount});
  final AppData data;
  final String budgetId; // the one that is short
  final int amount; // what it is short, in cents
  @override
  State<GiveScreen> createState() => _GiveScreenState();
}

class _GiveScreenState extends State<GiveScreen> {
  String? _from, _problem;
  bool _busy = false;

  Future<void> _move() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final data = widget.data;
    String? log;
    try {
      log = await data.client.moveBudget(from: _from!, to: widget.budgetId, amount: widget.amount);
    } on BridgeException catch (e) {
      _problem = '${e.message}.';
    }
    await data.budgetsChanged();
    if (!mounted) return;
    if (_problem == null) return Navigator.pop(context, log);
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.data,
        builder: (context, _) {
          final w = widget.data.week.value!;
          final to = w.budgets.where((b) => b.id == widget.budgetId).firstOrNull;
          final givers = canGive(widget.amount, w, except: widget.budgetId);
          final from = givers.where((b) => b.id == _from).firstOrNull;
          final amount = money(widget.amount);
          return Scaffold(
            appBar: AppBar(title: Text('Cover ${to?.name ?? 'it'}')),
            body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), children: [
              Semantics(header: true, child: Text('Which budget can spare $amount?', style: context.text.headlineMedium)),
              const SizedBox(height: 10),
              Text(
                givers.isEmpty ? 'None of them has that much left this week.' : 'This changes your budget, not your bank accounts. You can undo it.',
                style: context.text.bodyLarge,
              ),
              const SizedBox(height: 18),
              for (final b in givers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ChoiceTile(label: b.name, note: '${dollars(b.remainingThisWeek)} left', selected: b.id == _from, onTap: () => setState(() => _from = b.id)),
                ),
            ]),
            bottomNavigationBar: givers.isEmpty
                ? null
                : BottomAction(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (_problem != null || from != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              _problem ?? '${from!.name} keeps ${dollars(from.remainingThisWeek - widget.amount)} until ${weekday(w.end)}.',
                              textAlign: TextAlign.center,
                              style: context.text.bodyLarge!.copyWith(color: _problem != null ? context.tones.over : null),
                            ),
                          ),
                        ),
                      FilledButton(onPressed: from == null || _busy ? null : _move, child: Text(_busy ? 'One moment…' : 'Move $amount')),
                    ]),
                  ),
          );
        },
      );
}
