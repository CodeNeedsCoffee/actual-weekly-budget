import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The chosen theme; changes rebuild the app.
final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);

Future<void> loadSettings() async {
  try {
    final p = await SharedPreferences.getInstance();
    themeMode.value = ThemeMode.values.asNameMap()[p.getString('theme')] ?? ThemeMode.system;
  } catch (_) {}
}

Future<void> setThemeMode(ThemeMode mode) async {
  themeMode.value = mode;
  try {
    final p = await SharedPreferences.getInstance();
    await p.setString('theme', mode.name);
  } catch (_) {}
}
