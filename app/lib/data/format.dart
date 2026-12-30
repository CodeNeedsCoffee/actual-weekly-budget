/// Everything the app says about money, days and shops, in plain words.
library;

import 'reminders.dart';

/// The clock, replaceable in tests.
DateTime Function() clock = DateTime.now;

DateTime get today => dateOnly(clock());
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Whole days from [a] to [b], whatever daylight saving does in between.
int daysBetween(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

String _thousands(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// Exact amount: "-$1,234.05".
String money(int cents) => '${cents < 0 ? '-' : ''}\$${_thousands(cents.abs() ~/ 100)}.${(cents.abs() % 100).toString().padLeft(2, '0')}';

/// Whole dollars without a sign, rounded down: never promises more than there is.
String dollars(int cents) => '\$${_thousands(cents.abs() ~/ 100)}';

/// Whole dollars without a sign, rounded up: for what is over, missing or has to be moved.
String dollarsUp(int cents) => '\$${_thousands((cents.abs() + 99) ~/ 100)}';

/// Parses "12.50", "12", "$1,200.5" into cents; null if invalid.
int? parseCents(String text) {
  final t = text.replaceAll(RegExp(r'[\s$,]'), '');
  final m = RegExp(r'^(\d{0,9})(?:\.(\d{0,2}))?$').firstMatch(t);
  if (m == null || (m[1]!.isEmpty && (m[2] ?? '').isEmpty)) return null;
  return (int.tryParse(m[1]!) ?? 0) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}

/// Cents as they are typed into a field: "", "12", "12.50".
String typedMoney(int cents) => cents == 0 ? '' : cents % 100 == 0 ? '${cents ~/ 100}' : (cents / 100).toStringAsFixed(2);

const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

String weekday(DateTime d) => _days[d.weekday - 1];
String monthDay(DateTime d) => '${_months[d.month - 1].substring(0, 3)} ${d.day}';

/// "December", from a date or a "2026-12" month.
String monthName(DateTime d) => _months[d.month - 1];
String nextMonthOf(String yearMonth) => _months[int.parse(yearMonth.substring(5, 7)) % 12];
String monthOf(String yearMonth) => _months[int.parse(yearMonth.substring(5, 7)) - 1];

/// "Friday, Jan 1".
String longDay(DateTime d) => '${weekday(d)}, ${monthDay(d)}';

/// A day ahead in a list: "Today", "Tomorrow", "Sat", or "Fri, Jan 1" once a weekday alone is unclear.
String shortDay(DateTime d) {
  final n = daysBetween(today, d);
  if (n == 0) return 'Today';
  if (n == 1) return 'Tomorrow';
  final w = weekday(d).substring(0, 3);
  return n > 1 && n < 7 ? w : '$w, ${monthDay(d)}';
}

/// A day behind: "Today", "Yesterday", "Monday", "Dec 12".
String pastDay(DateTime d) {
  final n = daysBetween(d, today);
  if (n == 0) return 'Today';
  if (n == 1) return 'Yesterday';
  return n > 1 && n < 7 ? weekday(d) : monthDay(d);
}

/// [pastDay] inside a sentence: "today", "yesterday", "Monday".
String pastDayInline(DateTime d) {
  final s = pastDay(d);
  return s == 'Today' || s == 'Yesterday' ? s.toLowerCase() : s;
}

String clockTime(DateTime d) => '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';

/// When a reminder comes: "Sundays around 10:00 AM", "Every day around 7:00 PM". The phone may be some minutes late.
String planWhen(ReminderPlan p) => '${p.day == ReminderPlan.monthEnd ? 'The last day of the month' : p.day == 0 ? 'Every day' : '${_days[p.day - 1]}s'} around ${clockTime(DateTime(2000, 1, 1, p.minutes ~/ 60, p.minutes % 60))}';

/// When a saved copy is from: "7:10 AM today", "yesterday at 7:10 PM", "Dec 12".
String savedWhen(DateTime at) => switch (daysBetween(at, today)) {
      0 => '${clockTime(at)} today',
      1 => 'yesterday at ${clockTime(at)}',
      _ => monthDay(at),
    };

String plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

/// "just now", "6 hours", "3 days"; null hours means it never happened.
String span(double hours) => hours < 1
    ? 'less than an hour'
    : hours < 48
        ? plural(hours.round(), 'hour')
        : plural((hours / 24).round(), 'day');

/// "Gas", "Gas and Gifts", "Gas, Gifts and 3 others".
String nameList(List<String> names) => switch (names.length) {
      0 => '',
      1 => names[0],
      2 => '${names[0]} and ${names[1]}',
      _ => '${names[0]}, ${names[1]} and ${plural(names.length - 2, 'other')}',
    };

/// A bank's note, or null when it only repeats the shop.
String? usefulNote(String notes, String payee) {
  final note = notes.replaceAll(RegExp(r'\s+'), ' ').trim();
  String plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final n = plain(note);
  return n.isEmpty || plain(payee).contains(n) || n == plain(shopName(payee)) ? null : note;
}

final _noise = RegExp(r'^(tst|sq|pp|paypal|pos|debit|purchase|checkcard|recurring)\s*[*\-:]+\s*', caseSensitive: false);

/// A bank's "SQ *CORNER MARKET #0412" as a person would write it: "Corner Market".
String shopName(String raw) {
  var s = raw.trim().replaceFirst(_noise, '').replaceAll(RegExp(r'[#*]\s*\d+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) return raw.trim().isEmpty ? 'Unknown shop' : raw.trim();
  if (s == s.toUpperCase()) {
    s = s.toLowerCase().replaceAllMapped(RegExp(r"(^|[\s&/.\-])([a-z])"), (m) => '${m[1]}${m[2]!.toUpperCase()}');
  }
  return s;
}
