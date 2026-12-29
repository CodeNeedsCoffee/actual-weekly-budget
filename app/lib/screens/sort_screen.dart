import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../data/sorter.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/states.dart';
import 'split_screen.dart';

/// One purchase at a time: "What was this for?"
class SortScreen extends StatefulWidget {
  const SortScreen({super.key, required this.data, required this.onDone});
  final AppData data;
  final VoidCallback onDone;
  @override
  State<SortScreen> createState() => _SortScreenState();
}

class _SortScreenState extends State<SortScreen> {
  String? _allFor; // the purchase whose full list of budgets is open
  String? _movedFor; // the purchase that is a transfer, while its other account is picked
  AppData get _data => widget.data;
  Sorter get _sorter => _data.sorter;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _data,
        builder: (context, _) {
          final ready = _data.inbox.value != null && _data.categories.value != null;
          final failed = _data.inbox.error != null ? _data.inbox : _data.categories;
          return Scaffold(
            appBar: AppBar(title: const Text('Sort'), actions: [
              RefreshButton(data: _data, slot: _data.inbox),
              const SizedBox(width: 4),
            ]),
            body: !ready
                ? SlotView(slot: failed, onRetry: _data.loadInbox, builder: (_, _) => const Center(child: CircularProgressIndicator()))
                : Column(children: [
                    if (_sorter.current != null) OfflineNote(data: _data, slot: _data.inbox),
                    Expanded(child: Refreshable(data: _data, child: _sorter.current == null ? _done(context) : _question(context, _sorter.current!))),
                    if (_sorter.log.isNotEmpty || _sorter.problem != null) _bar(context),
                  ]),
          );
        },
      );

  Widget _done(BuildContext context) {
    final skipped = _sorter.skipped, all = _sorter.total;
    return DoneView(
      title: skipped == 0 ? 'All sorted' : '${all - skipped} of $all sorted',
      message: skipped == 0 ? 'New purchases show up here when your bank sends them.' : 'The rest will wait here for you.',
      actions: [
        FilledButton(onPressed: widget.onDone, child: const Text('Back to this week')),
        if (skipped > 0) TextButton(onPressed: _sorter.again, child: Text(skipped == 1 ? 'Show the one I skipped' : 'Show the $skipped I skipped')),
      ],
    );
  }

  /// The likely answers: the usual one, a known split, then the budgets used most.
  List<ChoiceTile> _likely(InboxTransaction t, List<BudgetCategory> cats) {
    final usual = t.suggestion, split = t.splitSuggestion, match = t.transfer;
    final often = _data.inbox.value!.frequent;
    final ids = [
      if (t.amount > 0) for (final c in cats) if (c.isIncome) c.id,
      ...often,
      for (final b in _data.week.value?.active ?? const <CategoryWeek>[]) b.id,
      for (final c in cats) c.id,
    ];
    final byId = {for (final c in cats) c.id: c.name};
    final waiting = t.statement != null && t.statement!.total == null, exact = split?.fromStatement ?? false;
    final seen = <String>{?usual?.categoryId};
    return [
      if (match != null) ChoiceTile(label: 'Transfer ${t.amount > 0 ? 'from' : 'to'} ${match.account}', strong: true, onTap: () => _sorter.pick(Choice.transfer(match.account, otherId: match.id))),
      if (waiting) ChoiceTile(label: 'Wait for the email', note: 'skips it for now', strong: match == null, onTap: _sorter.skip),
      if (exact) _splitTile(split!, strong: match == null),
      if (usual != null) ChoiceTile(label: usual.categoryName, note: 'your usual', strong: match == null && !waiting && !exact, onTap: () => _sorter.pick(Choice.category(usual.categoryId, usual.categoryName))),
      if (split != null && !exact) _splitTile(split),
      for (final id in ids)
        if (byId.containsKey(id) && seen.add(id)) ChoiceTile(label: byId[id]!, onTap: () => _sorter.pick(Choice.category(id, byId[id]!))),
    ].take(4).toList();
  }

  ChoiceTile _splitTile(SplitSuggestion s, {bool strong = false}) => ChoiceTile(
        label: _splitLabel(s),
        strong: strong,
        onTap: () => _sorter.pick(Choice.split(s.parts, s.parts.length == 2 ? 'two budgets' : '${s.parts.length} budgets')),
      );

  /// The bridge writes "Split 50% Groceries + Household"; said out loud that is "Half Groceries, half Household".
  String _splitLabel(SplitSuggestion s) {
    final names = s.label.replaceFirst(RegExp(r'^Split\s+'), '').split(' + ').map((n) => n.replaceFirst(RegExp(r'^\d+(\.\d+)?%\s+'), '')).toList();
    return s.parts.length == 2 && names.length == 2 && s.parts.any((p) => p['percent'] == 50) ? 'Half ${names[0]}, half ${names[1]}' : s.label;
  }

  Widget _question(BuildContext context, InboxTransaction t) {
    final cats = _data.categories.value!.where((c) => t.amount > 0 || !c.isIncome).toList();
    final all = _allFor == t.id, moved = _movedFor == t.id;
    final accounts = [for (final a in _data.inbox.value!.accounts) if (a.id != t.accountId) a];
    final match = t.transfer;
    final muted = context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant);
    final incoming = t.amount > 0;
    return ListView(key: ValueKey(t.id), physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(20, 2, 20, 16), children: [
      _Progress(done: _sorter.log.length, total: _sorter.total),
      const SizedBox(height: 20),
      Text(shopName(t.payee), maxLines: 3, overflow: TextOverflow.ellipsis, style: context.text.headlineSmall),
      Text(incoming ? '+${money(t.amount)}' : money(t.amount.abs()), style: context.text.displaySmall!.copyWith(color: incoming ? context.tones.good : null)),
      Text('${pastDay(DateTime.parse(t.date))}${t.account.isEmpty ? '' : ', ${incoming ? 'into' : 'from'} ${t.account}'}', style: muted),
      if (usefulNote(t.notes, t.payee) case final note?)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Note: $note', maxLines: 4, overflow: TextOverflow.ellipsis, style: context.text.bodyLarge),
        ),
      if (match != null && !moved)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Panel(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            child: Text(
              'The same amount ${incoming ? 'left' : 'went into'} ${match.account} on ${monthDay(DateTime.parse(match.date))}, so this looks like your own money moving. A transfer isn’t spending.',
              style: context.text.bodyLarge,
            ),
          ),
        ),
      if (t.statement case final s?)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Panel(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            child: Text(
              s.total == null
                  ? 'This one covers a few budgets. The email that says how much goes to each hasn’t come yet. Wait for it, and the split will be ready here.'
                  : 'The emailed statement says ${money(s.total!)}, not ${money(t.amount.abs())}, so there is no split to offer. Check which one is right.',
              style: context.text.bodyLarge,
            ),
          ),
        ),
      const SizedBox(height: 20),
      Semantics(
        header: true,
        child: Text(
          moved
              ? incoming
                  ? 'Which account did it come from?'
                  : 'Which account did it go to?'
              : incoming
                  ? 'What is this money?'
                  : 'What was this for?',
          style: context.text.titleMedium,
        ),
      ),
      const SizedBox(height: 12),
      if (moved) ...[
        for (final a in accounts)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: ChoiceTile(label: a.name, onTap: () => _sorter.pick(Choice.transfer(a.name, accountId: a.id)))),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text('The other side isn’t here yet, so it is added for you. When your bank sends it, the two become one.', style: muted),
        ),
      ] else if (all)
        for (final (group, list) in underHeadings(cats)) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 8),
            child: Semantics(header: true, child: Text(group, style: context.text.titleMedium)),
          ),
          TileGrid(tiles: [for (final c in list) ChoiceTile(label: c.name, onTap: () => _sorter.pick(Choice.category(c.id, c.name)))]),
        ]
      else
        for (final o in _likely(t, cats)) Padding(padding: const EdgeInsets.only(bottom: 8), child: o),
      Wrap(alignment: WrapAlignment.spaceAround, children: [
        if (moved)
          TextButton(onPressed: () => setState(() => _movedFor = null), child: const Text('It’s not a transfer'))
        else ...[
          TextButton(onPressed: () => setState(() => _allFor = all ? null : t.id), child: Text(all ? 'Show fewer' : 'Something else')),
          TextButton(onPressed: () => _split(t, cats), child: const Text('Split it')),
          if (match == null && accounts.isNotEmpty) TextButton(onPressed: () => setState(() => _movedFor = t.id), child: const Text('It’s a transfer')),
        ],
        TextButton(onPressed: _sorter.skip, child: const Text('Skip for now')),
      ]),
    ]);
  }

  /// A purchase or deposit for more than one budget. The usual one is there to start with.
  Future<void> _split(InboxTransaction t, List<BudgetCategory> cats) async {
    final usual = t.suggestion;
    final parts = await Navigator.of(context).push(MaterialPageRoute<List<DepositPart>>(
      builder: (_) => SplitScreen(
        payee: t.payee,
        amount: t.amount,
        categories: cats,
        week: _data.week.value,
        start: [if (usual != null) DepositPart(categoryId: usual.categoryId, name: usual.categoryName, amount: 0)],
      ),
    ));
    if (parts == null || !mounted || _sorter.current?.id != t.id) return;
    _sorter.pick(parts.length == 1
        ? Choice.category(parts[0].categoryId!, parts[0].name)
        : Choice.split([for (final p in parts) p.toJson()], nameList([for (final p in parts) p.name])));
  }

  /// What happened to the last purchase, with Undo. It stays until the next one, so there is no rush.
  Widget _bar(BuildContext context) {
    final last = _sorter.log.lastOrNull;
    final alike = _sorter.problem == null ? _sorter.alike.length : 0, many = _sorter.lastCount;
    final what = many > 1 ? '$many ' : '';
    final text = _sorter.problem ??
        (last!.choice == null
            ? 'Skipped'
            : last.choice!.isTransfer
                ? _sorter.isSaved(last.item)
                    ? 'Saved as a transfer'
                    : 'Saving as a transfer…'
                : _sorter.isSaved(last.item)
                ? 'Saved ${what}to ${last.choice!.label}'
                : 'Saving ${what}to ${last.choice!.label}…');
    final fg = context.scheme.onInverseSurface;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.fromLTRB(18, 4, 4, 4),
      decoration: BoxDecoration(color: context.scheme.inverseSurface, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [Row(children: [
        Expanded(child: Semantics(liveRegion: true, child: Text(text, style: context.text.bodyMedium!.copyWith(color: fg)))),
        if (last != null && _sorter.problem == null)
          TextButton(
            onPressed: _sorter.undo,
            style: TextButton.styleFrom(foregroundColor: context.scheme.inversePrimary),
            child: const Text('Undo'),
          ),
        ]),
        if (alike > 0)
          TextButton(
            onPressed: _sorter.pickAlike,
            style: TextButton.styleFrom(foregroundColor: context.scheme.inversePrimary, padding: EdgeInsets.zero, alignment: AlignmentDirectional.centerStart),
            child: Text('Do the same for ${alike == 1 ? 'one more' : '$alike more'} from ${shopName(last!.item.payee)}'),
          ),
      ]),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.total});
  final int done, total;
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Purchase ${done + 1} of $total',
        child: total > 10
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Meter(fraction: done / total, color: context.scheme.primary),
                const SizedBox(height: 6),
                ExcludeSemantics(child: Text('${done + 1} of $total', style: context.text.bodyMedium!.copyWith(color: context.scheme.onSurfaceVariant))),
              ])
            : Row(children: [
                for (var i = 0; i < total; i++)
                  Expanded(
                    child: Container(
                      height: 6,
                      margin: EdgeInsets.only(left: i == 0 ? 0 : 6),
                      decoration: BoxDecoration(
                        color: i < done
                            ? context.scheme.primary
                            : i == done
                                ? context.scheme.primary.withValues(alpha: .5)
                                : context.tones.track,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
              ]),
      );
}
