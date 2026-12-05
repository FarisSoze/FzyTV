import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'platform.dart';
import 'theme.dart';
import 'tv_keys.dart';

/// Colors used across the app (same as the Apple TV version). Accent, second colour and background follow
/// the theme chosen in Settings (lib/core/theme.dart).
class AppColors {
  static Color get accent => AppTheme.current.value.accent;
  static Color get purple => AppTheme.current.value.second;
  static Color get bg => AppTheme.current.value.bg;
  static const text2 = Color(0xB3FFFFFF);
  static const text3 = Color(0x73FFFFFF);
}

/// Android: every text size snaps to one eight-step scale (13, 14, 16, 18, 22, 26, 32, 40), so screens
/// written with twenty-odd hand-picked sizes read as one system. 13 is the floor: the phone canvas is
/// drawn at about 0.8, and anything smaller is unreadable there.
double typeStep(double size) {
  if (size <= 12.5) return 13;
  if (size <= 14.5) return 14;
  if (size <= 16.5) return 16;
  if (size <= 19) return 18;
  if (size <= 22.5) return 22;
  if (size <= 27) return 26;
  if (size <= 36) return 32;
  return 40;
}

/// Spacing steps used by the Android layouts (multiples of 4).
abstract final class Gap {
  static const double xs = 4, s = 8, m = 12, l = 16, xl = 24, xxl = 32, page = 48;
}

/// Motion: one strong ease-out for everything that answers a press or a focus move.
const Curve easeOutStrong = Cubic(0.23, 1, 0.32, 1);

/// Side of a round icon button (back, close, cast). Larger on a touch screen: the phone canvas is
/// drawn smaller than life, so 44 there is about 35 dp under the thumb.
double get iconButtonSize => isAndroidPhone ? 52 : 44;

/// "12,843" on Android; other platforms keep the plain number.
String fmtCount(int n) {
  if (!isAndroid) return '$n';
  final digits = '${n.abs()}';
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Arabic counted noun: 1 "قناة واحدة", 2 "قناتين", 3 to 10 "5 قنوات", then "11 قناة".
/// Other platforms keep the old "N noun" form with [many].
String arCount(int n, {required String one, required String two, required String few, required String many}) {
  if (!isAndroid) return '$n $many';
  if (n == 1) return one;
  if (n == 2) return two;
  final m = n % 100;
  return m >= 3 && m <= 10 ? '${fmtCount(n)} $few' : '${fmtCount(n)} $many';
}

String countChannels(int n) => arCount(n, one: 'قناة واحدة', two: 'قناتين', few: 'قنوات', many: 'قناة');
String countMovies(int n) => arCount(n, one: 'فيلم واحد', two: 'فيلمين', few: 'أفلام', many: 'فيلم');
String countSeries(int n) => arCount(n, one: 'مسلسل واحد', two: 'مسلسلين', few: 'مسلسلات', many: 'مسلسل');
String countDays(int n) => arCount(n, one: 'يوم واحد', two: 'يومين', few: 'أيام', many: 'يوم');

/// Thmanyah Sans text style. `w`: 300 light, 400 regular, 500 medium.
TextStyle th(double size, {int w = 400, Color? color, double? height}) => TextStyle(
      fontFamily: 'Thmanyah',
      fontSize: isAndroid ? typeStep(size) : size,
      fontWeight: w >= 500 ? FontWeight.w500 : (w <= 300 ? FontWeight.w300 : FontWeight.w400),
      color: color,
      height: height,
    );

// MARK: Tatweel (elongation) for Arabic headings: "مباشر" -> "مبـاشر"

const _nonJoiningLeft = {'ا', 'أ', 'إ', 'آ', 'د', 'ذ', 'ر', 'ز', 'و', 'ؤ', 'ة', 'ى', 'ء', 'ـ'};

bool _isArabicLetter(String c) {
  final u = c.codeUnitAt(0);
  return u >= 0x0621 && u <= 0x064A && u != 0x0640;
}

String _elongate(String word) {
  final chars = word.split('');
  if (chars.length < 3 || !chars.every(_isArabicLetter) || chars.contains('ـ')) return word;
  final mid = chars.length ~/ 2;
  final order = <int>[];
  for (var d = 0; d < chars.length; d++) {
    if (mid - d >= 0) order.add(mid - d);
    if (d > 0 && mid + d < chars.length) order.add(mid + d);
  }
  for (final i in order) {
    if (i >= chars.length - 1) continue;
    // keep the stroke out of the "ال" prefix
    if (i <= 1 && chars.length > 4 && chars[0] == 'ا' && chars[1] == 'ل') continue;
    if (!_nonJoiningLeft.contains(chars[i]) && _isArabicLetter(chars[i + 1])) {
      final out = List<String>.from(chars)..insert(i + 1, 'ـ');
      return out.join();
    }
  }
  return word;
}

extension Tatweel on String {
  /// One elegant tatweel in each Arabic word of 3+ letters.
  String get tw => split(' ').map(_elongate).join(' ');

  /// Longer stroke: n tatweels where `tw` puts one.
  String stretched(int n) {
    final one = tw;
    if (one == this || n <= 1) return one;
    return one.replaceAll('ـ', 'ـ' * n);
  }
}

// MARK: Glass

/// Frosted glass panel.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = 22, this.tint, this.padding, this.blur = 24, this.opacity = 0.07});
  final Widget child;
  final double radius;
  final Color? tint;
  final EdgeInsetsGeometry? padding;
  final double blur;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    // List rows inside the panel draw their focus highlight (TV) and their touch ripple (Android) here,
    // not hidden behind the panel.
    final child = isTv || isAndroid ? Material(type: MaterialType.transparency, child: this.child) : this.child;
    if (blur <= 0) {
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: r,
          color: tint != null ? tint!.withValues(alpha: 0.45) : Colors.black.withValues(alpha: 0.55 + opacity),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: child,
      );
    }
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: r,
            color: (tint ?? Colors.white).withValues(alpha: tint != null ? 0.28 : opacity),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Clickable / keyboard-focusable surface. Grows a little and gets a white ring on hover or focus.
class Tap extends StatefulWidget {
  const Tap({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondary,
    this.radius = 18,
    this.glass = false,
    this.tint,
    this.autofocus = false,
    this.focusNode,
    this.scale = 1.04,
    this.padding,
    this.onFocus,
    this.blur = 24,
    this.ringColor,
  });
  final double blur;

  /// Colour of the focus ring; white unless the surface itself is white (a selected row).
  final Color? ringColor;
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onSecondary;
  final double radius;
  final bool glass;
  final Color? tint;
  final bool autofocus;
  final FocusNode? focusNode;
  final double scale;
  final EdgeInsetsGeometry? padding;
  final ValueChanged<bool>? onFocus;

  @override
  State<Tap> createState() => _TapState();
}

class _TapState extends State<Tap> {
  bool _hover = false;
  bool _focus = false;
  bool _pressed = false;

  void _press(bool v) {
    if (_pressed != v && mounted) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final on = _hover || _focus;
    // Android touch: nothing hovers and nothing is focused, so a press has to answer by itself.
    final touch = isAndroid && !isTv && widget.onTap != null;
    final still = isAndroid && MediaQuery.maybeDisableAnimationsOf(context) == true;
    final time = Duration(milliseconds: still ? 0 : 160);
    final curve = isAndroid ? easeOutStrong : Curves.easeOut;
    final ring = widget.ringColor ?? Colors.white;
    Widget body = Padding(padding: widget.padding ?? EdgeInsets.zero, child: widget.child);
    if (widget.glass) {
      body = Glass(radius: widget.radius, tint: widget.tint, blur: widget.blur, opacity: on ? 0.14 : 0.07, child: body);
    }
    // On a TV, a surface with a second action reads OK itself: short press = tap, held = second action.
    final tvHold = isTv && widget.onSecondary != null;
    final detector = FocusableActionDetector(
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      enabled: widget.onTap != null,
      mouseCursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onShowFocusHighlight: (v) {
        setState(() => _focus = v);
        widget.onFocus?.call(v);
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap?.call();
          return null;
        }),
      },
      shortcuts: tvHold
          ? const {}
          : const {
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.select): ActivateIntent(), // TV remote OK on some models
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
            },
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTap: widget.onSecondary,
        onLongPress: widget.onSecondary,
        child: AnimatedScale(
          scale: still ? 1 : (_pressed ? 0.97 : (on ? widget.scale : 1)),
          duration: _pressed ? const Duration(milliseconds: 90) : time,
          curve: curve,
          child: AnimatedContainer(
            duration: time,
            curve: curve,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: Border.all(color: ring.withValues(alpha: _focus ? (widget.ringColor == null ? 0.85 : 1) : 0), width: 2.5),
              boxShadow: on ? [BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 24, offset: const Offset(0, 10))] : null,
            ),
            child: body,
          ),
        ),
      ),
    );
    final Widget surface = touch
        ? Listener(onPointerDown: (_) => _press(true), onPointerUp: (_) => _press(false), onPointerCancel: (_) => _press(false), child: detector)
        : detector;
    return tvHold ? TvHoldKeys(onHold: widget.onSecondary!, onTap: widget.onTap, child: surface) : surface;
  }
}

/// Small glass button with an icon and text.
class GlassButton extends StatelessWidget {
  const GlassButton({super.key, this.icon, required this.label, required this.onTap, this.tint, this.size = 17, this.autofocus = false, this.blur = 24, this.focusNode});
  final double blur;
  final FocusNode? focusNode;
  final IconData? icon;
  final String label;
  final VoidCallback? onTap;
  final Color? tint;
  final double size;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final row = Row(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) ...[Icon(icon, size: size + 3, color: Colors.white), SizedBox(width: size * 0.5)],
      // Android: a long label (a category, a translated action) shortens instead of pushing the row wider than its place.
      isAndroid
          ? Flexible(child: Text(label, style: th(size, w: 500, color: Colors.white), maxLines: 1, overflow: TextOverflow.ellipsis))
          : Text(label, style: th(size, w: 500, color: Colors.white)),
    ]);
    if (!isAndroid) {
      return Tap(
        onTap: onTap,
        glass: true,
        tint: tint,
        blur: blur,
        radius: 40,
        autofocus: autofocus,
        focusNode: focusNode,
        padding: EdgeInsets.symmetric(horizontal: size * 1.1, vertical: size * 0.55),
        child: row,
      );
    }
    // Android: a touch target of at least 48 on phones and tablets, and a button that cannot be
    // pressed looks like it (it used to look exactly like a live one).
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Tap(
        onTap: onTap,
        glass: true,
        tint: tint,
        blur: blur,
        radius: 40,
        autofocus: autofocus,
        focusNode: focusNode,
        padding: EdgeInsets.symmetric(horizontal: size * 1.1),
        child: ConstrainedBox(constraints: BoxConstraints(minHeight: isTv ? size * 2.5 : 48), child: row),
      ),
    );
  }
}

/// Empty / info state in the middle of a page.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text, this.title, this.actionLabel, this.actionIcon, this.onAction});
  final IconData icon;
  final String text;

  /// Android only: a short headline above [text], and one button that gets the viewer out of the state.
  final String? title;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    if (!isAndroid) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 56, color: AppColors.text3),
          const SizedBox(height: 16),
          Text(text, textAlign: TextAlign.center, style: th(19, color: AppColors.text2, height: 1.6)),
        ]),
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 44, color: AppColors.text3),
            const SizedBox(height: Gap.l),
            if (title != null) ...[
              Text(title!, textAlign: TextAlign.center, style: th(22, w: 500, color: Colors.white)),
              const SizedBox(height: Gap.s),
            ],
            Text(text, textAlign: TextAlign.center, style: th(title == null ? 18 : 16, color: AppColors.text2, height: 1.6)),
            if (onAction != null && actionLabel != null) ...[
              const SizedBox(height: Gap.xl),
              GlassButton(icon: actionIcon, label: actionLabel!, size: 16, onTap: onAction, autofocus: isTv),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Android: grey placeholder shapes while a list loads, breathing slowly. One ticker for the whole group.
/// Stands still when the system asks for no animations.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, required this.child});

  /// Rows of 70-high bars, like the channel list.
  factory Skeleton.rows({Key? key, int count = 7, double height = 70, EdgeInsetsGeometry padding = EdgeInsets.zero}) => Skeleton(
        key: key,
        child: ListView.builder(
          physics: const NeverScrollableScrollPhysics(),
          padding: padding,
          itemCount: count,
          itemBuilder: (_, i) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: SkeletonBox(height: height, radius: 16)),
        ),
      );

  /// A poster grid, like Movies and Series.
  factory Skeleton.posters({Key? key, EdgeInsetsGeometry padding = EdgeInsets.zero}) => Skeleton(
        key: key,
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          padding: padding,
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 196, mainAxisExtent: 300, crossAxisSpacing: 22, mainAxisSpacing: 22),
          itemCount: 18,
          itemBuilder: (_, i) => const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: SkeletonBox(radius: 14)),
            SizedBox(height: Gap.s),
            SkeletonBox(height: 14, width: 110, radius: 7),
            SizedBox(height: Gap.s),
          ]),
        ),
      );

  final Widget child;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (still) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: IgnorePointer(
          child: FadeTransition(opacity: Tween<double>(begin: 0.55, end: 1).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)), child: widget.child),
        ),
      );
}

class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.width, this.height, this.radius = 12});
  final double? width, height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(radius)),
      );
}

/// Image from the internet with a soft fallback.
class NetImage extends StatelessWidget {
  const NetImage(this.url, {super.key, this.fit = BoxFit.cover, this.cacheWidth, this.fallback});
  final String? url;
  final BoxFit fit;
  final int? cacheWidth;
  final Widget? fallback;

  @override
  Widget build(BuildContext context) {
    final fb = fallback ?? const SizedBox.shrink();
    final u = url;
    if (u == null || u.isEmpty || !u.startsWith('http')) return fb;
    return Image.network(
      u,
      fit: fit,
      cacheWidth: cacheWidth,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, __, ___) => fb,
      frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : fb,
    );
  }
}

/// "9:15 م"
String fmtTime(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '$h:$m ${d.hour < 12 ? 'ص' : 'م'}';
}

/// "1:02:03" / "4:05"
String fmtClock(double seconds) {
  if (!seconds.isFinite || seconds <= 0) return '0:00';
  final s = seconds.floor();
  final h = s ~/ 3600, m = s % 3600 ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}
