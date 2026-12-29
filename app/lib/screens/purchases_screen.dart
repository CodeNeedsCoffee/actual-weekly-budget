import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'split_screen.dart';

/// What went into one budget this month. Tapping a purchase puts it somewhere else.
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key, required this.data, required this.budgetId, required this.name});
  final AppData data;
  final String budgetId, name;
  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  AppData get _data => widget.data;
  String? _saving; // the purchase on its way to the server

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _data.loadPurchases(widget.budgetId));
  }

  Future<void> _change(Purchase p) async {
    final cats = _data.categories.value;
    if (cats == null) return;
    final to = await Navigator.of(context).push(MaterialPageRoute<List<DepositPart>>(
      builder: (_) => _MoveScreen(purchase: p, categories: [for (final c in cats) if (p.amount > 0 || !c.isIncome) c], week: _data.week.value),
    ));
    if (to != null && mounted) await _save(p, from: p.parts, to: to);
  }

  Future<void> _save(Purchase p, {required List<DepositPart> from, required List<DepositPart> to, bool undo = false}) async {
    setState(() => _saving = p.id);
    String said;
    var ok = false;
    try {
      await _data.client.movePurchase(p.id, was: from, to: to);
      ok = true;
      said = '${undo ? 'Back in' : 'Moved to'} ${nameList([for (final x in to) x.name])}';
    } on BridgeException catch (e) {
      said = '${e.message}.';
    }
    await _data.purchasesChanged();
    if (!mounted) return;
    setState(() => _saving = null);
    // Only what the server would accept can be put back: every part in a budget.
    final back = ok && !undo && from.every((x) => x.categoryId != null);
    say(context, said, undo: back ? () => mounted ? _save(p, from: to, to: from, undo: true) : null : null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _data,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: Text(widget.name), actions: [RefreshButton(data: _data, slot: _data.purchases), const SizedBox(width: 4)]),
          body: Column(children: [
            OfflineNote(data: _data, slot: _data.purchases),
            Expanded(
              child: Refreshable(
                data: _data,
                child: SlotView(slot: _data.purchases, onRetry: () => _data.loadPurchases(widget.budgetId), builder: _list),
              ),
            ),
          ]),
        ),
      );

  Widget _list(BuildContext context, PurchaseList list) => ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(bottom: 20), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Text(
            list.items.isEmpty ? 'Nothing has gone into ${widget.name} this month.' : 'In the wrong budget? Tap it to move or split it.',
            style: context.text.bodyLarge,
          ),
        ),
        for (final (title, items) in [('This week', list.thisWeek), ('Earlier this month', list.earlier)])
          if (items.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
              child: MergeSemantics(
                child: Semantics(
                  header: true,
                  child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [
                    Text(title, style: context.text.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
                    Text(_spent(items.fold(0, (s, p) => s + p.here)), style: context.text.titleMedium),
                  ]),
                ),
              ),
            ),
            for (final p in items) _row(p),
          ],
      ]);

  static String _spent(int sum) => sum > 0 ? '${money(sum)} came in' : '${money(-sum)} spent';

  Widget _row(Purchase p) {
    final muted = context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant);
    final came = p.here > 0, large = largeText(context);
    final amount = Text(
      came ? '+${money(p.here)}' : money(-p.here),
      style: context.text.titleMedium!.copyWith(color: came ? context.tones.good : null, fontFeatures: const [FontFeature.tabularFigures()]),
    );
    final note = usefulNote(p.notes, p.payee);
    return ListTile(
      minVerticalPadding: 14,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      title: Text(shopName(p.payee), style: context.text.titleMedium),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (large) amount,
        if (note != null) Text(note, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.bodyMedium),
        if (_saving == p.id) Text('Saving…', style: context.text.bodyMedium) else if (p.parts.length > 1) Text('Part of ${money(p.amount.abs())}', style: context.text.bodyMedium),
        Text('${pastDay(DateTime.parse(p.date))}, ${p.account}', style: muted),
      ]),
      trailing: large ? null : amount,
      shape: Border(bottom: BorderSide(color: context.scheme.outlineVariant)),
      onTap: _saving != null
          ? null
          : p.fixed
              ? () => say(context, 'This one belongs to another account too, so change it in Actual.')
              : () => _change(p),
    );
  }
}

/// Where a purchase should go instead: one budget for all of it, or a split. Pops with the parts, or null.
class _MoveScreen extends StatelessWidget {
  const _MoveScreen({required this.purchase, required this.categories, required this.week});
  final Purchase purchase;
  final List<BudgetCategory> categories;
  final WeekView? week;

  Future<void> _split(BuildContext context) async {
    final parts = await Navigator.of(context).push(MaterialPageRoute<List<DepositPart>>(
      builder: (_) => SplitScreen(payee: purchase.payee, amount: purchase.amount, categories: categories, week: week, start: purchase.parts),
    ));
    if (parts != null && context.mounted) Navigator.pop(context, parts);
  }

  @override
  Widget build(BuildContext context) {
    final p = purchase, came = p.amount > 0, split = p.parts.length > 1;
    final note = usefulNote(p.notes, p.payee);
    return Scaffold(
      appBar: AppBar(title: const Text('Move it')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 2, 20, 20), children: [
        Text(shopName(p.payee), maxLines: 3, overflow: TextOverflow.ellipsis, style: context.text.headlineSmall),
        Text(came ? '+${money(p.amount)}' : money(-p.amount), style: context.text.displaySmall!.copyWith(color: came ? context.tones.good : null)),
        Text('${pastDay(DateTime.parse(p.date))}, ${came ? 'into' : 'from'} ${p.account}', style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant)),
        if (note != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Note: $note', style: context.text.bodyLarge)),
        const SizedBox(height: 10),
        Text('Now in ${p.parts.map((x) => split ? '${x.name} (${money(x.amount.abs())})' : x.name).join(', ')}.', style: context.text.bodyLarge),
        const SizedBox(height: 16),
        Semantics(header: true, child: Text(split ? 'Where should all of it go?' : 'Where should it go?', style: context.text.titleMedium)),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(onPressed: () => _split(context), icon: const Icon(Icons.call_split), label: Text(split ? 'Change the split' : 'Split it')),
        ),
        for (final (group, all) in underHeadings(categories))
          if ([for (final c in all) if (split || c.id != p.parts.first.categoryId) c] case final list when list.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Semantics(header: true, child: Text(group, style: context.text.titleMedium)),
            ),
            TileGrid(tiles: [
              for (final c in list) ChoiceTile(label: c.name, onTap: () => Navigator.pop(context, [DepositPart(categoryId: c.id, name: c.name, amount: p.amount)])),
            ]),
          ],
      ]),
    );
  }
}
