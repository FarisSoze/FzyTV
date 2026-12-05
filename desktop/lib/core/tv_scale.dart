import 'package:flutter/widgets.dart';

import 'platform.dart';

/// Android TVs and phones: Android TVs report a small logical screen (960×540 on a 1080p TV), half the size the app is laid out
/// for. Lay the app out on a 1440-wide canvas and scale it down to fit, like the Windows window.
class TvScale extends StatelessWidget {
  const TvScale({super.key, required this.child});
  final Widget child;
  static const _width = 1440.0;

  // Phones in landscape (about 850×390 on a 6 inch screen) get a smaller canvas than the TV,
  // so text stays readable; the app's pages fit from about 1060×520 up.
  static const _phoneWidth = 1060.0, _phoneHeight = 520.0;

  @override
  Widget build(BuildContext context) {
    var mq = MediaQuery.of(context);
    if (mq.size.width <= 0 || mq.size.height <= 0) return this.child;
    // The pages are fixed-height rows on a fixed canvas: a very large system font would push text out of
    // its row. Follow the system setting up to 1.15, no further.
    Widget child = this.child;
    if (isAndroid) {
      mq = mq.copyWith(textScaler: mq.textScaler.clamp(maxScaleFactor: 1.15));
      child = MediaQuery(data: mq, child: child);
    }
    final double s;
    if (isAndroidTv) {
      if (mq.size.width >= _width) return child;
      s = mq.size.width / _width;
    } else if (isAndroidPhone) {
      final fit = mq.size.width / _phoneWidth < mq.size.height / _phoneHeight
          ? mq.size.width / _phoneWidth
          : mq.size.height / _phoneHeight;
      if (fit >= 1) return child;
      s = fit;
    } else {
      return child;
    }
    final size = mq.size / s;
    return FittedBox(
      fit: BoxFit.fill,
      alignment: Alignment.topLeft,
      child: SizedBox.fromSize(
        size: size,
        child: MediaQuery(
          data: mq.copyWith(
            size: size,
            devicePixelRatio: mq.devicePixelRatio * s,
            padding: mq.padding / s,
            viewPadding: mq.viewPadding / s,
            viewInsets: mq.viewInsets / s,
          ),
          child: child,
        ),
      ),
    );
  }
}
