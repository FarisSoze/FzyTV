import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/app_exit.dart';

void main() {
  test('close runs cleanup, destroys the window and exits once', () async {
    final steps = <String>[];
    final app = AppExit(
      cleanup: () async => steps.add('cleanup'),
      hideWindow: () async => steps.add('hide'),
      destroyWindow: () async => steps.add('destroy'),
      exitProcess: (code) => steps.add('exit $code'),
    );
    app.onWindowClose();
    await app.quit();
    await Future<void>.delayed(Duration.zero);
    expect(steps, ['hide', 'cleanup', 'destroy', 'exit 0']);
  });

  test('a hanging cleanup or window still exits within the timeout', () async {
    var exited = false;
    final app = AppExit(
      timeout: const Duration(milliseconds: 300),
      cleanup: () => Completer<void>().future,
      hideWindow: () => Completer<void>().future,
      destroyWindow: () => Completer<void>().future,
      exitProcess: (_) => exited = true,
    );
    final watch = Stopwatch()..start();
    await app.quit();
    expect(exited, isTrue);
    expect(watch.elapsedMilliseconds, lessThan(1200));
  });
}
