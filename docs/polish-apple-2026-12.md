# FzyTV Apple polish audit, December 2026

Scope: the Swift app in `IPTVPlayer/` (Apple TV, iPad, iPhone landscape). Read from source on a Windows
machine: nothing here was seen on a screen. Compile checks ran on Codemagic. `desktop/` was not touched.

Verdict before the pass: the app already had a point of view (Thmanyah Sans, the hand-stretched greeting,
bundled art, glass cards, plain Saudi-dialect copy). It did not read as generated. What let it down was
detail work: text too small to read, emoji standing in for icons, spinners and "loading" sentences,
empty lists that did not say why, glows on every selected thing, and a fixed orange that ignored the theme.

## Findings, ranked

P1 = fix before release. P2 = fix in this pass if cheap. P3 = polish. "Fixed" means changed on this branch.

| # | Sev | Finding | Where | Status |
|---|---|---|---|---|
| 1 | P1 | Text below any legible size. iPhone text scale is about 0.45, so `.th(16)` drew at 7 pt and `.th(22)` at 10 pt (Apple's floor is 11 pt). Apple TV used 16 to 19 pt text meant to be read from a sofa. | match cards, chips, badges, card counts, club tiles | Fixed: floor of 11 pt (iPhone, iPad) and 20 pt (Apple TV) inside `Font.th` |
| 2 | P1 | No type scale: 26 different sizes (16, 17, 18, 19, 20, 21 ... 64, 70), near-duplicates one point apart. | every view | Fixed: seven sizes, 20 / 22 / 25 / 29 / 36 / 46 / 60 |
| 3 | P1 | Emoji and glyphs as icons: "⭐ المفضلة", "🕘 آخر مشاهدة", "★ 7.4", "✓" in headers and messages. They render in another style and colour than the SF Symbols beside them. | category columns, poster badge, movie detail, match picker, tracks panel | Fixed: SF Symbols (`star.fill`, `clock.arrow.circlepath`), check marks dropped where an icon already says it |
| 4 | P1 | Loading shown as a spinner or the sentence "جاري تحميل…" in the middle of an empty screen; the layout jumps when content lands. | Movies, Series, Live, episodes, home matches | Fixed: outlines of the real layout (poster grid, channel rows, episode rows, match cards), still under Reduce Motion |
| 5 | P1 | Empty and failed looked the same: "ما فيه قنوات هنا" whether the category was empty, the subscription had none, or the server did not answer. No way to retry from the screen. | Live, Movies, Series, episodes, All channels search | Fixed: three distinct messages; a failed load shows the reason and "حاول مرة ثانية" |
| 6 | P1 | Theme ignored in the player: programme progress, seek slider and stream-info title were fixed `.orange` in the blue, green and purple themes. | `PlayerScreen` | Fixed: `Theme.accent` |
| 7 | P2 | Missing poster printed the title twice (once in the placeholder, once in the caption below) over a grey gradient. | `PosterCard` | Fixed: flat surface with a film mark, title once |
| 8 | P2 | Coloured zero-offset glows on focus and selection (glass buttons, follow tiles, check badge, Done button, trophy, theme swatch). Decoration, and it muddied which tile is focused versus selected. | `GlassButtonStyle`, `FollowTileStyle`, `CheckBadge`, `AccentButtonStyle`, Settings | Fixed: focus = accent or white edge + lift + real drop shadow; selection = accent edge + tint |
| 9 | P2 | Shelf titles floated: title and row were siblings in a 50 pt stack, so a title sat as far from its own row as from the row above. First card's focus growth was cut at the scroll edge. | Favorites, Search | Fixed: one `Shelf` (title bound to its row, edge room for focus), one `ChannelTile` |
| 10 | P2 | Counts: "12480 قناة" with no separator, "3 قناة" (wrong Arabic plural), "0 قناة" flashing at launch, device-locale digits in one place and Latin in the rest. | Home cards, Live, All channels title | Fixed: `Count` helper, grouped Latin digits, 1 / 2 / 3–10 / 11+ forms, nothing while empty |
| 11 | P2 | QR page with no network address showed a spinner next to "I could not find the address": two contradicting states. Form error was one generic sentence. | `PhoneLinkView`, `AccountForm` | Fixed: framed placeholder + what to do; error names what to check per account type |
| 12 | P2 | Icon-only buttons had no VoiceOver label, one had an English one ("Pause"). Close button was 40 pt, search clear and seek buttons smaller than 44 pt. | player, close, follow picker | Fixed: Arabic labels, 44 pt and 60 pt targets |
| 13 | P2 | Motion: home reveal moved 30 pt over 0.6 to 0.7 s and ignored Reduce Motion; check badge grew from scale 0 and left with ease-in. | Home, follow picker | Fixed: 14 pt over 0.4 s, fade only under Reduce Motion; badge from 0.6, ease-out exit |
| 14 | P2 | Three gradients plus a blurred stroke stacked on each home card. | `BigCard` | Fixed: the radial wash removed; text scrim and edge vignette kept |
| 15 | P3 | "S1 · E3" in an Arabic interface. | Continue row | Fixed: "م1 · ح3" |
| 16 | P3 | `chevron.left` used for "forward" in a right-to-left layout (right by luck, not by rule). | Home, Settings | Fixed: `chevron.forward` |
| 17 | P3 | Long names: zap banner and match title could run past the screen; five-digit channel numbers wrapped; "1080 · 50" badge wider than its column on iPhone. | player, match picker, channel row | Fixed: line limits, shrink-to-fit, max widths |
| 18 | P3 | Dead code: `LiveArt`, `PosterArt` (two unused gradient drawings). | `HomeView` | Removed |

## Not changed, on purpose

- Navigation, tabs, playback, networking, settings options, themes and their colours: untouched.
- The stretched greeting ("صــبـاح الـخــــيـر"), the tatweel titles and the hidden card are the app's voice. Kept.
- Glass (`.glass`) stays on floating controls and cards; it uses Apple's Liquid Glass on OS 26 and a frosted
  fallback before that. This is the material's intended use.
- Spinners that are honest: buffering over the video, the small one beside "المباريات القادمة" while it
  refreshes existing cards, the match-channel search.
- Spacing: the app already uses a consistent set (gutters 60, cards 26 to 44, groups 18 to 24). Only wrong
  groupings were fixed; a blind renumbering of every padding would risk more than it gains without a screen.

## Still open (not fixed here)

| Sev | Finding | Why left |
|---|---|---|
| P2 | Dynamic Type is not supported: all text is a fixed size scaled by screen, not by the user's text size. | Needs a layout pass on a device; the 11 pt floor is the safe part. |
| P2 | iPhone and iPad use a scaled TV layout rather than size classes. iPad portrait and Split View are the weak spots. | Structural; outside a polish pass. |
| P2 | Settings mixes 3 segmented pickers, toggles and destructive rows in one long list; on Apple TV a segmented picker in a list is slow to operate. | Behaviour change. |
| P3 | Player bottom bar has seven labelled buttons; on iPhone it scrolls sideways. A "more" menu would be calmer. | Behaviour change. |
| P3 | The phone page served by `LinkServer` still uses "✓" in its messages. | Web page, not the Swift UI. |

## Before and after, by screen

| Screen | Before | After |
|---|---|---|
| Home | Counts "12480 قناة" at 16 pt, 55% white; "جاري جلب المباريات…" text; glow on focused cards; sections slide 30 pt | Grouped Arabic counts at 22 pt, 70% white; match-card outlines while loading; focus = edge, lift, shadow; shorter reveal that respects Reduce Motion |
| Live | "⭐ المفضلة", "🕘 آخر مشاهدة"; "ما فيه قنوات هنا" for every case | Symbols in the column; channel-row outlines while loading; separate messages for empty subscription, empty category, failed load with retry |
| All channels | Search with no match showed a blank list | "ما لقينا قناة بهذا الاسم" |
| Movies / Series | Loading sentence; "★ 7.4" badge; missing poster with the title twice | Poster-grid outline; star symbol with digits kept left-to-right; quiet film placeholder |
| Movie detail | Rating as text glyph | Rating label with symbol and VoiceOver text |
| Series detail | Spinner; "ما فيه حلقات" | Episode-row outline; "ما لقينا حلقات لهذا المسلسل" with retry |
| Favorites / Search | Two hand-built shelves each, different tile sizes, system-size placeholder icon | One `Shelf`, one `ChannelTile`; "أدوّر…" while searching; no-result message quotes the query and suggests a fix |
| Player | Orange progress in every theme; English "Pause"; generic error | Theme colour; Arabic labels; error says channel or file and what to try; banner and titles truncate |
| Settings | Gradient swatch with glow | Flat accent swatch with a hairline ring |
| Sign-in / QR | Spinner beside an error; generic form error; "✓" in success text | Framed placeholder with instructions; specific error; icon carries the success |
| Follow picker | Halos on selected tiles, badge, trophy, Done; ringed header icon | Accent edge and tint only; badge pops from 60%; larger close and clear targets |
| iPhone rail | 10 pt labels | 11 pt, selected tab in medium weight |

## Not verified on a real device

Everything visual. Specifically worth a look:

1. iPhone: the 11 pt floor makes small labels about 3 pt larger. Check match cards (fixed 470 x 170 box),
   competition and club tiles, and the quality pill for clipping.
2. Apple TV: 20 pt floor in the same places; focus edge and shadow on glass cards without the glow.
3. Loading outlines: that they match the real rows closely enough not to jump, and that the breathing is calm.
4. Shelves in Favorites and Search: first and last card when focused (edge room), right-to-left scroll start.
5. Arabic counts with real numbers (1, 2, 5, 11, 103, 12,480).
6. The four themes in the player (progress, slider, stream-info title).
7. VoiceOver labels and Reduce Motion.
