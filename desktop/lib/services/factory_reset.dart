import 'dart:io';

import '../core/net.dart';
import '../player/controller.dart';
import 'clubs.dart';
import 'epg.dart';
import 'library.dart';
import 'match_channels.dart';
import 'matches.dart';
import 'quality.dart';
import 'store.dart';
import 'watch_progress.dart';

/// Stop work that could repopulate the support directory, then erase it.
class FactoryReset {
  static Future<void> run() async {
    await PlayerController.stopAll();
    final marker = File('${AppStore.shared.dataDir.path}${Platform.pathSeparator}.resetting');
    await marker.writeAsString('reset');
    try {
      MatchChannelFinder.shared.clear();
      MatchesService.shared.clear();
      QualityStore.shared.clear();
      WatchProgress.shared.clear();
      Net.cancelAll();
      await Future.wait([
        Library.shared.stopAndClear(),
        EpgService.shared.stopAndClear(),
        ClubCatalog.shared.stopAndClear(),
      ]);
      await AppStore.shared.eraseAllData();
    } catch (_) {
      if (await marker.exists()) await marker.delete();
      rethrow;
    }
  }
}

