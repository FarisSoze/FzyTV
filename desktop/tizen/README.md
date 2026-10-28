# FzyTV for Samsung TV (Tizen)

Regenerate the Tizen icon, Android launcher icons, and TV banner with `python tools/make_flutter_icons.py` from the repository root (requires Pillow).

The same Dart app as Windows, built with [flutter-tizen](https://github.com/flutter-tizen/flutter-tizen).
Target: Samsung TVs on Tizen 8.0+ (2024 models, e.g. QA65S95D). Output is a `.tpk` (native Tizen package;
`.wgt` is only for web apps).

## What differs on the TV

- Video: `lib/player/avplay_controller.dart` uses Samsung AVPlay (`video_player_avplay`) instead of mpv.
  No "sound from another channel" (the TV runs one AVPlay player at a time).
- `lib/core/platform.dart`: `isTv` (Tizen reports Linux). Guards window_manager, the file picker
  (backup save/restore hidden), the full-screen button and the volume slider (the remote has volume keys).
- Remote: arrows move focus, OK = Enter/Select, Back = browserBack. In the player: OK shows the
  buttons with Play focused, Back hides them, then closes the player.
- Phone link (`lib/services/link_server.dart`, `lib/screens/phone_link.dart`): the sign-in screen, Settings >
  Add account and Settings > "نسخة احتياطية عبر الجوال" show a QR code. It opens a page served by the TV
  (dart:io, ports 8686-8689, random token in the path, home-network clients only, running only while the QR is
  on screen) to add a subscription or download / restore the backup. Same page and backup format as the Apple TV.

## Build (this PC)

```sh
export TIZEN_SDK=F:/dev/tools/tizen-studio DOTNET_ROOT=F:/dev/tools/dotnet PATH="/f/dev/tools/dotnet:$PATH"
unset NoDefaultCurrentDirectoryInExePath
F:/dev/tools/flutter-tizen/bin/flutter-tizen.bat build tpk --device-profile tv --dart-define=APP_VERSION=1.2-tvN
git checkout windows/flutter .metadata   # flutter-tizen rewrites these (line endings / its Flutter revision)
```

Needs: flutter-tizen, .NET 8 SDK, Tizen Studio 6.1 CLI with `TIZEN-8.0-NativeAppDevelopment-CLI`, and an
active security profile (`tizen security-profiles list`). The package is signed with a local developer
certificate; on the TV, Apps2Samsung re-signs it with a Samsung certificate for that TV's DUID.

`api-version` in `tizen-manifest.xml` must stay 8.0 for Tizen 8/9 TVs: video_player_avplay ships one native
library per api-version (6.0 / 6.5 / 7.0 / 8.0 / 10.0).
