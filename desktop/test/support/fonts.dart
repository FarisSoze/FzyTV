import 'dart:io';

import 'package:flutter/services.dart';

/// Loads the app font and Material icons so widget tests lay out like the app (not the test box font).
Future<void> loadAppFonts() async {
  final thmanyah = FontLoader('Thmanyah');
  for (final w in ['Light', 'Regular', 'Medium']) {
    thmanyah.addFont(rootBundle.load('assets/fonts/thmanyahsans-$w.otf'));
  }
  await thmanyah.load();
  final root = Platform.environment['FLUTTER_ROOT'];
  final icons = File('$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf');
  if (root != null && icons.existsSync()) {
    final bytes = icons.readAsBytesSync();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}
