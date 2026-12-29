import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kDebugMode, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/bridge_client.dart';
import 'data/cache.dart';
import 'data/demo.dart';
import 'data/vault.dart';
import 'data/settings.dart';
import 'screens/home_shell.dart';
import 'theme.dart';
import 'widgets/site_links.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadSettings();
  runApp(const ProviderScope(child: WeeklyBudgetApp()));
}

final _navigator = GlobalKey<NavigatorState>();

class WeeklyBudgetApp extends StatelessWidget {
  const WeeklyBudgetApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: themeMode,
        builder: (_, mode, _) => MaterialApp(
          title: 'Weekly Grind',
          navigatorKey: _navigator,
          themeMode: mode,
          theme: appTheme(Brightness.light),
          darkTheme: appTheme(Brightness.dark),
          // Around the navigator, not inside a route, so the lock covers every screen, dialog and sheet.
          builder: (_, child) => AppLock(child: child!),
          home: const _Home(),
        ),
      );
}

/// How long the app can sit in the background before it asks for biometrics again.
@visibleForTesting
Duration lockAfter = const Duration(seconds: 30);

bool get _iPhone => defaultTargetPlatform == TargetPlatform.iOS;

/// What this phone calls the check that opens the saved login.
String get _unlockWith => _iPhone ? 'Face ID or passcode' : 'fingerprint or PIN';

/// Keeps the app locked until the device owner proves it is them (biometrics, or the device PIN).
/// The saved login and the key that encrypts the offline copy are only released by that check.
class AppLock extends StatefulWidget {
  const AppLock({super.key, required this.child});
  final Widget child;
  @override
  State<AppLock> createState() => _AppLockState();
}

class _AppLockState extends State<AppLock> with WidgetsBindingObserver {
  final _vault = Vault();
  BridgeClient? _client;
  bool _locked = true; // true until the check passes
  bool _busy = false;
  bool _hidden = false; // the app is not in the foreground: cover it so recents shows nothing
  bool _needsLogin = false;
  String? _message;
  String? _notice; // shown on the connect screen
  DateTime? _pausedAt;
  int _unlocks = 0; // each unlock starts the home screen afresh, so it never shows old numbers

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _unlock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final away = state != AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused) _pausedAt ??= DateTime.now();
    if (state == AppLifecycleState.resumed) {
      final since = _pausedAt;
      _pausedAt = null;
      if (!_locked && _client?.demo != true && since != null && DateTime.now().difference(since) > lockAfter) {
        _navigator.currentState?.popUntil((r) => r.isFirst);
        setState(() => _locked = true);
        _unlock();
      }
    }
    if (_hidden != away) setState(() => _hidden = away);
  }

  Future<void> _unlock() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      var s = await _vault.hasLogin ? await _vault.open() : null;
      await EncryptedCache.removeLegacy();
      String? notice;
      if (s != null) {
        try {
          BridgeClient.checkAddress(s.url, allowInsecure: kDebugMode);
        } on BridgeException {
          // A login saved by an older version over plain http: drop it, the token may have been exposed.
          await _vault.wipe();
          s = null;
          notice = 'The saved address did not use https, so it was removed. Enter an https address, and change the token on your server.';
        }
      }
      if (!mounted) return;
      setState(() {
        _client = s == null ? null : _clientFor(s);
        _needsLogin = s == null;
        _notice = notice;
        _locked = false;
        _unlocks++;
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'That didn’t work. Use your $_unlockWith.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  BridgeClient _clientFor(Session s) => BridgeClient(
        baseUrl: s.url,
        token: s.token,
        cache: EncryptedCache(s.cacheKey),
        allowInsecure: kDebugMode, // release builds only ever talk https
        accessId: s.accessId,
        accessSecret: s.accessSecret,
      );

  Future<void> _saveLogin(String url, String token, String? accessId, String? accessSecret) async {
    final s = Session.create(url: url, token: token, accessId: accessId, accessSecret: accessSecret);
    await _vault.save(s); // asks for biometrics once more to protect the new login
    if (!mounted) return;
    setState(() {
      _client = _clientFor(s);
      _needsLogin = false;
    });
  }

  /// Works without a login, and leaves a saved one alone: the lock screen offers it when the phone cannot unlock.
  void _startDemo() => setState(() {
        _client = demoClient();
        _needsLogin = _locked = false;
        _unlocks++;
      });

  Future<void> _disconnect() async {
    if (_client?.demo == true) {
      setState(() {
        _client = null;
        _locked = true;
      });
      return _unlock(); // to the connect screen, or to the login that was there
    }
    try {
      await _client?.cache?.clear();
    } catch (_) {}
    await _vault.wipe();
    if (mounted) {
      setState(() {
        _client = null;
        _needsLogin = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => _Session(
        client: _locked ? null : _client,
        needsLogin: _needsLogin,
        notice: _notice,
        unlocks: _unlocks,
        onConnect: _saveLogin,
        onDisconnect: _disconnect,
        onDemo: _startDemo,
        child: Stack(fit: StackFit.expand, children: [
          ExcludeFocus(
            excluding: _locked,
            child: ExcludeSemantics(excluding: _locked, child: widget.child),
          ),
          if (_locked) _LockScreen(busy: _busy, message: _message, onUnlock: _unlock, onDemo: _startDemo),
          if (_hidden && !_locked) const _Cover(),
        ]),
      );
}

/// Hands the unlocked session down to the home route.
class _Session extends InheritedWidget {
  const _Session({
    required this.client,
    required this.needsLogin,
    required this.notice,
    required this.unlocks,
    required this.onConnect,
    required this.onDisconnect,
    required this.onDemo,
    required super.child,
  });
  final BridgeClient? client; // null while locked
  final bool needsLogin;
  final String? notice;
  final int unlocks;
  final Future<void> Function(String url, String token, String? accessId, String? accessSecret) onConnect;
  final VoidCallback onDisconnect, onDemo;

  @override
  bool updateShouldNotify(_Session old) =>
      client != old.client || needsLogin != old.needsLogin || notice != old.notice || unlocks != old.unlocks;
}

class _Home extends StatelessWidget {
  const _Home();
  @override
  Widget build(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<_Session>()!;
    if (s.needsLogin) return ConnectScreen(onConnect: s.onConnect, onDemo: s.onDemo, notice: s.notice);
    if (s.client == null) return const Scaffold();
    return HomeShell(key: ValueKey(s.unlocks), client: s.client!, onDisconnect: s.onDisconnect);
  }
}

class _Cover extends StatelessWidget {
  const _Cover();
  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Center(child: Icon(Icons.lock_outline, size: 64, color: Theme.of(context).colorScheme.outline)),
      );
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({required this.busy, required this.message, required this.onUnlock, required this.onDemo});
  final bool busy;
  final String? message;
  final VoidCallback onUnlock, onDemo;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.lock_outline, size: 64, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 16),
              Text('Weekly Grind is locked', style: context.text.headlineSmall),
              if (message != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(message!, textAlign: TextAlign.center, style: context.text.bodyLarge)),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: busy ? null : onUnlock,
                icon: Icon(_iPhone ? Icons.lock_open_outlined : Icons.fingerprint),
                label: const Text('Unlock'),
              ),
              // A phone without a fingerprint or PIN cannot get past this, but can still look around.
              if (message != null) Padding(padding: const EdgeInsets.only(top: 8), child: TextButton(onPressed: busy ? null : onDemo, child: const Text('Try the demo'))),
            ]),
          ),
        ),
      );
}

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.onConnect, required this.onDemo, this.notice});
  final Future<void> Function(String url, String token, String? accessId, String? accessSecret) onConnect;
  final VoidCallback onDemo;
  final String? notice;
  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _url = TextEditingController();
  final _token = TextEditingController();
  final _accessId = TextEditingController();
  final _accessSecret = TextEditingController();
  String? _status;

  bool _busy = false;

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      await _tryConnect();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String? s) {
    if (mounted) setState(() => _status = s);
  }

  Future<void> _tryConnect() async {
    final token = _token.text.trim();
    final id = _accessId.text.trim(), secret = _accessSecret.text.trim();
    if (id.isEmpty != secret.isEmpty) {
      _say('Fill in both the client ID and the secret, or leave both empty.');
      return;
    }
    try {
      final url = BridgeClient.checkAddress(_url.text, allowInsecure: kDebugMode);
      _say(null);
      await BridgeClient(
        baseUrl: url,
        token: token,
        allowInsecure: kDebugMode,
        accessId: id.isEmpty ? null : id,
        accessSecret: secret.isEmpty ? null : secret,
      ).health();
      _say('Connected. Confirm it’s you to save the login.');
      await widget.onConnect(url, token, id.isEmpty ? null : id, secret.isEmpty ? null : secret);
    } on BridgeException catch (e) {
      _say('${e.message}.');
    } catch (_) {
      _say('The login wasn’t saved. Try again, and confirm with your $_unlockWith.');
    }
  }

  @override
  void dispose() {
    for (final c in [_url, _token, _accessId, _accessSecret]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _field(TextEditingController c, String label, {String? help, bool secret = false, TextInputType? keyboard, VoidCallback? onDone}) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TextField(
          controller: c,
          obscureText: secret,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: keyboard,
          textInputAction: onDone == null ? TextInputAction.next : TextInputAction.done,
          onSubmitted: onDone == null ? null : (_) => onDone(),
          decoration: InputDecoration(labelText: label, helperText: help, helperMaxLines: 3, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 32, 20, 20), children: [
            Semantics(header: true, child: Text('Connect to your budget', style: context.text.headlineMedium)),
            const SizedBox(height: 8),
            Text('You only do this once. Your login stays on this phone, behind your $_unlockWith.', style: context.text.bodyLarge),
            if (widget.notice != null)
              Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: context.tones.carefulPanel, borderRadius: BorderRadius.circular(16)),
                child: Text(widget.notice!, style: context.text.bodyLarge),
              ),
            const SizedBox(height: 8),
            _field(_url, 'Server address', help: 'It starts with https://', keyboard: TextInputType.url),
            _field(_token, 'Token', help: 'Your own token from the server. Each person has a different one', secret: true, onDone: _busy ? null : _connect),
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              title: Text('I use Cloudflare Access', style: context.text.bodyLarge),
              children: [
                _field(_accessId, 'Client ID'),
                _field(_accessSecret, 'Client secret', secret: true),
                const SizedBox(height: 12),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _busy ? null : _connect, child: Text(_busy ? 'Connecting…' : 'Connect')),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Semantics(liveRegion: true, child: Text(_status!, style: context.text.bodyLarge)),
              ),
            const SizedBox(height: 28),
            Semantics(header: true, child: Text('Just looking?', style: context.text.titleMedium)),
            const SizedBox(height: 4),
            Text('The demo has made-up numbers. It needs no server and sends nothing.', style: context.text.bodyLarge),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _busy ? null : widget.onDemo, child: const Text('Try the demo')),
            const SizedBox(height: 20),
            const SiteLinks(),
          ]),
        ),
      );
}
