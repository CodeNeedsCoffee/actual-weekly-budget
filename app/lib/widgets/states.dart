import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../theme.dart';

/// Pull down to read everything again. [child] has to scroll, also when it is short.
class Refreshable extends StatelessWidget {
  const Refreshable({super.key, required this.data, required this.child});
  final AppData data;
  final Widget child;
  @override
  Widget build(BuildContext context) => RefreshIndicator(onRefresh: data.loadAll, child: child);
}

/// The same as pulling down, for those who cannot or do not know to.
class RefreshButton extends StatelessWidget {
  const RefreshButton({super.key, required this.data, required this.slot});
  final AppData data;
  final Slot<Object?> slot;
  @override
  Widget build(BuildContext context) =>
      IconButton(tooltip: 'Refresh', onPressed: slot.loading ? null : data.loadAll, icon: const Icon(Icons.refresh));
}

/// Shows a slot's value, or what stands in for it: a spinner on the first load, a way to retry when that failed.
class SlotView<T> extends StatelessWidget {
  const SlotView({super.key, required this.slot, required this.onRetry, required this.builder});
  final Slot<T> slot;
  final Future<void> Function() onRetry;
  final Widget Function(BuildContext context, T value) builder;

  @override
  Widget build(BuildContext context) {
    final v = slot.value;
    if (v != null) return builder(context, v);
    if (slot.error != null && !slot.loading) return ErrorView(message: '${slot.error}.', onRetry: onRetry);
    return const Center(child: CircularProgressIndicator(semanticsLabel: 'Loading'));
  }
}

/// A failed load: what went wrong and a way to try again.
class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.cloud_off, size: 48, color: context.scheme.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(message, textAlign: TextAlign.center, style: context.text.titleMedium),
            const SizedBox(height: 20),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ]),
        ),
      );
}

/// The end of a task: a big check mark, what happened, and what to do next.
class DoneView extends StatelessWidget {
  const DoneView({super.key, required this.title, required this.message, this.actions = const []});
  final String title, message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (_, box) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(color: context.scheme.secondaryContainer, shape: BoxShape.circle),
                  child: Icon(Icons.check, size: 48, color: context.scheme.primary),
                ),
                const SizedBox(height: 20),
                Semantics(header: true, liveRegion: true, child: Text(title, textAlign: TextAlign.center, style: context.text.headlineMedium)),
                const SizedBox(height: 10),
                Text(message, textAlign: TextAlign.center, style: context.text.bodyLarge!.copyWith(color: context.scheme.onSurfaceVariant)),
                const SizedBox(height: 28),
                for (final a in actions) Padding(padding: const EdgeInsets.only(bottom: 4), child: a),
              ]),
            ),
          ),
        ),
      );
}

/// Says so when the numbers are a saved copy, with a way to try again. Takes no room otherwise.
class OfflineNote extends StatelessWidget {
  const OfflineNote({super.key, required this.data, this.slot});
  final AppData data;
  final Slot<Object?>? slot; // a load that failed while older numbers are still showing

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<DateTime?>(
        valueListenable: data.client.offlineSince,
        builder: (context, since, _) {
          final error = slot?.value != null ? slot?.error : null;
          if (since == null && error == null) return const SizedBox.shrink();
          return Container(
            margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            padding: const EdgeInsets.fromLTRB(18, 10, 4, 10),
            decoration: BoxDecoration(color: context.scheme.surfaceContainer, borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              Icon(Icons.cloud_off, color: context.scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(since == null ? '$error.' : 'Can’t connect right now. These numbers are from ${savedWhen(since)}.', style: context.text.bodyMedium),
              ),
              TextButton(onPressed: data.loadAll, child: const Text('Try again')),
            ]),
          );
        },
      );
}
