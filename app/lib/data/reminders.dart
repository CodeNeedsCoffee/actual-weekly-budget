import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// One reminder at a time: to move money into Checking.
abstract class Reminders {
  /// False when the phone does not allow notifications for the app.
  Future<bool> schedule(DateTime at);
  Future<void> cancel();
}

class PhoneReminders implements Reminders {
  final _plugin = FlutterLocalNotificationsPlugin();
  static const _id = 1;
  Future<void>? _ready;

  Future<void> _init() => _ready ??= _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_reminder'),
          iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
        ),
      );

  @override
  Future<bool> schedule(DateTime at) async {
    await _init();
    final allowed = await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission() ??
        await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(alert: true, sound: true) ??
        false;
    if (!allowed) return false;
    await _plugin.zonedSchedule(
      id: _id,
      // No amounts: a notification can be read on a locked phone.
      title: 'Time to move money to Checking',
      body: 'Open Weekly Grind to see how much.',
      scheduledDate: tz.TZDateTime.from(at, tz.UTC),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('reminders', 'Reminders', channelDescription: 'Reminders you asked for', importance: Importance.high),
        iOS: DarwinNotificationDetails(),
      ),
      // Close enough is fine, and exact alarms need a special permission.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
    return true;
  }

  @override
  Future<void> cancel() async {
    await _init();
    await _plugin.cancel(id: _id);
  }
}
