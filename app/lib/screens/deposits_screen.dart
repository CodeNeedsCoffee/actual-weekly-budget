import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'split_screen.dart';

/// Money that came in lately and the budgets it went to. Tapping one puts it somewhere else.
class DepositsScreen extends StatefulWidget {
  const DepositsScreen({super.key, required this.data});
  final AppData data;
  @override
  State<DepositsScreen> createState() => _DepositsScreenState();
}

class _DepositsScreenState extends State<DepositsScreen> {
  AppData get _data => widget.data;
  String? _saving; // the deposit on its way to the server

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _data.loadDeposits());
  }

  Future<void> _change(Deposit d) async {
    final cats = _data.categories.value;
    if (cats == null) return;
    final parts = await Navigator.of(context).push(MaterialPageRoute<List<DepositPart>>(
      builder: (_) => SplitScreen(payee: d.payee, amount: d.amount, categories: cats, week: _data.week.value, start: d.parts),
    ));
    if (parts == null || !mounted) return;
    setState(() => _saving = d.id);
    String said;
    try {
      await _data.client.reallocate(d, parts);
      said = 'Saved to ${nameList([for (final p in parts) p.name])}';
    } on BridgeException catch (e) {
      said = '${e.message}.';
    }
    await _data.depositsChanged();
    if (!mounted) return;
    setState(() => _saving = null);
    say(context, said);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _data,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Money in'), actions: [RefreshButton(data: _data, slot: _data.deposits), const SizedBox(width: 4)]),
          body: Column(children: [
            OfflineNote(data: _data, slot: _data.deposits),
            Expanded(
              child: Refreshable(
                data: _data,
                child: SlotView(
                  slot: _data.deposits,
                  onRetry: _data.loadDeposits,
                  builder: (context, list) => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                      child: Text(
                        list.isEmpty
                            ? 'Nothing sorted has come in during the last 90 days.'
                            : 'The last 90 days. Tap one to split it or put it in another budget. New ones wait in Sort first.',
                        style: context.text.bodyLarge,
                      ),
                    ),
                    for (final d in list) _row(d),
                  ]),
                ),
              ),
            ),
          ]),
        ),
      );

  Widget _row(Deposit d) {
    final muted = context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant);
    final where = d.parts.length == 1 ? d.parts[0].name : d.parts.map((p) => '${p.name} ${money(p.amount)}').join(', ');
    final amount = Text('+${money(d.amount)}', style: context.text.titleMedium!.copyWith(color: context.tones.good, fontFeatures: const [FontFeature.tabularFigures()]));
    final large = largeText(context);
    return ListTile(
      minVerticalPadding: 14,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      title: Text(shopName(d.payee), style: context.text.titleMedium),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (large) amount,
        Text(_saving == d.id ? 'Saving…' : where, style: context.text.bodyMedium),
        Text('${pastDay(DateTime.parse(d.date))}, ${d.account}', style: muted),
      ]),
      trailing: large ? null : amount,
      shape: Border(bottom: BorderSide(color: context.scheme.outlineVariant)),
      onTap: _saving != null ? null : () => _change(d),
    );
  }
}
