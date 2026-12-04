import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/models.dart';
import '../core/theme.dart';
import 'intro_marks.dart';
import 'watch_progress.dart';

class Settings {
  bool showStats = false; // stream info panel always on
  String liveFormat = 'ts'; // "ts" (fastest) or "m3u8"
  int bufferMs = 1000; // network caching
  bool autoplayNext = true;
  bool probeQuality =
      true; // read a second of a focused channel to show "4K · 50"
  String userName = '';
  bool askedName = false;
  bool askedFollows = false;

  /// ESPN league slug -> 'all' or 'clubs'. A missing slug is not followed.
  Map<String, String> competitionModes = {};
  Set<String> followedClubs = {};
  int volume = 100;

  /// Seconds for one arrow press or phone double-tap: 5, 10, 15 or 30.
  int seekStep = 10;

  /// Player picture shape: Fit, Fill, Stretch, 16:9, 4:3 or 21:9 (see AspectMode).
  String aspectMode = 'Fit';

  /// The channel the viewer chose for a competition (league slug -> channel id), shown first next time.
  Map<String, String> matchPicks = {};

  /// Colour theme id: orange, navy, emerald, purple (same ids as the Apple TV).
  String theme = 'orange';

  /// Series id -> where its intro is (chapters or learned from the viewer's skip), see IntroMark.
  Map<String, IntroMark> introMarks = {};

  /// Android receiver mode ("استقبال من الجوال"); null = the device default (on for tablets and TV boxes).
  bool? receiveFromPhone;

  Map<String, dynamic> toJson() => {
        'showStats': showStats,
        'liveFormat': liveFormat,
        'bufferMs': bufferMs,
        'autoplayNext': autoplayNext,
        'probeQuality': probeQuality,
        'userName': userName,
        'askedName': askedName,
        'volume': volume,
        'seekStep': seekStep,
        'aspectMode': aspectMode,
        'matchPicks': matchPicks,
        'askedFollows': askedFollows,
        'competitionModes': competitionModes,
        'followedClubs': followedClubs.toList(),
        'theme': theme,
        'introMarks': IntroMark.mapToJson(introMarks),
        if (receiveFromPhone != null) 'receiveFromPhone': receiveFromPhone,
      };

  // Missing keys (older backups, Apple TV backups) fall back to defaults.
  static Settings fromJson(Map<String, dynamic>? j) {
    final s = Settings();
    if (j == null) return s;
    s.showStats = j['showStats'] is bool ? j['showStats'] as bool : false;
    s.liveFormat = j['liveFormat'] is String ? j['liveFormat'] as String : 'ts';
    s.bufferMs = j['bufferMs'] is int ? j['bufferMs'] as int : 1000;
    s.autoplayNext =
        j['autoplayNext'] is bool ? j['autoplayNext'] as bool : true;
    s.probeQuality =
        j['probeQuality'] is bool ? j['probeQuality'] as bool : true;
    s.userName = j['userName'] is String ? j['userName'] as String : '';
    s.askedName = j['askedName'] is bool ? j['askedName'] as bool : false;
    s.askedFollows =
        j['askedFollows'] is bool ? j['askedFollows'] as bool : false;
    final modes = j['competitionModes'];
    if (modes is Map) {
      s.competitionModes = {
        for (final e in modes.entries)
          if (e.key is String && (e.value == 'all' || e.value == 'clubs'))
            e.key as String: e.value as String
      };
    } else if (j['followedLeagues'] is List) {
      // An earlier Windows build used one mode for every selected competition.
      final mode = j['onlyMyClubs'] == true ? 'clubs' : 'all';
      s.competitionModes = {
        for (final slug in (j['followedLeagues'] as List).whereType<String>())
          slug: mode
      };
    }
    s.followedClubs =
        (j['followedClubs'] is List ? j['followedClubs'] as List : [])
            .whereType<String>()
            .toSet();
    s.volume = j['volume'] is int ? j['volume'] as int : 100;
    s.seekStep = const [5, 10, 15, 30].contains(j['seekStep']) ? j['seekStep'] as int : 10;
    s.aspectMode = j['aspectMode'] is String ? j['aspectMode'] as String : 'Fit';
    s.theme = AppTheme.byId(j['theme'] is String ? j['theme'] as String : null).id;
    s.introMarks = IntroMark.mapFromJson(j['introMarks']);
    s.receiveFromPhone = j['receiveFromPhone'] is bool ? j['receiveFromPhone'] as bool : null;
    final picks = j['matchPicks'];
    if (picks is Map)
      s.matchPicks = {
        for (final e in picks.entries)
          if (e.value is String) '${e.key}': e.value as String
      };
    return s;
  }
}

/// Accounts, favorites, resume points and settings. Saved as JSON in the app's data folder.
/// The file format is the same as the Apple TV backup, so a backup works on both.
class AppStore extends ChangeNotifier {
  AppStore._();
  static final AppStore shared = AppStore._();

  List<Account> accounts = [];
  String? activeId;
  List<String> favorites = []; // "<account>|<kind>|<id>"
  Set<String> _favSet = {};
  Map<String, double> resume = {};
  List<String> recents = [];
  Settings settings = Settings();

  late Directory dataDir;
  File get _file => File('${dataDir.path}${Platform.pathSeparator}state.json');

  Future<void> init() async {
    // FZYTV_DATA=<folder> runs the app with separate data (testing without touching the real settings).
    final override = Platform.environment['FZYTV_DATA'];
    dataDir = override != null && override.isNotEmpty
        ? Directory(override)
        : await getApplicationSupportDirectory();
    if (!dataDir.existsSync()) dataDir.createSync(recursive: true);
    try {
      if (_file.existsSync())
        _apply(jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {}
  }

  Account? get active {
    for (final a in accounts) {
      if (a.id == activeId) return a;
    }
    return accounts.isEmpty ? null : accounts.first;
  }

  void setActive(String id) {
    activeId = id;
    changed();
  }

  // Favorites / resume
  String favKey(String kind, String id) => '${active?.id ?? ''}|$kind|$id';
  bool isFav(String kind, String id) => _favSet.contains(favKey(kind, id));
  void toggleFav(String kind, String id) {
    final k = favKey(kind, id);
    if (!favorites.remove(k)) favorites.insert(0, k);
    _favSet = favorites.toSet();
    changed();
  }

  List<String> favIds(String kind) {
    final p = '${active?.id ?? ''}|$kind|';
    return favorites
        .where((f) => f.startsWith(p))
        .map((f) => f.substring(p.length))
        .toList();
  }

  String _resumeKey(String id) => '${active?.id ?? ''}|$id';
  double resumeTime(String id) => resume[_resumeKey(id)] ?? 0;
  void setResume(String id, double t) {
    final k = _resumeKey(id);
    if (t <= 0) {
      resume.remove(k);
    } else {
      resume[k] = t;
    }
    if (resume.length > 400) {
      final keep = resume.entries.toList().sublist(resume.length - 300);
      resume = {for (final e in keep) e.key: e.value};
    }
    _saveSoon();
  }

  void addRecent(String channelId) {
    recents.remove(channelId);
    recents.insert(0, channelId);
    if (recents.length > 30) recents = recents.sublist(0, 30);
    _saveSoon();
  }

  // Accounts
  void add(Account a) {
    final i = accounts
        .indexWhere((x) => x.server == a.server && x.username == a.username);
    if (i >= 0) {
      accounts[i] = Account(
          id: accounts[i].id,
          name: a.name,
          kind: a.kind,
          server: a.server,
          username: a.username,
          password: a.password,
          epgUrl: a.epgUrl);
      activeId = accounts[i].id;
    } else {
      accounts.add(a);
      activeId = a.id;
    }
    changed();
  }

  void remove(String id) {
    accounts.removeWhere((a) => a.id == id);
    favorites.removeWhere((f) => f.startsWith('$id|'));
    _favSet = favorites.toSet();
    if (activeId == id) activeId = accounts.isEmpty ? null : accounts.first.id;
    changed();
  }

  // Backup
  Map<String, dynamic> _snapshot() => {
        'backupVersion': 2,
        'accounts': accounts.map((a) => a.toJson()).toList(),
        'activeId': activeId,
        'favorites': favorites,
        'resume': resume,
        'recents': recents,
        'settings': settings.toJson(),
        'theme': settings.theme, // top level too, like the Apple TV backup
        'watchProgress': WatchProgress.shared.toJson(),
      };

  String exportJson() =>
      const JsonEncoder.withIndent('  ').convert(_snapshot());

  bool importJson(String text) {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['accounts'] is! List) return false;
      final version = j['backupVersion'] ?? 1;
      if (version is! int || version < 1) return false;
      if (j['watchProgress'] != null && j['watchProgress'] is! Map)
        return false;
      // Validate both sections before changing either one.
      if (j['watchProgress'] is Map)
        WatchProgress().applyJson(j['watchProgress'] as Map);
      _apply(j, preserveMissingSettings: true);
      if (j['watchProgress'] is Map)
        WatchProgress.shared.replaceJson(j['watchProgress'] as Map);
      changed();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _apply(Map<String, dynamic> j, {bool preserveMissingSettings = false}) {
    final nextAccounts = ((j['accounts'] as List?) ?? [])
        .map((e) => Account.fromJson(e as Map<String, dynamic>))
        .toList();
    final nextActiveId = j['activeId'] as String?;
    final nextFavorites =
        ((j['favorites'] as List?) ?? []).cast<String>().toList();
    final nextResume = ((j['resume'] as Map?) ?? {})
        .map((k, v) => MapEntry(k as String, (v as num).toDouble()));
    final nextRecents = ((j['recents'] as List?) ?? []).cast<String>().toList();
    final rawSettings = j['settings'] as Map<String, dynamic>?;
    final mergedSettings = preserveMissingSettings
        ? <String, dynamic>{...settings.toJson(), ...?rawSettings}
        : rawSettings;
    if (preserveMissingSettings &&
        rawSettings != null &&
        !rawSettings.containsKey('competitionModes') &&
        rawSettings.containsKey('followedLeagues')) {
      mergedSettings!.remove('competitionModes');
    }
    final nextSettings = Settings.fromJson(mergedSettings);
    // Theme: top-level "theme" first (Apple TV), then settings.theme; missing means orange.
    final theme = j['theme'] ?? rawSettings?['theme'];
    nextSettings.theme = AppTheme.byId(theme is String ? theme : null).id;
    accounts = nextAccounts;
    activeId = nextActiveId;
    favorites = nextFavorites;
    _favSet = nextFavorites.toSet();
    resume = nextResume;
    recents = nextRecents;
    settings = nextSettings;
    AppTheme.apply(settings.theme);
  }

  /// Something visible changed: redraw and save.
  void changed() {
    notifyListeners();
    _saveSoon();
  }

  bool _pending = false;
  int _saveGeneration = 0;
  void _saveSoon() {
    if (_pending) return;
    _pending = true;
    final generation = _saveGeneration;
    Future.delayed(const Duration(milliseconds: 400), () {
      if (generation != _saveGeneration) return;
      _pending = false;
      try {
        final tmp = File('${_file.path}.tmp');
        tmp.writeAsStringSync(jsonEncode(_snapshot()));
        tmp.renameSync(_file.path);
      } catch (_) {}
    });
  }

  /// Writes a save that is still waiting, so quitting the app keeps it.
  void flushPending() {
    if (!_pending) return;
    _pending = false;
    try {
      final tmp = File('${_file.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(_snapshot()));
      tmp.renameSync(_file.path);
    } catch (_) {}
  }

  /// Erase only the application's own support directory and return to first run.
  Future<void> eraseAllData() async {
    _saveGeneration++;
    _pending = false;
    if (await dataDir.exists()) await dataDir.delete(recursive: true);
    await dataDir.create(recursive: true);
    accounts = [];
    activeId = null;
    favorites = [];
    _favSet = {};
    resume = {};
    recents = [];
    settings = Settings();
    AppTheme.apply(settings.theme);
    notifyListeners();
  }
}
