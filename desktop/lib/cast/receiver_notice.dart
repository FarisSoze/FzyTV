import 'package:flutter/material.dart';

import '../core/ui.dart';
import 'receiver_service.dart';

/// Android receiver mode: a small banner at the top of every screen when a phone takes control.
class ReceiverNotice extends StatelessWidget {
  const ReceiverNotice({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!ReceiverService.supported) return child;
    return Stack(children: [
      child,
      Positioned(
        top: 18,
        left: 0,
        right: 0,
        child: IgnorePointer(
          child: ValueListenableBuilder<String?>(
            valueListenable: ReceiverService.shared.notice,
            builder: (_, text, __) => AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: text == null
                  ? const SizedBox.shrink()
                  : Center(
                      key: ValueKey(text),
                      child: Material(
                        color: Colors.transparent,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 560),
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                          decoration: BoxDecoration(color: const Color(0xE6161618), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white24)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.phone_android_rounded, color: Colors.white, size: 20),
                            const SizedBox(width: 10),
                            Flexible(child: Text(text, style: th(14, w: 500), maxLines: 2, overflow: TextOverflow.ellipsis)),
                          ]),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    ]);
  }
}
