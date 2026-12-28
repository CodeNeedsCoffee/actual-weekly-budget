import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// Two reminders: once, to move money into Checking, and every Sunday, to wrap up the week.
abstract class Reminders {
  /// False when the phone does not allow notifications for the app.
  Future<bool> schedule(DateTime at);
  Future<void> cancel();

  /// Every week from [first] on. The phone repeats it in world time, so set it again now and then: that keeps the
  /// hour right when the clocks change. [ask] is false when that happens without the person there.
  Future<bool> scheduleWeekly(DateTime first, {bool ask = true});
  Future<void> cancelWeekly();
}

class PhoneReminders implements Reminders {
  final _plugin = FlutterLocalNotificationsPlugin();
  static const _id = 1, _weeklyId = 2;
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
  Future<bool> scheduleWeekly(DateTime first, {bool ask = true}) =>
      _schedule(_weeklyId, first, 'Time to wrap up last week', 'Open Weekly Grind to start the new week.', weekly: true, ask: ask);

  Future<bool> _schedule(int id, DateTime at, String title, String body, {bool weekly = false, bool ask = true}) async {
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
      matchDateTimeComponents: weekly ? DateTimeComponents.dayOfWeekAndTime : null,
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
  Future<void> cancelWeekly() async {
    await _init();
    await _plugin.cancel(id: _weeklyId);
  }
}
