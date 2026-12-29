import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Puts a purchase, or money that came in, into one or more budgets, with an amount for each. Pops with the parts,
/// signed like [amount], or null.
class SplitScreen extends StatefulWidget {
  const SplitScreen({super.key, required this.payee, required this.amount, required this.categories, this.week, this.start = const []});
  final String payee;
  final int amount; // cents, negative for spending
  final List<BudgetCategory> categories;
  final WeekView? week; // to say what each budget is missing
  final List<DepositPart> start; // how it is now, or the likely budget with nothing in it yet

  @override
  State<SplitScreen> createState() => _SplitScreenState();
}

class _Row {
  _Row(this.id, this.name, int amount) : field = TextEditingController(text: typedMoney(amount));
  final String id, name;
  final TextEditingController field;
  int get cents => parseCents(field.text) ?? 0;
}

class _SplitScreenState extends State<SplitScreen> {
  late final List<_Row> _rows = [
    for (final p in widget.start)
      if (p.categoryId != null && p.amount * widget.amount >= 0) _Row(p.categoryId!, p.name, p.amount.abs()),
  ];
  bool get _spent => widget.amount < 0;
  int get _all => widget.amount.abs();

  @override
  void dispose() {
    for (final r in _rows) {
      r.field.dispose();
    }
    super.dispose();
  }

  int get _rest => _all - _rows.fold(0, (s, r) => s + r.cents);

  /// What is left of the budget's month, or null for income and hidden ones.
  int? _left(String id) => widget.week?.budgets.where((b) => b.id == id).firstOrNull?.monthRemaining;

  Future<void> _add() async {
    final used = {for (final r in _rows) r.id};
    final c = await Navigator.of(context).push(MaterialPageRoute<BudgetCategory>(
      builder: (_) => _PickScreen(categories: [for (final c in widget.categories) if (!used.contains(c.id)) c]),
    ));
    if (c != null && mounted) setState(() => _rows.add(_Row(c.id, c.name, 0)));
  }

  @override
  Widget build(BuildContext context) {
    final rest = _rest;
    return Scaffold(
      appBar: AppBar(title: const Text('Split it')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), children: [
        Semantics(header: true, child: Text(_spent ? 'What was the ${money(_all)} for?' : 'Where should the ${money(_all)} go?', style: context.text.headlineMedium)),
        const SizedBox(height: 10),
        Text('${shopName(widget.payee)}: each budget ${_spent ? 'pays its part' : 'gets its part to spend'}.', style: context.text.bodyLarge),
        const SizedBox(height: 18),
        for (final r in _rows) _part(r, rest),
        const SizedBox(height: 14),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add a budget')),
        ),
      ]),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom), // stays above the keyboard
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  rest == 0
                      ? 'All of it has a place.'
                      : rest < 0
                          ? 'That’s ${money(-rest)} more than ${_spent ? 'it cost' : 'came in'}.'
                          : '${money(rest)} still needs a place.',
                  textAlign: TextAlign.center,
                  style: context.text.bodyLarge!.copyWith(color: rest < 0 ? context.tones.over : null),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: rest != 0
                    ? null
                    : () => Navigator.pop(context, [for (final r in _rows) if (r.cents > 0) DepositPart(categoryId: r.id, name: r.name, amount: _spent ? -r.cents : r.cents)]),
                child: const Text('Save'),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _part(_Row r, int rest) {
    final now = r.cents, left = _left(r.id);
    final over = left != null && left < 0 ? -left : 0;
    final cover = !_spent && over > now && over < now + rest; // enough to put it right, with something to spare
    final fill = cover ? over : now + rest;
    final name = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(r.name, style: context.text.titleMedium),
      if (left != null)
        Text(
          over > 0 ? '${money(over)} over this month' : '${money(left)} left this month',
          style: context.text.bodyMedium!.copyWith(color: over > 0 ? context.tones.over : context.scheme.onSurfaceVariant),
        ),
    ]);
    final amount = Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
      TextButton(
        onPressed: rest <= 0 ? null : () => setState(() => r.field.text = typedMoney(fill)),
        child: Text(cover ? 'Cover it' : 'The rest'),
      ),
      MoneyField(controller: r.field, onChanged: () => setState(() {})),
    ]);
    return Semantics(
      container: true,
      label: 'To ${r.name}',
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.scheme.outlineVariant))),
        child: largeText(context)
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 8), Align(alignment: AlignmentDirectional.centerEnd, child: amount)])
            : Row(children: [Expanded(child: name), const SizedBox(width: 8), amount]),
      ),
    );
  }
}

/// A dollar amount typed next to what it is for.
class MoneyField extends StatelessWidget {
  const MoneyField({super.key, required this.controller, required this.onChanged});
  final TextEditingController controller;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: MediaQuery.textScalerOf(context).scale(112).clamp(112, 180),
        child: TextField(
          controller: controller,
          textAlign: TextAlign.end,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,6}(\.\d{0,2})?'))],
          style: context.text.titleMedium!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          decoration: const InputDecoration(
            prefixText: '\$',
            hintText: '0',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
          onChanged: (_) => onChanged(),
        ),
      );
}

class _PickScreen extends StatelessWidget {
  const _PickScreen({required this.categories});
  final List<BudgetCategory> categories;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Add a budget')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          for (final (group, list) in underHeadings(categories)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Semantics(header: true, child: Text(group, style: context.text.titleMedium)),
            ),
            TileGrid(tiles: [for (final c in list) ChoiceTile(label: c.name, onTap: () => Navigator.pop(context, c))]),
          ],
        ]),
      );
}
