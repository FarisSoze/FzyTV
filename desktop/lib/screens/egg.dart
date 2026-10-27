import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/tap_burst.dart';
import '../core/ui.dart';

/// Written by the human; keep every word and comma.
const eggText = 'البرنامج اهداء لمن ولِد من رحم المعاناة, يا من كل البرامج تعانده وكل الاجهزة تخرب على يده, العظيم ابو منور';

/// The card shows a line break after each comma (the text itself is unchanged).
List<String> eggLines() => eggText.replaceAll(', ', ',\n').split('\n');

/// Wraps the FzyTV logo: 7 quick clicks open a small card. Looks and behaves like plain text otherwise.
class EggTrigger extends StatefulWidget {
  const EggTrigger({super.key, required this.child});
  final Widget child;
  @override
  State<EggTrigger> createState() => _EggTriggerState();
}

class _EggTriggerState extends State<EggTrigger> {
  final _burst = TapBurst();

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_burst.tap()) showEgg(context);
        },
        child: widget.child,
      );
}

Future<void> showEgg(BuildContext context) => showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'egg',
      barrierColor: Colors.black.withValues(alpha: 0.45),
      transitionDuration: const Duration(milliseconds: 260),
      transitionBuilder: (_, a, __, child) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)), child: child),
      ),
      pageBuilder: (context, _, __) => const EggCard(),
    );

/// The card: dismissed by a click anywhere, Esc, Enter or Space.
class EggCard extends StatelessWidget {
  const EggCard({super.key});

  @override
  Widget build(BuildContext context) {
    void close() => Navigator.of(context).maybePop();
    final lines = eggLines();
    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent &&
            (e.logicalKey == LogicalKeyboardKey.escape || e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.space)) {
          close();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: close,
        child: Center(
          child: Material(
            type: MaterialType.transparency,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Glass(
                radius: 32,
                blur: 30,
                opacity: 0.10,
                padding: const EdgeInsets.fromLTRB(44, 34, 44, 32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final (i, l) in lines.indexed)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : (i == lines.length - 1 ? 18 : 6)),
                      child: Text(l,
                          style: i == lines.length - 1 ? th(30, w: 500, color: AppColors.accent) : th(21, height: 1.6),
                          textAlign: TextAlign.center),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
