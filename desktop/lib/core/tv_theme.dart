import 'package:flutter/material.dart';

/// Android TV: Material buttons get the same white ring as [Tap] when the remote is on them
/// (their own focus tint is too faint to see from the sofa).
ThemeData tvTheme(ThemeData base) {
  final side = WidgetStateProperty.resolveWith<BorderSide?>(
    (s) => s.contains(WidgetState.focused) ? const BorderSide(color: Colors.white, width: 3) : null,
  );
  final style = ButtonStyle(side: side);
  return base.copyWith(
    // List rows (Settings) show focus as a tint: make it clearly visible.
    focusColor: Colors.white.withValues(alpha: 0.22),
    listTileTheme: base.listTileTheme.copyWith(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    segmentedButtonTheme: SegmentedButtonThemeData(style: style),
    filledButtonTheme: FilledButtonThemeData(style: style),
    textButtonTheme: TextButtonThemeData(style: style),
    outlinedButtonTheme: OutlinedButtonThemeData(style: style),
    elevatedButtonTheme: ElevatedButtonThemeData(style: style),
    iconButtonTheme: IconButtonThemeData(style: style),
    switchTheme: SwitchThemeData(
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.white : null),
      trackOutlineWidth: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? 3.0 : null),
    ),
  );
}
