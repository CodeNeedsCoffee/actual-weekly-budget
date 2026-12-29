import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// The reminders that come back by themselves.
enum Repeating { wrap, sort }

/// When a repeating reminder comes. [day] is a weekday (1 is Monday, 7 is Sunday), or 0 for every day.
class ReminderPlan {
  const ReminderPlan({this.on = false, required this.day, required this.minutes});
  final bool on;
  final int day;
  final int minutes; // after midnight

  ReminderPlan having({bool? on, int? day, int? minutes}) => ReminderPlan(on: on ?? this.on, day: day ?? this.day, minutes: minutes ?? this.minutes);

  DateTime next(DateTime now) {
    DateTime at(int days) => DateTime(now.year, now.month, now.day + days, minutes ~/ 60, minutes % 60);
    final days = day == 0 ? 0 : (day - now.weekday) % 7;
    return at(days).isAfter(now) ? at(days) : at(days + (day == 0 ? 1 : 7));
  }

  Map<String, Object> toJson() => {'on': on, 'day': day, 'minutes': minutes};
  static ReminderPlan? read(Object? j) => j is Map ? ReminderPlan(on: j['on'] as bool, day: j['day'] as int, minutes: j['minutes'] as int) : null;
}

/// A reminder that comes once, to move money into Checking, and the ones that repeat.
abstract class Reminders {
  /// False when the phone does not allow notifications for the app.
  Future<bool> schedule(DateTime at);
  Future<void> cancel();

  /// Every week from [first] on, or every day. The phone repeats it in world time, so set it again now and then: that keeps the
  /// hour right when the clocks change. [ask] is false when that happens without the person there.
  Future<bool> repeat(Repeating what, DateTime first, {bool daily = false, bool ask = true});
  Future<void> cancelRepeating(Repeating what);
}

class PhoneReminders implements Reminders {
  final _plugin = FlutterLocalNotificationsPlugin();
  static const _id = 1;
  static int _repeatId(Repeating what) => switch (what) { Repeating.wrap => 2, Repeating.sort => 3 };
  Future<void>? _ready;

  Future<void> _init() => _ready ??= _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_reminder'),
          iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
        ),
      );

  @override
  Future<bool> schedule(DateTime at) => _schedule(_id, at, 'Time to move money to Checking', 'Open Weekly Grind to see how much.');

  @override
  Future<bool> repeat(Repeating what, DateTime first, {bool daily = false, bool ask = true}) {
    final (title, body) = switch (what) {
      Repeating.wrap => ('Time to wrap up last week', 'Open Weekly Grind to start the new week.'),
      Repeating.sort => ('Anything to sort?', 'Open Weekly Grind to see if there are new purchases.'),
    };
    return _schedule(_repeatId(what), first, title, body, every: daily ? DateTimeComponents.time : DateTimeComponents.dayOfWeekAndTime, ask: ask);
  }

  Future<bool> _schedule(int id, DateTime at, String title, String body, {DateTimeComponents? every, bool ask = true}) async {
    await _init();
    final allowed = !ask || await _allowed();
    if (!allowed) return false;
    await _plugin.zonedSchedule(
      id: id,
      // No amounts: a notification can be read on a locked phone.
      title: title,
      body: body,
      scheduledDate: tz.TZDateTime.from(at, tz.UTC),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('reminders', 'Reminders', channelDescription: 'Reminders you asked for', importance: Importance.high),
        iOS: DarwinNotificationDetails(),
      ),
      // Close enough is fine, and exact alarms need a special permission.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: every,
    );
    return true;
  }

  Future<bool> _allowed() async {
    final allowed = await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission() ??
        await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(alert: true, sound: true) ??
        false;
    return allowed;
  }

  @override
  Future<void> cancel() async {
    await _init();
    await _plugin.cancel(id: _id);
  }

  @override
  Future<void> cancelRepeating(Repeating what) async {
    await _init();
    await _plugin.cancel(id: _repeatId(what));
  }
}
