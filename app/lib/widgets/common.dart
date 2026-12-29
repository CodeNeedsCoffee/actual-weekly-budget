import 'package:flutter/material.dart';

import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';

/// Pushes a screen with the platform's own transition.
Future<void> open(BuildContext context, Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

/// A line at the bottom. With [undo] it stays long enough to change your mind.
void say(BuildContext context, String message, {VoidCallback? undo}) => ScaffoldMessenger.of(context)
  ..clearSnackBars()
  ..showSnackBar(SnackBar(
    content: Text(message),
    duration: Duration(seconds: undo == null ? 4 : 10),
    persist: false,
    action: undo == null ? null : SnackBarAction(label: 'Undo', onPressed: undo),
  ));

/// A rounded area that groups one thought.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.color, this.padding = const EdgeInsets.all(20)});
  final Widget child;
  final Color? color;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(color: color ?? context.scheme.surfaceContainer, borderRadius: BorderRadius.circular(20)),
        child: child,
      );
}

/// How much of something is used, as a bar.
class Meter extends StatelessWidget {
  const Meter({super.key, required this.fraction, required this.color, this.height = 6});
  final double fraction, height;
  final Color color;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: Container(
          height: height,
          color: context.tones.track,
          alignment: AlignmentDirectional.centerStart,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: fraction.clamp(0, 1)),
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 350),
            curve: Curves.easeOutCubic,
            builder: (_, f, _) => FractionallySizedBox(
              widthFactor: f,
              child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height / 2))),
            ),
          ),
        ),
      );
}

/// A budget's week in words and color, the same wherever it is shown.
class BudgetTone {
  BudgetTone(BuildContext context, this.b)
      : color = b.remainingThisWeek < 0 || b.overspent > 0
            ? context.tones.over
            : !b.monthly && b.allowance > 0 && b.spentThisWeek >= b.allowance * .8
                ? context.tones.careful
                : null;
  final CategoryWeek b;
  final Color? color; // null = nothing to point out

  bool get over => b.remainingThisWeek < 0;
  String get amount => over ? dollarsUp(b.remainingThisWeek) : dollars(b.remainingThisWeek);
  String get word => over ? 'over' : 'left';
  double get used => b.allowance > 0
      ? b.spentThisWeek / b.allowance
      : over || b.overspent > 0
          ? 1
          : 0;
}

/// A choice large enough to hit without aiming.
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({super.key, required this.label, required this.onTap, this.note, this.strong = false, this.selected, this.center = false});
  final String label;
  final String? note;
  final VoidCallback onTap;
  final bool strong, center;
  final bool? selected; // null when it acts at once instead of being a selection

  @override
  Widget build(BuildContext context) {
    final under = largeText(context); // no room for the note beside the label
    final on = selected ?? false;
    final fg = strong ? context.scheme.onPrimary : context.scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: strong
            ? context.scheme.primary
            : on
                ? context.scheme.secondaryContainer
                : context.scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(width: 2, color: on ? context.scheme.primary : Colors.transparent),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start, children: [
                Flexible(
                  fit: center ? FlexFit.loose : FlexFit.tight,
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
                    Text(label, textAlign: center ? TextAlign.center : null, style: context.text.bodyLarge!.copyWith(color: fg, fontWeight: FontWeight.w500, height: 1.25)),
                    if (note != null && under) Text(note!, style: context.text.bodyMedium!.copyWith(color: fg)),
                  ]),
                ),
                if (note != null && !under) Padding(padding: const EdgeInsets.only(left: 12), child: Text(note!, style: context.text.bodyMedium!.copyWith(color: fg))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The phone's text size is set so large that things need to go under each other.
bool largeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) > 22;

/// Tiles side by side, or under each other when the text is set large.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.tiles});
  final List<Widget> tiles;
  @override
  Widget build(BuildContext context) {
    final columns = largeText(context) ? 1 : 2;
    return Column(children: [
      for (var i = 0; i < tiles.length; i += columns)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) const SizedBox(width: 8),
                Expanded(child: i + c < tiles.length ? tiles[i + c] : const SizedBox()),
              ],
            ]),
          ),
        ),
    ]);
  }
}

/// A button at the bottom of the screen, where the thumb is.
class BottomAction extends StatelessWidget {
  const BottomAction({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 12), child: SizedBox(width: double.infinity, child: child)),
      );
}
