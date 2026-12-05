# FzyTV Android polish audit, December 2026 (1.5.0)

Scope: the Flutter app in `desktop/` as it runs on Android phones, tablets and Android TV.
Every change is gated on `isAndroid` (new, in `lib/core/platform.dart`); the Samsung TV (Tizen) and
Windows builds draw what they drew before. `IPTVPlayer/` (Apple) was not touched.

## How it was checked

- Code review of every screen in `lib/screens`, `lib/player`, `lib/cast` against the impeccable
  critique/audit/polish references, the Android (Material) reference, and the break-ui worst-case catalog.
- Rendered pictures: `test/polish_screenshots_test.dart` draws each screen as a 20:9 phone
  (915×412), a 10 inch tablet (1280×800) and a 1080p Android TV (960×540 logical), with worst-case data:
  12,843 channels, long Arabic names, no posters, loading, empty and failed-load states.
  Before pictures come from the untouched app (commit 3e00b067, which only adds the harness).
- Emulator: the 1.5.0 release APK was installed over the app already on the `fzytv_phone` emulator
  (1080×2340, Android, an M3U test account with 3 channels), launched, and Home, Live, Settings and
  Favourites were opened by touch. No crash or Flutter error in the log. Pictures in
  `docs/polish-android-2026-12/emulator`.
- Not checked on a real phone, tablet or Android TV. See "Unverified" at the end.
- The `review-animations` skill is reserved for a person to run; it was not used. Motion was reviewed by
  hand against the emil-design-eng rules.

## Findings, ranked

Severity: P0 blocks a task, P1 clearly wrong, P2 annoying, P3 polish. "Fixed" means in 1.5.0.

| # | Sev | Finding | Where | Status |
|---|-----|---------|-------|--------|
| 1 | P0 | A failed first load looked like an empty subscription: Live said "no channels here" and the only sign of the error was a cut-off amber pill. No retry anywhere. | Live, Movies, Series, Home | Fixed: error state with the message and a retry button; a retry bar on Home |
| 2 | P0 | Phone: that error pill pushed the tab bar off screen (first tab drawn as an overflow stripe, 32 px). | top bar | Fixed: round mark on phones, tab row can never overflow; tapping the mark explains and offers a retry |
| 2b | P1 | The wallpaper kept its 16:9 shape, so every phone (wider than 16:9) had a hard-edged black band down each side behind the content. Found on the emulator, not in the test pictures. | every page | Fixed: the wallpaper fills the screen |
| 3 | P1 | Phone home: the matches (the thing that changes daily) were below the fold; the three static cards took all the height. Tablet: fixed 270 high cards left the bottom of the screen empty. | Home | Fixed: card height follows the screen (148 on phones, up to 360 on tablets). TV unchanged |
| 4 | P1 | No feedback on touch. `Tap` only reacts to hover and focus, and a touch screen has neither, so cards and rows did nothing when pressed. Settings rows had no ripple (drawn behind the glass). | everywhere | Fixed: press scale 0.97, ripples visible, honours "remove animations" |
| 5 | P1 | Android TV: the focus ring is white and the selected category row is white, so focus on the selected row could not be seen. Same in the audio/subtitle panel. | Live, Movies, Series, player | Fixed: accent-colour ring on selected rows |
| 6 | P1 | Loading showed the empty-state icon with "loading…" text, then jumped to content. | Live, Movies, Series, series detail | Fixed: placeholder rows / poster grid that breathe slowly |
| 7 | P1 | Touch targets. The phone canvas is drawn at about 0.8, so the 44 back/close buttons were about 35 dp, pills about 30 dp, tabs about 32 dp. | all | Improved: 52 round buttons, 48 min pills, taller tabs and category rows. Still under 48 dp on phones, see "Left for later" |
| 8 | P1 | 22 different text sizes picked by hand (12, 13, 13.5, 14, 15, 15.5 … 46). | all | Fixed: 8 steps (13, 14, 16, 18, 22, 26, 32, 40) applied in `th()` on Android |
| 9 | P1 | Arabic counted nouns were wrong: "باقي 4 يوم", "3 قناة". Large counts had no separator: "12843 قناة". Home showed "0 قناة" while loading. | Home, Live, Settings, match picker | Fixed: "4 أيام", "قناتين", "12,843 قناة"; count hidden while empty |
| 10 | P1 | Copy for the wrong device: favourites said "press the right mouse button"; tooltips said "(Esc)" and "(M)" on a phone. | Favourites, player | Fixed: long-press wording per device, plain tooltips |
| 11 | P2 | Long names overflowed: the greeting with a long user name, the match header with two long clubs, the channel-change banner, the movie detail on a phone (3 px). | Home, match picker, player, movie detail | Fixed |
| 12 | P2 | Emoji and font glyphs as icons: ⭐ and 🕘 in category names, ★ for ratings (missing in the app font, so it fell back to a system glyph). | Live, Movies, Series, posters | Fixed: drawn icons |
| 13 | P2 | Missing poster showed the title inside the tile and again under it. Detail pages repeated the title under the poster, next to the heading. | Movies, Series, detail | Fixed: quiet film mark; no second title |
| 14 | P2 | Decoration without a job: theme swatches with a gradient and a coloured glow; two stacked vignettes on the home cards; a large purple icon above the "what should we call you" heading. | Settings, Home, name setup | Fixed: flat swatch, one scrim under the words, heading stands alone |
| 15 | P2 | Cast sheet stretched across the whole landscape screen; "no TV found" was a line of grey text with no action. | cast sheet | Fixed: 600-wide column, drag handle, "search again" button |
| 16 | P2 | Sign-in fields used the text keyboard: auto-capitals and auto-correct on a server link and user name; no Next between fields; one generic error. | sign-in | Fixed |
| 17 | P2 | A disabled glass button looked exactly like a live one ("clear intro marks" with nothing to clear). | Settings | Fixed: dimmed |
| 18 | P2 | A large system font pushed text out of the fixed-height rows. | all | Fixed: follows the system size up to 1.15 |
| 19 | P3 | Empty states were an icon and a sentence, with no next step. | Favourites, search, all-channels search, series detail | Fixed where an obvious next step exists |
| 20 | P3 | RTL: a few physical `left` / `right` insets. They sit on the correct side today because the app is always RTL. | detail back button, picker spinner | Fixed the two touched; the rest are noted below |

## Left for later (not done in 1.5.0)

1. **Phone canvas scale.** `TvScale` lays phones out on a 1060×520 canvas and shrinks it to fit (about
   0.8 on a 6 inch phone). That is the root of small text and small targets. A real fix is phone-specific
   layouts, which is a redesign, not polish. Targets are larger now but not a full 48 dp on phones.
2. **Blur cost.** Every glass button is a `BackdropFilter`. On weak Android TV boxes this can drop frames
   while scrolling. Needs profiling on hardware before changing; nothing was changed.
3. **Player error has no retry.** The "cannot play" box fades after 4 s and leaves a black screen. A retry
   is a playback behaviour change, so it was left out of this pass.
4. **Spacing scale.** A `Gap` scale (4, 8, 12, 16, 24, 32, 48) exists and the changed widgets use it; older
   screens still mix 26 / 22 / 14 / 30 / 44. Converting them all is safe only with a device to look at.
5. **Remaining physical insets** (`left:` on badges and the status badge alignment): harmless while the app
   is RTL-only.
6. **Top tabs on a touch phone.** Seven top tabs is a TV pattern; Material would use a rail on tablets.
   Kept: it is the product's identity and shared with the TV builds.
7. **Password field has no show/hide.** A new control, so not added here.

## Before / after

Pictures are in `docs/polish-android-2026-12/before` and `/after`, named `<device>-<screen>.jpg`
(45 each). Posters and logos are never fetched in the harness, so every picture shows its fallback.

| Screen | Before | After | What changed |
|--------|--------|-------|--------------|
| Home, phone | ![](polish-android-2026-12/before/phone-home.jpg) | ![](polish-android-2026-12/after/phone-home.jpg) | matches above the fold, "4 أيام", "12,843" |
| Home, tablet | ![](polish-android-2026-12/before/tablet-home.jpg) | ![](polish-android-2026-12/after/tablet-home.jpg) | cards use the height |
| Live failed load, phone | ![](polish-android-2026-12/before/phone-live-error.jpg) | ![](polish-android-2026-12/after/phone-live-error.jpg) | overflow gone, real error state with retry |
| Live loading, phone | ![](polish-android-2026-12/before/phone-live-loading.jpg) | ![](polish-android-2026-12/after/phone-live-loading.jpg) | placeholders |
| Movies loading, phone | ![](polish-android-2026-12/before/phone-movies-loading.jpg) | ![](polish-android-2026-12/after/phone-movies-loading.jpg) | placeholders |
| Movies, phone | ![](polish-android-2026-12/before/phone-movies.jpg) | ![](polish-android-2026-12/after/phone-movies.jpg) | film mark, drawn rating star, taller rows |
| Live, TV | ![](polish-android-2026-12/before/tv-live.jpg) | ![](polish-android-2026-12/after/tv-live.jpg) | type scale, count separator |
| Movie detail, phone | ![](polish-android-2026-12/before/phone-movie-detail.jpg) | ![](polish-android-2026-12/after/phone-movie-detail.jpg) | no overflow, no duplicate title, larger back button |
| Series detail, phone | ![](polish-android-2026-12/before/phone-series-detail.jpg) | ![](polish-android-2026-12/after/phone-series-detail.jpg) | same |
| Favourites empty, phone | ![](polish-android-2026-12/before/phone-favorites-empty.jpg) | ![](polish-android-2026-12/after/phone-favorites-empty.jpg) | right words for touch, a next step |
| Settings, phone | ![](polish-android-2026-12/before/phone-settings.jpg) | ![](polish-android-2026-12/after/phone-settings.jpg) | ripples, flat swatches, 48 buttons |
| Match channels, phone | ![](polish-android-2026-12/before/phone-match-channels.jpg) | ![](polish-android-2026-12/after/phone-match-channels.jpg) | long club names fit |
| Sign-in, phone | ![](polish-android-2026-12/before/phone-welcome.jpg) | ![](polish-android-2026-12/after/phone-welcome.jpg) | taller buttons |
| Cast sheet, phone | ![](polish-android-2026-12/before/phone-cast-sheet.jpg) | ![](polish-android-2026-12/after/phone-cast-sheet.jpg) | column, handle, search again |

Emulator (real Android rendering): wallpaper before and after the fix.

| Before the wallpaper fix | After |
|---|---|
| ![](polish-android-2026-12/emulator/phone-home-before-wallpaper-fix.jpg) | ![](polish-android-2026-12/emulator/phone-home.jpg) |

Also from the emulator: [Live](polish-android-2026-12/emulator/phone-live.jpg),
[Settings](polish-android-2026-12/emulator/phone-settings.jpg),
[Favourites](polish-android-2026-12/emulator/phone-favorites.jpg).

The player overlay is not in the pictures: the player needs the native video library, which the test
host does not have. Its changes are covered by widget tests where possible (`ZapBanner`, buttons).

## Tests

- `flutter analyze`: no issues.
- `flutter test`: 109 passed, 14 skipped (the skipped ones are opt-in screenshot and real-account tests).
- New: `test/android_polish_test.dart` (23 tests). Each group checks the Android behaviour and that a
  Samsung TV still gets the old one (sizes, names, button height, plain states).
- New, opt-in: `test/polish_screenshots_test.dart`. It also reports layout overflows; the after run has none.

## Unverified on hardware

Only the phone emulator was used (launch, four screens, touch navigation). Nothing was run on a real
phone or tablet, and nothing at all on Android TV (no TV emulator run). The player, the cast sheet and
the sign-in form were not opened on the emulator. To check by hand:

1. Press feel: the 0.97 press scale and 90 ms timing on a real touch screen.
2. Android TV with a remote: the accent focus ring on the selected category; that D-pad order is unchanged.
3. Phone keyboards: URL keyboard and Next / Done on the sign-in form (Samsung and Gboard).
4. The cast sheet width and drag handle in landscape, with real devices listed.
5. System font size at "largest": text stays inside rows.
6. Frame rate while scrolling Live and Movies on a low-end TV box.
7. Home card height on a small phone (5.5 inch) and on a 4:3 tablet.
8. 1.5.0 installs over 1.4.1 (same debug signing key as before).
