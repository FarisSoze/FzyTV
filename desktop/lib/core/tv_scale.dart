import 'package:flutter/widgets.dart';

import 'platform.dart';

/// Android TVs report a small logical screen (960×540 on a 1080p TV), half the size the app is laid out
/// for. Lay the app out on a 1440-wide canvas and scale it down to fit, like the Windows window.
class TvScale extends StatelessWidget {
  const TvScale({super.key, required this.child});
  final Widget child;
  static const _width = 1440.0;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (!isAndroidTv || mq.size.width <= 0 || mq.size.width >= _width) return child;
    final s = mq.size.width / _width;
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
