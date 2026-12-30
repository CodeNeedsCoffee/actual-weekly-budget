import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_data.dart';
import '../data/bridge_client.dart';
import '../data/reminders.dart';
import '../theme.dart';
import 'ahead_screen.dart';
import 'more_screen.dart';
import 'sort_screen.dart';
import 'week_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.client, this.onDisconnect, this.reminders});
  final BridgeClient client;
  final VoidCallback? onDisconnect;
  final Reminders? reminders;
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late final _data = AppData(widget.client, reminders: widget.reminders);
  int _index = 0;
  Timer? _often; // keeps an open app up to date with what the other person does

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _data.loadAll();
    _keepFresh();
  }

  void _keepFresh() => _often ??= Timer.periodic(const Duration(minutes: 1), (_) => _data.refreshIfOld());

  @override
  void dispose() {
    _often?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _data.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _data.refreshIfOld();
      _keepFresh();
    } else {
      _often?.cancel();
      _often = null;
    }
  }

  void _go(int i) {
    setState(() => _index = i);
    _data.refreshIfOld();
  }

  void _disconnect() {
    if (_data.reminderSet != null) _data.cancelReminder();
    for (final MapEntry(key: what, value: p) in _data.plans.entries.toList()) {
      if (p.on) _data.setPlan(what, p.having(on: false));
    }
    widget.onDisconnect?.call();
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: Theme.of(context).brightness == Brightness.light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
        child: PopScope(
          canPop: _index == 0, // Back goes to this week first, then out
          onPopInvokedWithResult: (done, _) {
            if (!done) _go(0);
          },
          child: Scaffold(
            body: _underDemoBar(context, IndexedStack(index: _index, children: [
              WeekScreen(data: _data, onSort: () => _go(1), onAhead: () => _go(2)),
              SortScreen(data: _data, onDone: () => _go(0)),
              AheadScreen(data: _data),
              MoreScreen(data: _data, onDisconnect: _disconnect, onSort: () => _go(1)),
            ])),
            bottomNavigationBar: ListenableBuilder(listenable: _data, builder: (context, _) => _bar(context)),
          ),
        ),
      );

  /// In the demo a strip above every tab says that the numbers are made up, and is the way out.
  Widget _underDemoBar(BuildContext context, Widget tabs) => !widget.client.demo
      ? tabs
      : Column(children: [
          Material(
            color: context.scheme.secondaryContainer,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
                child: Row(children: [
                  Expanded(child: Text('Demo with made-up numbers', style: context.text.bodyMedium!.copyWith(color: context.scheme.onSecondaryContainer))),
                  TextButton(onPressed: _disconnect, child: const Text('Leave')),
                ]),
              ),
            ),
          ),
          Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: tabs)),
        ]);

  Widget _bar(BuildContext context) {
    final sort = _data.sorter.unsorted;
    final more = _data.months.isEmpty ? ((_data.tidy.value?.questions ?? 0) > 0 ? 1 : 0) : _data.months.where((m) => m.due).length;
    final waiting = more + _data.staleAccounts;
    Widget badge(int n, IconData icon) => Badge(isLabelVisible: n > 0, label: Text(n > 99 ? '99+' : '$n'), child: Icon(icon));
    return NavigationBar(
      selectedIndex: _index,
      onDestinationSelected: _go,
      destinations: [
        const NavigationDestination(icon: Icon(Icons.calendar_view_week_outlined), label: 'This week'),
        NavigationDestination(icon: badge(sort, Icons.inbox_outlined), label: 'Sort'),
        NavigationDestination(
          icon: Badge(
            isLabelVisible: _data.checkingAlert,
            backgroundColor: context.tones.careful,
            textColor: context.scheme.surface,
            label: const Text('!', semanticsLabel: 'Checking needs attention'),
            child: const Icon(Icons.calendar_today_outlined),
          ),
          label: 'Coming up',
        ),
        NavigationDestination(icon: badge(waiting, Icons.more_horiz), label: 'More'),
      ],
    );
  }
}
