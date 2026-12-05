import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../cast/receiver_service.dart';
import '../core/platform.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../main.dart';
import '../player/player_screen.dart';
import '../services/epg.dart';
import '../services/factory_reset.dart';
import '../services/library.dart';
import '../services/store.dart';
import 'follow_setup.dart';
import 'egg.dart';
import 'home.dart';
import 'phone_link.dart';
import 'root.dart';
import 'vod.dart';

/// A titled horizontal row (favorites / search results).
class _Shelf extends StatelessWidget {
  const _Shelf({required this.title, required this.children, this.height = 300});
  final String title;
  final List<Widget> children;
  final double height;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title.tw, style: th(24, w: 500)),
        SizedBox(
          height: height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 4),
            itemCount: children.length,
            separatorBuilder: (_, __) => const SizedBox(width: 20),
            itemBuilder: (_, i) => children[i],
          ),
        ),
        const SizedBox(height: 10),
      ]);
}

class _ChannelTile extends StatelessWidget {
  const _ChannelTile({required this.ch, required this.list});
  final Channel ch;
  final List<Channel> list;

  @override
  Widget build(BuildContext context) {
    EpgService.shared.request(ch);
    return Tap(
      onTap: () => openPlayer(context, PlayLive(ch, list)),
      onSecondary: () => AppStore.shared.toggleFav('live', ch.id),
      glass: true,
      radius: 18,
      child: SizedBox(
        width: 200,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(height: 70, child: NetImage(ch.logo, fit: BoxFit.contain, cacheWidth: 240, fallback: const Icon(Icons.tv_rounded, size: 40, color: AppColors.text3))),
            const SizedBox(height: 8),
            Text(ch.name, style: th(15, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis),
            ListenableBuilder(
              listenable: EpgService.shared,
              builder: (_, __) => Text(EpgService.shared.now(ch)?.title ?? ' ', style: th(13, color: AppColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      ),
    );
  }
}

Widget _movieTile(BuildContext context, Movie m) => Tap(
      onTap: () => Navigator.of(context).push(fadeRoute(MovieDetailView(movie: m))),
      radius: 14,
      child: PosterCard(title: m.name, poster: m.poster, width: 160),
    );

Widget _seriesTile(BuildContext context, Series s) => Tap(
      onTap: () => Navigator.of(context).push(fadeRoute(SeriesDetailView(series: s))),
      radius: 14,
      child: PosterCard(title: s.name, poster: s.poster, width: 160),
    );

// MARK: Favorites

class FavoritesView extends StatelessWidget {
  const FavoritesView({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([Library.shared, AppStore.shared]),
        builder: (context, _) {
          final lib = Library.shared, store = AppStore.shared;
          final channels = store.favIds('live').map((id) => lib.channelById[id]).whereType<Channel>().toList();
          final movies = store.favIds('movie').map((id) => lib.movieById[id]).whereType<Movie>().toList();
          final series = store.favIds('series').map((id) => lib.seriesById[id]).whereType<Series>().toList();
          if (!isAndroid && channels.isEmpty && movies.isEmpty && series.isEmpty) {
            return const EmptyState(
                icon: Icons.star_border_rounded, text: 'ما أضفت شي للمفضلة للحين.\nاضغط بالزر اليمين على أي قناة أو فيلم، أو استخدم زر النجمة.');
          }
          if (isAndroid && channels.isEmpty && movies.isEmpty && series.isEmpty) {
            // The same state in the words of this device: there is no right mouse button here.
            return EmptyState(
              icon: Icons.star_border_rounded,
              title: 'مفضلتك فاضية',
              text: isTv
                  ? 'اضغط مطوّلاً على زر OK فوق أي قناة أو فيلم أو مسلسل.'
                  : 'اضغط مطوّلاً على أي قناة أو فيلم أو مسلسل، أو اضغط النجمة بجانب القناة.',
              actionIcon: Icons.live_tv_rounded,
              actionLabel: 'تصفّح القنوات',
              onAction: () => Shell.tab.value = 1,
            );
          }
          return ListView(padding: const EdgeInsets.fromLTRB(48, 24, 48, 30), children: [
            if (channels.isNotEmpty) _Shelf(title: 'القنوات', height: 190, children: [for (final c in channels) _ChannelTile(ch: c, list: channels)]),
            if (movies.isNotEmpty) _Shelf(title: 'الأفلام', children: [for (final m in movies) _movieTile(context, m)]),
            if (series.isNotEmpty) _Shelf(title: 'المسلسلات', children: [for (final s in series) _seriesTile(context, s)]),
          ]);
        },
      );
}

// MARK: Search

class SearchView extends StatefulWidget {
  const SearchView({super.key});
  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final q = TextEditingController();
  Timer? _debounce;
  int _gen = 0;
  ({List<Channel> live, List<Movie> movies, List<Series> series}) results = (live: [], movies: [], series: []);

  void _changed(String text) {
    _debounce?.cancel();
    if (text.trim().length < 2) {
      setState(() => results = (live: [], movies: [], series: []));
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final gen = ++_gen;
      final r = await Library.shared.search(text.trim());
      if (mounted && gen == _gen) setState(() => results = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final empty = results.live.isEmpty && results.movies.isEmpty && results.series.isEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 20, 48, 0),
      child: Column(children: [
        SizedBox(width: 640, child: Field(controller: q, label: 'ابحث في القنوات والأفلام والمسلسلات', onChanged: _changed)),
        const SizedBox(height: 10),
        Expanded(
          child: empty
              ? EmptyState(
                  icon: q.text.trim().length < 2 || !isAndroid ? Icons.search_rounded : Icons.search_off_rounded,
                  text: q.text.trim().length < 2
                      ? 'اكتب اسم قناة أو فيلم أو مسلسل'
                      : (isAndroid ? 'ما لقينا شي باسم «${q.text.trim()}».\nجرّب جزء من الاسم، بالعربي أو الإنجليزي.' : 'ما لقيت نتائج'))
              : ListView(children: [
                  if (results.live.isNotEmpty) _Shelf(title: 'القنوات', height: 190, children: [for (final c in results.live) _ChannelTile(ch: c, list: results.live)]),
                  if (results.movies.isNotEmpty) _Shelf(title: 'الأفلام', children: [for (final m in results.movies) _movieTile(context, m)]),
                  if (results.series.isNotEmpty) _Shelf(title: 'المسلسلات', children: [for (final s in results.series) _seriesTile(context, s)]),
                ]),
        ),
      ]),
    );
  }
}

// MARK: Settings

const _backupChannel = MethodChannel('fzytv/backup');

void _snack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text, style: th(16))));

Future<void> restoreBackup(BuildContext context) async {
  final String? text;
  if (isAndroidPhone) {
    // Android's own file picker (Storage Access Framework): no storage permission needed.
    try {
      text = await _backupChannel.invokeMethod<String>('open');
    } catch (_) {
      if (context.mounted) _snack(context, 'تعذّر فتح الملف');
      return;
    }
  } else {
    final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'FzyTV backup', extensions: ['json'])]);
    text = f == null ? null : await f.readAsString();
  }
  if (text == null) return;
  final ok = AppStore.shared.importJson(text);
  if (ok) Library.shared.load(AppStore.shared.active, force: true);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'رجعت إعداداتك ✓' : 'الملف غير صالح', style: th(16))));
  }
}

Future<void> exportBackup(BuildContext context) async {
  if (isAndroidPhone) {
    try {
      final saved = await _backupChannel.invokeMethod<bool>('save', {'json': AppStore.shared.exportJson()});
      if (saved != true) return;
    } catch (_) {
      if (context.mounted) _snack(context, 'تعذّر حفظ الملف');
      return;
    }
  } else {
    final loc = await getSaveLocation(suggestedName: 'fzytv-backup.json', acceptedTypeGroups: const [XTypeGroup(label: 'JSON', extensions: ['json'])]);
    if (loc == null) return;
    await File(loc.path).writeAsString(AppStore.shared.exportJson());
  }
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('انحفظت النسخة الاحتياطية ✓', style: th(16))));
}

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});
  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late final name = TextEditingController(text: AppStore.shared.settings.userName);
  bool resetting = false;

  Widget _section(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: Glass(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title.tw, style: th(21, w: 500, color: AppColors.accent)),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Widget _choice<T>(String label, T value, List<(T, String)> options, ValueChanged<T> onChanged) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          Expanded(child: Text(label, style: th(16, color: AppColors.text2))),
          SegmentedButton<T>(
            segments: [for (final o in options) ButtonSegment(value: o.$1, label: Text(o.$2, style: th(14)))],
            selected: {value},
            showSelectedIcon: false,
            onSelectionChanged: (s) => onChanged(s.first),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppStore.shared,
      builder: (context, _) {
        final store = AppStore.shared, st = store.settings;
        return Center(
          child: SizedBox(
            width: 820,
            child: ListView(padding: EdgeInsets.fromLTRB(isAndroid ? Gap.l : 0, 24, isAndroid ? Gap.l : 0, 40), children: [
              _section('الحسابات', [
                for (final a in store.accounts)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: () => store.setActive(a.id),
                    leading: Icon(store.active?.id == a.id ? Icons.check_circle_rounded : Icons.circle_outlined,
                        color: store.active?.id == a.id ? AppColors.accent : AppColors.text3),
                    title: Text(a.name, style: th(17, w: 500)),
                    subtitle: Text(a.kind == AccountKind.xtream ? 'Xtream · ${a.username}' : 'M3U', style: th(14, color: AppColors.text2)),
                    trailing: IconButton(
                      tooltip: 'حذف الحساب',
                      icon: const Icon(Icons.delete_outline_rounded, color: AppColors.text3),
                      onPressed: () => _confirmDelete(a),
                    ),
                  ),
                const SizedBox(height: 6),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: GlassButton(icon: Icons.add_rounded, label: 'إضافة حساب', size: 15, onTap: _addAccount),
                ),
              ]),
              _section('الملف الشخصي', [
                Field(controller: name, label: 'اسمك (يطلع في الرئيسية)', onChanged: (v) {
                  st.userName = v;
                  store.changed();
                }),
              ]),
              _section('المظهر', [
                const SizedBox(height: 4),
                Wrap(spacing: 14, runSpacing: 14, children: [
                  for (final t in AppTheme.all) _ThemeSwatch(theme: t, selected: st.theme == t.id, onTap: () {
                    st.theme = t.id;
                    AppTheme.apply(t.id);
                    store.changed();
                  }),
                ]),
                const SizedBox(height: 4),
              ]),
              _section('المباريات', [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('البطولات والأندية المتابعة', style: th(16)),
                  subtitle: Text('غيّر المباريات التي تظهر في الرئيسية', style: th(14, color: AppColors.text2)),
                  trailing: const Icon(Icons.chevron_left_rounded),
                  onTap: () => Navigator.of(context).push(fadeRoute(
                    Scaffold(body: AppBackground(child: FollowSetupView(onDone: () => Navigator.of(context).pop()))))),
                ),
              ]),
              _section('التشغيل', [
                _choice<int>('مدة التقديم والترجيع', st.seekStep, const [(5, '5 ث'), (10, '10 ث'), (15, '15 ث'), (30, '30 ث')], (v) {
                  st.seekStep = v;
                  store.changed();
                }),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('إظهار بيانات البث دائماً', style: th(16)),
                  value: st.showStats,
                  onChanged: (v) {
                    st.showStats = v;
                    store.changed();
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('فحص جودة القناة في القائمة (مثل 4K · 50)', style: th(16)),
                  value: st.probeQuality,
                  onChanged: (v) {
                    st.probeQuality = v;
                    store.changed();
                  },
                ),
                if (ReceiverService.supported)
                  ListenableBuilder(
                    listenable: ReceiverService.shared,
                    builder: (_, __) => SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('استقبال من الجوال', style: th(16)),
                      subtitle: Text('يظهر هذا الجهاز باسم «${ReceiverService.shared.friendlyName}» في «عرض على التلفاز» بجوالك (نفس شبكة Wi-Fi، والتطبيق مفتوح).',
                          style: th(14, color: AppColors.text2)),
                      value: ReceiverService.shared.enabled,
                      onChanged: (v) {
                        st.receiveFromPhone = v;
                        store.changed();
                        ReceiverService.shared.refresh();
                      },
                    ),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('تشغيل الحلقة التالية تلقائياً', style: th(16)),
                  value: st.autoplayNext,
                  onChanged: (v) {
                    st.autoplayNext = v;
                    store.changed();
                  },
                ),
                _choice<String>('صيغة البث المباشر', st.liveFormat, const [('ts', 'TS (أسرع)'), ('m3u8', 'HLS (m3u8)')], (v) {
                  st.liveFormat = v;
                  store.changed();
                  Library.shared.load(store.active, force: true);
                }),
                _choice<int>('التخزين المؤقت', st.bufferMs, const [(500, 'منخفض · تبديل أسرع'), (1000, 'عادي'), (3000, 'عالي · للإنترنت الضعيف')], (v) {
                  st.bufferMs = v;
                  store.changed();
                }),
                // Skip intro: where each series' intro is, learned when the viewer skips it once.
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                        st.introMarks.isEmpty ? 'لا توجد مقدمات محفوظة للمسلسلات' : 'مقدمات محفوظة: ${countSeries(st.introMarks.length)}',
                        style: th(16),
                      ),
                    ),
                    GlassButton(
                      icon: Icons.fast_forward_rounded,
                      label: 'مسح مقدمات المسلسلات',
                      size: 15,
                      onTap: st.introMarks.isEmpty
                          ? null
                          : () {
                              st.introMarks.clear();
                              store.changed();
                            },
                    ),
                  ]),
                ),
              ]),
              _section('القوائم والنسخ الاحتياطي', [
                Wrap(spacing: 12, runSpacing: 12, children: [
                  GlassButton(icon: Icons.refresh_rounded, label: 'تحديث القوائم الحين', size: 15, onTap: () => Library.shared.load(store.active, force: true)),
                  // No file picker on the TV: the phone saves and restores the backup (QR).
                  if (isTv) GlassButton(icon: Icons.qr_code_2_rounded, label: 'نسخة احتياطية عبر الجوال', size: 15, onTap: () => showPhoneBackup(context)),
                  if (!isTv) GlassButton(icon: Icons.download_rounded, label: 'حفظ نسخة احتياطية', size: 15, onTap: () => exportBackup(context)),
                  if (!isTv) GlassButton(icon: Icons.upload_rounded, label: 'استرجاع نسخة احتياطية', size: 15, onTap: () => restoreBackup(context)),
                ]),
                const SizedBox(height: 8),
                Text('النسخة الاحتياطية نفسها تشتغل على Apple TV وعلى ويندوز.', style: th(14, color: AppColors.text3)),
              ]),
              _section(isAndroidPhone ? 'التحكم في المشغّل' : 'اختصارات المشغّل', [
                for (final (k, v) in isAndroidPhone ? const [
                  ('ضغطة', 'تطلع الأزرار أو تخفيها'),
                  ('اسحب لفوق', 'القناة التالية (المباشر)'),
                  ('اسحب لتحت', 'القناة السابقة (المباشر)'),
                  ('شريط الوقت', 'اسحبه للتقديم والترجيع (الأفلام والمسلسلات)'),
                  ('رجوع', 'يقفل المشغّل'),
                ] : const [
                  ('مسافة', 'تشغيل / إيقاف مؤقت'),
                  ('← →', 'تقديم وترجيع 10 ثواني (الأفلام والمسلسلات)'),
                  ('↑ ↓', 'القناة السابقة / التالية (المباشر) · الصوت (الأفلام)'),
                  ('F أو دبل كليك', 'ملء الشاشة'),
                  ('I', 'بيانات البث'),
                  ('A', 'الصوت والترجمة'),
                  ('M', 'كتم الصوت'),
                  ('S', 'تخطي المقدمة (المسلسلات)'),
                  ('Esc', 'رجوع'),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      SizedBox(width: 150, child: Text(k, style: th(15, w: 500))),
                      Text(v, style: th(15, color: AppColors.text2)),
                    ]),
                  ),
              ]),
              _section('حذف البيانات', [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.delete_forever_rounded, color: Colors.redAccent),
                  title: Text('حذف جميع البيانات', style: th(17, w: 500, color: Colors.redAccent)),
                  onTap: resetting ? null : _confirmEraseAll,
                ),
              ]),
              Center(child: EggTrigger(child: Text('FzyTV $appVersion · ${isAndroidTv ? 'Android TV' : isAndroidPhone ? 'Android' : isTv ? 'Samsung TV' : 'Windows'}', style: th(14, color: AppColors.text3)))),
            ]),
          ),
        );
      },
    );
  }

  void _addAccount() {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: isTv
            ? Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                PhoneLinkPanel(onAccount: () => Navigator.of(ctx).maybePop()),
                const SizedBox(width: 24),
                SizedBox(width: 560, child: AddAccountForm(onDone: () => Navigator.of(ctx).pop())),
              ])
            : SizedBox(width: 560, child: AddAccountForm(onDone: () => Navigator.of(ctx).pop())),
      ),
    );
  }

  Future<void> _confirmDelete(Account a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('حذف الحساب؟', style: th(22, w: 500)),
        content: Text(a.name, style: th(17)),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: Text('إلغاء', style: th(16))),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.redAccent), onPressed: () => Navigator.pop(ctx, true), child: Text('حذف', style: th(16))),
        ],
      ),
    );
    if (ok == true) AppStore.shared.remove(a.id);
  }

  Future<void> _confirmEraseAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('حذف جميع البيانات من هذا الجهاز؟', style: th(22, w: 500, color: Colors.redAccent)),
        content: SizedBox(width: 530, child: Text(
          'سيتم حذف جميع الحسابات وبيانات الاشتراكات، المفضلة، الأندية والبطولات المتابعة، القنوات المحفوظة لكل بطولة، سجل المشاهدة والتقدم، اسمك المحفوظ، أدلة البرامج المحمّلة وكل ملفات التخزين المؤقت من هذا الجهاز. سيبدأ التطبيق كأنه ثُبّت للتو.\n\nاشتراك IPTV نفسه لن يتأثر، لكن ستحتاج إلى إضافته مرة أخرى. لا يمكن التراجع عن هذا الإجراء.',
          style: th(16),
        )),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false),
            child: Text('إلغاء', style: th(16))),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true), child: Text('حذف كل شيء', style: th(16))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => resetting = true);
    try {
      await FactoryReset.run();
      Shell.tab.value = 0;
      navKey.currentState?.popUntil((route) => route.isFirst);
    } catch (_) {
      if (mounted) {
        setState(() => resetting = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ما قدرنا نحذف جميع البيانات. حاول مرة ثانية.')));
      }
    }
  }
}

/// One colour in the theme picker: a glowing dot and the Arabic name.
class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.theme, required this.selected, required this.onTap});
  final AppTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        radius: 16,
        glass: true,
        tint: selected ? theme.accent : null,
        padding: EdgeInsets.fromLTRB(16, isAndroidPhone ? 13 : 10, 12, isAndroidPhone ? 13 : 10),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 26,
            height: 26,
            // Android: the colour itself, flat. A gradient with a halo says less about the theme than the plain colour.
            decoration: isAndroid
                ? BoxDecoration(shape: BoxShape.circle, color: theme.accent)
                : BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [theme.accent, theme.glow ?? const Color(0xFFE0641A)]),
              boxShadow: [BoxShadow(color: theme.accent.withValues(alpha: 0.6), blurRadius: 10)],
            ),
            child: selected ? Icon(Icons.check_rounded, size: 18, color: isAndroid ? Colors.black : Colors.white) : null,
          ),
          const SizedBox(width: 10),
          Text(theme.name, style: th(16, w: selected ? 500 : 400)),
        ]),
      );
}
