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

/// Thmanyah Sans text style. `w`: 300 light, 400 regular, 500 medium.
TextStyle th(double size, {int w = 400, Color? color, double? height}) => TextStyle(
      fontFamily: 'Thmanyah',
      fontSize: size,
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
    // Android TV: list rows inside the panel draw their focus highlight here, not hidden behind the blur.
    final child = isAndroidTv ? Material(type: MaterialType.transparency, child: this.child) : this.child;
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
  });
  final double blur;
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

  @override
  Widget build(BuildContext context) {
    final on = _hover || _focus;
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
          scale: on ? widget.scale : 1,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: Border.all(color: Colors.white.withValues(alpha: _focus ? 0.85 : 0), width: 2.5),
              boxShadow: on ? [BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 24, offset: const Offset(0, 10))] : null,
            ),
            child: body,
          ),
        ),
      ),
    );
    return tvHold ? TvHoldKeys(onHold: widget.onSecondary!, onTap: widget.onTap, child: detector) : detector;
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
    return Tap(
      onTap: onTap,
      glass: true,
      tint: tint,
      blur: blur,
      radius: 40,
      autofocus: autofocus,
      focusNode: focusNode,
      padding: EdgeInsets.symmetric(horizontal: size * 1.1, vertical: size * 0.55),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: size + 3, color: Colors.white), SizedBox(width: size * 0.5)],
        Text(label, style: th(size, w: 500, color: Colors.white)),
      ]),
    );
  }
}

/// Empty / info state in the middle of a page.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 56, color: AppColors.text3),
          const SizedBox(height: 16),
          Text(text, textAlign: TextAlign.center, style: th(19, color: AppColors.text2, height: 1.6)),
        ]),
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
