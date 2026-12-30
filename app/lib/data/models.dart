class CategoryWeek {
  CategoryWeek({
    required this.id,
    required this.name,
    required this.group,
    required this.allowance,
    required this.spentThisWeek,
    required this.remainingThisWeek,
    required this.monthRemaining,
    required this.overspent,
    required this.usual,
    this.carry = 0,
    this.older = 0,
    this.saved = 0,
    this.monthly = false,
  });

  factory CategoryWeek.fromJson(Map<String, dynamic> j) => CategoryWeek(
        id: j['id'] as String,
        name: j['name'] as String,
        group: j['group'] as String,
        allowance: j['allowance'] as int,
        spentThisWeek: j['spentThisWeek'] as int,
        remainingThisWeek: j['remainingThisWeek'] as int,
        monthRemaining: j['monthRemaining'] as int,
        overspent: j['overspent'] as int,
        usual: j['usual'] as int? ?? j['allowance'] as int,
        carry: j['carry'] as int? ?? 0,
        older: j['older'] as int? ?? 0,
        saved: j['saved'] as int? ?? 0,
        monthly: j['pace'] == 'monthly',
      );

  bool get active => allowance != 0 || spentThisWeek != 0 || overspent != 0;

  final String id, name, group;
  final int allowance, spentThisWeek, remainingThisWeek, monthRemaining, overspent; // cents
  final int usual; // what a week normally gets
  final int carry; // what earlier weeks left (+) or went over by (-), already in [allowance]
  final int older; // what the months before rolled into this one: over (-) or left (+)
  final int saved; // what of [older] is still there, for when the month's own money runs out
  final bool monthly; // a bill or savings: only the month counts, and [remainingThisWeek] is all of it
}

/// Budgets under the heading they have in Actual.
class BudgetGroup {
  BudgetGroup(this.name, this.budgets);
  final String name;
  final List<CategoryWeek> budgets;
  int get over => budgets.where((b) => b.remainingThisWeek <= -100).length;
  int get left => budgets.fold(0, (s, b) => s + (b.remainingThisWeek > 0 ? b.remainingThisWeek : 0));
}

/// This week's budgets, and the day they run until.
class WeekView {
  WeekView({required this.date, required this.start, required this.end, required this.budgets});

  factory WeekView.fromJson(Map<String, dynamic> j) {
    final cats = j['categories'] as List;
    final date = DateTime.parse(j['date'] as String);
    // The week ends early when the month does, because the next month has its own budget.
    final monthEnd = DateTime(date.year, date.month + 1, 0);
    var end = DateTime(date.year, date.month, date.day + 6 - date.weekday % 7); // Saturday
    if (end.isAfter(monthEnd)) end = monthEnd;
    final first = DateTime(date.year, date.month);
    var start = DateTime(date.year, date.month, date.day - date.weekday % 7); // Sunday
    if (start.isBefore(first)) start = first;
    return WeekView(date: date, start: start, end: end, budgets: [for (final c in cats) CategoryWeek.fromJson(c as Map<String, dynamic>)]);
  }

  final DateTime date, start, end;
  final List<CategoryWeek> budgets;

  /// Fewer than seven when the month began or ends in the middle of the week.
  int get days => end.day - start.day + 1;
  bool get startsMonth => start.day == 1;
  bool get endsMonth => DateTime(end.year, end.month, end.day + 1).day == 1;

  /// Budgets with something going on this week: the most over first, then the least left.
  List<CategoryWeek> get active => budgets.where((b) => b.active).toList()..sort((a, b) => a.remainingThisWeek.compareTo(b.remainingThisWeek));
  /// The same headings and order as in Actual.
  late final List<BudgetGroup> groups = () {
    final by = <String, List<CategoryWeek>>{};
    for (final b in budgets) {
      (by[b.group] ??= []).add(b);
    }
    return [for (final e in by.entries) BudgetGroup(e.key, e.value)];
  }();

  List<CategoryWeek> get quiet => budgets.where((b) => !b.active).toList();
}

/// Can [cents] be spent from a budget? `no` past the month's money and what was saved before, `tight` past this week's share.
/// Worked out on the phone from numbers already on screen, so the answer is instant.
enum Verdict { yes, tight, no }

Verdict afford(int cents, CategoryWeek b) => cents > b.monthRemaining + b.saved
    ? Verdict.no
    : cents > b.remainingThisWeek
        ? Verdict.tight
        : Verdict.yes;

class Suggestion {
  Suggestion({required this.categoryId, required this.categoryName, required this.reason});
  factory Suggestion.fromJson(Map<String, dynamic> j) => Suggestion(
        categoryId: j['categoryId'] as String,
        categoryName: j['categoryName'] as String,
        reason: j['reason'] as String,
      );
  final String categoryId, categoryName, reason;
}

class SplitSuggestion {
  SplitSuggestion({required this.label, required this.parts, this.fromStatement = false});
  factory SplitSuggestion.fromJson(Map<String, dynamic> j) => SplitSuggestion(
        label: j['label'] as String,
        parts: [for (final p in j['parts'] as List) Map<String, dynamic>.from(p as Map)],
        fromStatement: j['statement'] == true,
      );
  final bool fromStatement; // exact amounts from an emailed statement
  final String label;
  final List<Map<String, dynamic>> parts; // sent back to the bridge as-is
}

/// Purchases waiting to be sorted, and the categories used most, likeliest first.
class Inbox {
  Inbox({required this.items, required this.frequent, this.accounts = const []});
  factory Inbox.fromJson(Map<String, dynamic> j) => Inbox(
        items: [for (final t in j['transactions'] as List) InboxTransaction.fromJson(t as Map<String, dynamic>)],
        frequent: [for (final id in (j['frequent'] as List?) ?? const []) id as String],
        accounts: [for (final a in (j['accounts'] as List?) ?? const []) (id: (a as Map)['id'] as String, name: a['name'] as String)],
      );
  final List<({String id, String name})> accounts; // where a transfer can go
  final List<InboxTransaction> items;
  final List<String> frequent;
}

/// Part of a deposit and the budget it goes to. Null means no budget yet.
class DepositPart {
  const DepositPart({required this.categoryId, required this.name, required this.amount});
  final String? categoryId;
  final String name;
  final int amount; // cents
  Map<String, dynamic> toJson() => {'categoryId': categoryId, 'amount': amount};
}

/// Money that came in and was sorted.
class Deposit {
  Deposit({required this.id, required this.date, required this.amount, required this.payee, required this.account, required this.parts});
  factory Deposit.fromJson(Map<String, dynamic> j) => Deposit(
        id: j['id'] as String,
        date: j['date'] as String,
        amount: j['amount'] as int,
        payee: j['payee'] as String,
        account: (j['account'] ?? '') as String,
        parts: [
          for (final p in j['parts'] as List)
            DepositPart(categoryId: (p as Map)['categoryId'] as String?, name: p['name'] as String? ?? 'Not sorted', amount: p['amount'] as int),
        ],
      );
  final String id, date, payee, account;
  final int amount;
  final List<DepositPart> parts;
}

/// Something bought from a budget, or money that came back to it, already sorted. Amounts are signed like the money.
class Purchase {
  Purchase({required this.id, required this.date, required this.amount, required this.here, required this.payee, required this.account, required this.notes, required this.parts, required this.fixed});
  factory Purchase.fromJson(Map<String, dynamic> j) => Purchase(
        id: j['id'] as String,
        date: j['date'] as String,
        amount: j['amount'] as int,
        here: j['here'] as int,
        payee: j['payee'] as String,
        account: (j['account'] ?? '') as String,
        notes: (j['notes'] ?? '') as String,
        parts: [
          for (final p in j['parts'] as List)
            DepositPart(categoryId: (p as Map)['categoryId'] as String?, name: p['name'] as String? ?? 'Not sorted', amount: p['amount'] as int),
        ],
        fixed: j['fixed'] == true,
      );
  final String id, date, payee, account, notes;
  final int amount, here; // all of it, and the part in the budget it was listed for
  final List<DepositPart> parts;
  final bool fixed; // tied to another account, so it stays where it is
}

/// What makes up a budget's month so far, newest first. [week] is the first day of this week.
class PurchaseList {
  PurchaseList({required this.week, required this.items});
  factory PurchaseList.fromJson(Map<String, dynamic> j) =>
      PurchaseList(week: j['week'] as String, items: [for (final p in j['purchases'] as List) Purchase.fromJson(p as Map<String, dynamic>)]);
  final String week;
  final List<Purchase> items;
  List<Purchase> get thisWeek => [for (final p in items) if (p.date.compareTo(week) >= 0) p];
  List<Purchase> get earlier => [for (final p in items) if (p.date.compareTo(week) < 0) p];
}

/// What [b] is missing to pay for [cents] this week, or null when it has enough.
int? shortFor(int cents, CategoryWeek b) {
  final has = b.remainingThisWeek < b.monthRemaining ? b.remainingThisWeek : b.monthRemaining;
  return cents > has ? cents - has : null;
}

/// Budgets that can give [cents] this week, the ones with the most left first. Bills and savings are not asked.
List<CategoryWeek> canGive(int cents, WeekView w, {required String except}) => [
      for (final b in w.budgets)
        if (b.id != except && !b.monthly && b.name.toLowerCase() != 'savings' && b.remainingThisWeek >= cents && b.monthRemaining >= cents) b,
    ]..sort((a, b) => b.remainingThisWeek.compareTo(a.remainingThisWeek));

/// Under the same headings, and in the same order, as in Actual.
List<(String, List<BudgetCategory>)> underHeadings(List<BudgetCategory> cats) {
  final by = <String, List<BudgetCategory>>{};
  for (final c in cats) {
    (by[c.group] ??= []).add(c);
  }
  return [for (final e in by.entries) (e.key, e.value)];
}

/// The other side of money that seems to have moved between two accounts.
class TransferMatch {
  TransferMatch({required this.id, required this.account, required this.date});
  factory TransferMatch.fromJson(Map<String, dynamic> j) => TransferMatch(id: j['id'] as String, account: j['account'] as String, date: j['date'] as String);
  final String id, account, date;
}

class InboxTransaction {
  InboxTransaction({required this.id, required this.date, required this.amount, required this.payee, required this.account, this.accountId, this.transfer, this.suggestion, this.splitSuggestion, this.statement, this.notes = ''});
  factory InboxTransaction.fromJson(Map<String, dynamic> j) => InboxTransaction(
        id: j['id'] as String,
        date: j['date'] as String,
        amount: j['amount'] as int,
        payee: j['payee'] as String,
        account: (j['account'] ?? '') as String,
        accountId: j['accountId'] as String?,
        transfer: j['transfer'] == null ? null : TransferMatch.fromJson(j['transfer'] as Map<String, dynamic>),
        suggestion: j['suggestion'] == null ? null : Suggestion.fromJson(j['suggestion'] as Map<String, dynamic>),
        splitSuggestion: j['splitSuggestion'] == null ? null : SplitSuggestion.fromJson(j['splitSuggestion'] as Map<String, dynamic>),
        statement: j['statement'] == null ? null : (total: ((j['statement'] as Map)['total'] as num?)?.toInt()),
        notes: (j['notes'] ?? '') as String,
      );
  final String id, date, payee, account, notes;
  final int amount; // cents, negative = spending
  final String? accountId;
  final TransferMatch? transfer;
  final Suggestion? suggestion;
  final SplitSuggestion? splitSuggestion;
  final ({int? total})? statement; // no total: its emailed statement has not come. A total: the statement says another amount
}

class BudgetCategory {
  BudgetCategory({required this.id, required this.name, required this.group, required this.isIncome});
  factory BudgetCategory.fromJson(Map<String, dynamic> j) => BudgetCategory(
        id: j['id'] as String,
        name: j['name'] as String,
        group: j['group'] as String,
        isIncome: j['isIncome'] as bool,
      );
  final String id, name, group;
  final bool isIncome;
}

class AccountSync {
  AccountSync({required this.id, required this.name, required this.hoursAgo, required this.latestTransaction, required this.stale});
  factory AccountSync.fromJson(Map<String, dynamic> j) => AccountSync(
        id: j['id'] as String,
        name: j['name'] as String,
        hoursAgo: (j['hoursAgo'] as num?)?.toDouble(),
        latestTransaction: j['latestTransaction'] as String?,
        stale: j['stale'] as bool,
      );
  final String id, name;
  final double? hoursAgo;
  final String? latestTransaction;
  final bool stale;
}

class SyncResult {
  SyncResult({required this.ok, required this.error, required this.accounts});
  final bool ok;
  final String? error;
  final List<AccountSync> accounts;
}

class ForecastItem {
  ForecastItem({required this.name, required this.amount, required this.kind});
  factory ForecastItem.fromJson(Map<String, dynamic> j) =>
      ForecastItem(name: j['name'] as String, amount: j['amount'] as int, kind: j['kind'] as String);
  final String name, kind; // kind: bill | income | estimate
  final int amount;
}

class ForecastDay {
  ForecastDay({required this.date, required this.items, required this.balanceWith, required this.balanceWithout});
  factory ForecastDay.fromJson(Map<String, dynamic> j) => ForecastDay(
        date: j['date'] as String,
        items: [for (final i in j['items'] as List) ForecastItem.fromJson(i as Map<String, dynamic>)],
        balanceWith: j['balanceWith'] as int,
        balanceWithout: j['balanceWithout'] as int,
      );
  final String date;
  final List<ForecastItem> items;
  final int balanceWith, balanceWithout;
}

/// Money someone in the household says they moved to Checking.
class MovedMoney {
  MovedMoney({required this.amount, required this.at, this.by = ''});
  factory MovedMoney.fromJson(Map<String, dynamic> j) =>
      MovedMoney(amount: j['amount'] as int, at: DateTime.parse(j['at'] as String).toLocal(), by: j['by'] as String? ?? '');
  final int amount;
  final DateTime at;
  final String by;
}

class Forecast {
  Forecast({required this.today, required this.status, required this.startBalance, required this.buffer, required this.lowDate, required this.lowAmount, required this.lowWithDate, required this.lowWithAmount, required this.moveFromSavings, required this.fixBefore, required this.stillShort, required this.path, required this.cardTotal, required this.warnings, this.moved});
  factory Forecast.fromJson(Map<String, dynamic> j) {
    final low = j['lowWithoutIncome'] as Map<String, dynamic>;
    final lowWith = j['lowWithIncome'] as Map<String, dynamic>;
    final fix = j['fix'] as Map<String, dynamic>?;
    return Forecast(
      today: DateTime.parse(j['today'] as String),
      status: j['status'] as String,
      startBalance: j['startBalance'] as int,
      buffer: j['buffer'] as int,
      lowDate: low['date'] as String,
      lowAmount: low['amount'] as int,
      lowWithDate: lowWith['date'] as String,
      lowWithAmount: lowWith['amount'] as int,
      moveFromSavings: fix?['moveFromSavings'] as int?,
      fixBefore: fix?['before'] as String?,
      stillShort: (fix?['stillShort'] as int?) ?? 0,
      path: [for (final d in j['path'] as List) ForecastDay.fromJson(d as Map<String, dynamic>)],
      cardTotal: j['cardTotal'] as int,
      warnings: [for (final w in j['warnings'] as List) w as String],
      moved: j['moved'] == null ? null : MovedMoney.fromJson(j['moved'] as Map<String, dynamic>),
    );
  }
  final MovedMoney? moved;
  final DateTime today;
  final String status, lowDate, lowWithDate; // ok | tight | bounce
  final int startBalance, buffer, lowAmount, lowWithAmount, stillShort, cardTotal;
  final int? moveFromSavings;
  final String? fixBefore;

  /// The last day to move money and still be in time.
  DateTime? get moveBy {
    if (fixBefore == null) return null;
    final d = DateTime.parse(fixBefore!);
    return d.isAfter(today) ? DateTime(d.year, d.month, d.day - 1) : today;
  }

  final List<ForecastDay> path;
  final List<String> warnings;
}

class Payoff {
  Payoff({required this.card, required this.cardOwed, required this.safeNow, required this.safeTotal, required this.afterIncome, required this.incomeLateDays});
  factory Payoff.fromJson(Map<String, dynamic> j) => Payoff(
        card: j['card'] as String,
        cardOwed: j['cardOwed'] as int,
        safeNow: j['safeNow'] as int,
        safeTotal: j['safeTotal'] as int,
        afterIncome: j['afterIncome'] as int,
        incomeLateDays: j['incomeLateDays'] as int,
      );
  final String card;
  final int cardOwed, safeNow, safeTotal, afterIncome, incomeLateDays;
}

/// A budget in the weekly wrap-up: what it went over by, or had left, last week.
class WrapBudget {
  WrapBudget({required this.id, required this.name, required this.amount, required this.usual, this.savings = false});
  factory WrapBudget.fromJson(Map<String, dynamic> j) =>
      WrapBudget(id: j['id'] as String, name: j['name'] as String, amount: j['amount'] as int, usual: j['usual'] as int, savings: j['savings'] as bool? ?? false);
  final String id, name;
  final int amount, usual; // cents; usual is what this week normally gets
  final bool savings;
}

/// What was decided about last week, and by whom.
class WrapDecision {
  WrapDecision({required this.moved, required this.by, this.logId, this.total = 0});
  factory WrapDecision.fromJson(Map<String, dynamic> j) =>
      WrapDecision(moved: j['how'] == 'moved', by: j['by'] as String? ?? '', logId: j['logId'] as String?, total: j['total'] as int? ?? 0);
  final bool moved; // false: carried over as it was
  final String by;
  final String? logId;
  final int total;
}

/// Last week, ready to be settled.
class WeekWrap {
  WeekWrap({required this.to, required this.over, required this.left, required this.suggested, required this.unsorted, this.decision, this.freshMonth = false});
  factory WeekWrap.fromJson(Map<String, dynamic> j) => WeekWrap(
        to: j['to'] as String,
        over: [for (final b in j['over'] as List) WrapBudget.fromJson(b as Map<String, dynamic>)],
        left: [for (final b in j['left'] as List) WrapBudget.fromJson(b as Map<String, dynamic>)],
        suggested: CoverPlan.of([for (final m in j['suggested'] as List) (from: (m as Map)['fromId'] as String, to: m['toId'] as String, amount: m['amount'] as int)]),
        unsorted: j['unsorted'] as int,
        decision: j['decision'] == null ? null : WrapDecision.fromJson(j['decision'] as Map<String, dynamic>),
        freshMonth: j['freshMonth'] as bool? ?? false,
      );
  final String to; // its last day
  final List<WrapBudget> over, left;
  final CoverPlan suggested;
  final int unsorted;
  final WrapDecision? decision;
  final bool freshMonth; // last week was in another month, which is settled by closing it

  int get totalOver => over.fold(0, (s, b) => s + b.amount);

  /// Something to ask about that nobody has answered.
  bool get waiting => decision == null && over.isNotEmpty;

  /// Changes when the numbers do, so a plan made for other numbers is not kept.
  String get key => [to, for (final b in over.followedBy(left)) '${b.id}:${b.amount}'].join('|');
}

/// How much each budget gives to each one that went over. Never changed in place.
class CoverPlan {
  const CoverPlan._(this._by);
  factory CoverPlan.of(Iterable<({String from, String to, int amount})> moves) {
    final by = <String, Map<String, int>>{};
    for (final m in moves) {
      (by[m.to] ??= {})[m.from] = m.amount;
    }
    return CoverPlan._(by);
  }
  final Map<String, Map<String, int>> _by; // over budget -> source -> cents

  Map<String, int> into(String to) => _by[to] ?? const {};
  int covered(String to) => into(to).values.fold(0, (a, b) => a + b);
  int given(String from) => _by.values.fold(0, (s, m) => s + (m[from] ?? 0));
  int get total => _by.keys.fold(0, (s, to) => s + covered(to));
  CoverPlan having(String to, Map<String, int> sources) => CoverPlan._({..._by, to: {for (final e in sources.entries) if (e.value > 0) e.key: e.value}});
  List<Map<String, Object>> get moves => [
        for (final t in _by.entries)
          for (final f in t.value.entries) {'fromId': f.key, 'toId': t.key, 'amount': f.value},
      ];
}

/// A month that can be closed: the one that ends today, or the one before.
class ClosingMonth {
  ClosingMonth({required this.month, required this.ended, required this.due, required this.unsorted, this.closedAt, this.closedBy = ''});
  factory ClosingMonth.fromJson(Map<String, dynamic> j) {
    final closed = j['closed'] as Map<String, dynamic>?;
    return ClosingMonth(
      month: j['month'] as String,
      ended: j['ended'] as bool,
      due: j['due'] as bool,
      unsorted: j['unsorted'] as int,
      closedAt: closed == null ? null : DateTime.parse(closed['at'] as String).toLocal(),
      closedBy: closed?['by'] as String? ?? '',
    );
  }
  final String month; // "2026-12"
  final bool ended; // false on its last day
  final bool due; // nobody closed it yet
  final int unsorted; // purchases of that month without a budget
  final DateTime? closedAt;
  final String closedBy;
  bool get closed => closedAt != null;
}

/// What closing a month can still settle.
class TidyPlan {
  TidyPlan({required this.extra, required this.spare, required this.sweep, required this.recovery, this.closing});
  final ClosingMonth? closing; // null when the server is too old to know
  final BalanceProposal extra;
  final RebalanceProposal spare;
  final SweepProposal? sweep; // null when no Savings budget is set up
  final Recovery recovery;

  bool get hasExtra => extra.total > 0;
  bool get hasSpare => spare.total > 0;
  bool get hasSweep => (sweep?.total ?? 0) > 0;
  int get questions => [hasExtra, hasSpare, hasSweep].where((q) => q).length;
}

class BalanceMove {
  BalanceMove({required this.name, required this.add});
  final String name;
  final int add;
}

class BalanceMonth {
  BalanceMonth({required this.month, required this.surplus, required this.used, required this.allocated, required this.overspentAfter, required this.moves});
  factory BalanceMonth.fromJson(Map<String, dynamic> j) => BalanceMonth(
        month: j['month'] as String,
        surplus: j['surplus'] as int,
        used: j['used'] as int,
        allocated: j['allocated'] as int,
        overspentAfter: j['overspentAfter'] as int,
        moves: [for (final m in j['moves'] as List) BalanceMove(name: (m as Map)['name'] as String, add: m['add'] as int)],
      );
  final String month;
  final int surplus, used, allocated, overspentAfter;
  final List<BalanceMove> moves;
}

class BalanceProposal {
  BalanceProposal({required this.id, required this.from, required this.to, required this.total, required this.months});
  factory BalanceProposal.fromJson(Map<String, dynamic> j) => BalanceProposal(
        id: j['id'] as String,
        from: j['from'] as String,
        to: j['to'] as String,
        total: j['totalAllocated'] as int,
        months: [for (final m in j['months'] as List) BalanceMonth.fromJson(m as Map<String, dynamic>)],
      );
  final String id, from, to;
  final int total;
  final List<BalanceMonth> months;
}

class BalanceLogEntry {
  BalanceLogEntry({required this.id, required this.at, required this.kind, required this.total, required this.cells, this.by = '', this.names = const []});
  factory BalanceLogEntry.fromJson(Map<String, dynamic> j) => BalanceLogEntry(
        id: j['id'] as String,
        at: j['at'] as String,
        kind: j['kind'] as String,
        total: (j['kind'] == 'rebalance' || j['kind'] == 'sweep' || j['kind'] == 'wrap' || j['kind'] == 'move')
            ? (j['moved'] as int? ?? 0)
            : (j['used'] as Map).values.fold<int>(0, (s, v) => s + (v as int)),
        cells: j['cells'] as int,
        by: j['by'] as String? ?? '',
        names: [for (final n in (j['names'] as List?) ?? const []) n as String],
      );
  final List<String> names; // of a move between two budgets: from, to
  final String id, at, kind; // kind: apply | rebalance | sweep | wrap | move | manual
  final String by; // who made the change, when the server knows
  final int total, cells;
}

class RebalanceMove {
  RebalanceMove({required this.month, required this.from, required this.to, required this.amount});
  final String month, from, to;
  final int amount;
}

class RebalanceProposal {
  RebalanceProposal({required this.id, required this.from, required this.to, required this.includeSavings, required this.total, required this.moves, required this.overspentAfter});
  factory RebalanceProposal.fromJson(Map<String, dynamic> j) {
    final after = j['overspentAfter'] as List;
    return RebalanceProposal(
      id: j['id'] as String,
      from: j['from'] as String,
      to: j['to'] as String,
      includeSavings: j['includeSavings'] as bool,
      total: j['total'] as int,
      moves: [
        for (final m in j['moves'] as List)
          RebalanceMove(month: (m as Map)['month'] as String, from: m['from'] as String, to: m['to'] as String, amount: m['amount'] as int)
      ],
      overspentAfter: after.isEmpty ? 0 : (after.last as Map)['amount'] as int,
    );
  }
  final String id, from, to;
  final bool includeSavings;
  final int total, overspentAfter; // overspentAfter: last month in range, cents (negative)
  final List<RebalanceMove> moves;
}

class SweepTake {
  SweepTake({required this.name, required this.amount});
  final String name;
  final int amount;
}

class SweepCash {
  SweepCash({required this.lowAfter, required this.lowDate, required this.safe});
  final int lowAfter;
  final String lowDate;
  final bool safe;
}

class SweepProposal {
  SweepProposal({required this.id, required this.month, required this.free, required this.total, required this.takes, required this.stillOverspent, required this.cash});
  factory SweepProposal.fromJson(Map<String, dynamic> j) {
    final cash = j['cash'] as Map<String, dynamic>?;
    return SweepProposal(
      id: j['id'] as String,
      month: j['month'] as String,
      free: j['free'] as int,
      total: j['total'] as int,
      takes: [for (final t in j['takes'] as List) SweepTake(name: (t as Map)['name'] as String, amount: t['amount'] as int)],
      stillOverspent: j['stillOverspent'] as int,
      cash: cash == null
          ? null
          : SweepCash(lowAfter: cash['lowAfter'] as int, lowDate: cash['lowDate'] as String, safe: cash['safe'] as bool),
    );
  }
  final String id, month;
  final int free, total, stillOverspent; // cents
  final List<SweepTake> takes;
  final SweepCash? cash;
}

class RecoveryMonth {
  RecoveryMonth({required this.month, required this.complete, required this.extra, required this.applied, required this.overspent});
  factory RecoveryMonth.fromJson(Map<String, dynamic> j) => RecoveryMonth(
        month: j['month'] as String,
        complete: j['complete'] as bool,
        extra: j['extra'] as int,
        applied: j['applied'] as int,
        overspent: j['overspent'] as int,
      );
  final String month;
  final bool complete;
  final int extra, applied, overspent; // cents; overspent is the running shortfall (positive)
}

class Recovery {
  Recovery({required this.months, required this.totalExtra, required this.applied, required this.poolRemaining, required this.overspentNow, required this.leftToRecover});
  factory Recovery.fromJson(Map<String, dynamic> j) => Recovery(
        months: [for (final m in j['months'] as List) RecoveryMonth.fromJson(m as Map<String, dynamic>)],
        totalExtra: j['totalExtra'] as int,
        applied: j['applied'] as int,
        poolRemaining: j['poolRemaining'] as int,
        overspentNow: j['overspentNow'] as int,
        leftToRecover: j['leftToRecover'] as int,
      );
  final List<RecoveryMonth> months;
  final int totalExtra, applied, poolRemaining, overspentNow, leftToRecover;
}
