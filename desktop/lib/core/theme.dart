import 'package:flutter/widgets.dart';

/// One colour theme. Ids and Arabic names match the Apple TV app; the id is saved in settings
/// and in the backup (`settings.theme`). Anything unknown or missing means orange.
class AppTheme {
  const AppTheme(this.id, this.name, {required this.accent, required this.second, required this.bg, this.glow});
  final String id;
  final String name; // Arabic, shown in Settings
  final Color accent; // buttons, headings, focus, progress
  final Color second; // the second colour (chips, highlighted categories)
  final Color bg;
  /// Colour of the wallpaper glow. Null: the wallpaper as drawn (orange).
  final Color? glow;

  static const orange = AppTheme('orange', 'برتقالي',
      accent: Color(0xFFFF8C38), second: Color(0xFF7D6BFF), bg: Color(0xFF07070C));
  static const navy = AppTheme('navy', 'أزرق غامق',
      accent: Color(0xFF4C7DFF), second: Color(0xFF3FD0E6), bg: Color(0xFF05070F), glow: Color(0xFF2F5BFF));
  static const emerald = AppTheme('emerald', 'أخضر زمردي',
      accent: Color(0xFF2ECC8F), second: Color(0xFFE7C66B), bg: Color(0xFF050A08), glow: Color(0xFF14C07C));
  static const purple = AppTheme('purple', 'بنفسجي',
      accent: Color(0xFFA066FF), second: Color(0xFFFF7AB8), bg: Color(0xFF08060E), glow: Color(0xFF8A3DFF));

  static const all = [orange, navy, emerald, purple];

  static AppTheme byId(String? id) => all.firstWhere((t) => t.id == id, orElse: () => orange);

  /// The theme on screen now.
  static final current = ValueNotifier<AppTheme>(orange);

  /// Switch theme live: every widget builds again (state is kept), so colours read from AppColors update.
  static void apply(String? id) {
    final t = byId(id);
    if (t == current.value) return;
    current.value = t;
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return;
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }
    root.visitChildren(mark);
  }
}
