![SpotRoute](docs/images/banner.png)

# SpotRoute

**Every app. Every tab. Its own speaker.**

Per-app and per-tab audio routing with EQ for macOS. Send calls to the headphones and music to the
speaker, each app at its own volume, with a 10-band EQ and a live spectrum analyzer.
No virtual audio driver, no third-party libraries: Objective-C, Cocoa, Core Audio process taps and
AVAudioEngine. macOS 14.2 or later.

<img src="docs/images/demo.gif" alt="Two browser tabs: a conference talk goes to the headphones, lo-fi radio to the speaker, each with its own EQ" width="640">

<img src="docs/images/window.png" alt="The SpotRoute window: analyzer, outputs and apps, each with its own output, volume and EQ" width="450">

## Why SpotRoute

| | SpotRoute 0.15 | SoundSource 6 | FineTune |
| --- | --- | --- | --- |
| One browser tab as its own source | yes, Chrome and Brave (Pro) | not listed | not listed |
| Apps on their own outputs | up to 3 free, more with Supporter/Pro | yes | yes |
| EQ per app | presets free, own curve with Pro | yes | yes, with AutoEQ |
| macOS | 14.2 (Sonoma) or later | 15 or later | 15 or later |
| Price | free; extras as a thank-you for donations | paid | free |

"Not listed" means we found no such feature on that project's own page, not that we tested it.
Details and sources: [SpotRoute vs SoundSource and FineTune](https://xyzizm.github.io/spotroute-core/soundsource-alternative.html).

## Download

Get the latest build from [Releases](https://github.com/xyzizm/spotroute-core/releases/latest):
the `.dmg` is the easiest. SpotRoute is not notarized by Apple yet, so macOS asks you
to allow it once. **Read [Opening SpotRoute for the first time](OPEN-UNSIGNED.md)** before you
start ([по-русски](OPEN-UNSIGNED.ru.md)). It also shows how to check the download's SHA-256.

1. Open the `.dmg` and drag **SpotRoute** into **Applications**.
2. Open SpotRoute, then allow it in **System Settings → Privacy & Security → Open Anyway**.
3. Allow **System Audio Recording Only** when asked: SpotRoute reads each app's sound to send it to
   another output. Sound is never saved or sent anywhere.

## Free and open core

This repository is the **open core** of SpotRoute, under the GNU GPL v3 (see `LICENSE`). It builds
and runs on its own:

- Route up to 3 apps to their own output; everything else follows the macOS output
  (the macOS output takes no slot).
- Per-app volume and mute, EQ presets per app, live spectrum analyzer.
- Output-loss protection: when headphones go away the app is held silent, never sent to the
  speakers, and its route comes back with them.
- Main window and a menu bar item with every route.
- Self-checks of each route, a bug report saved to a file.

**The official build in Releases is not only this code.** It adds a closed-source module with
thank-you features for donors: more apps, volume keys that follow the playing device, your own
EQ curve, playback resume when headphones return and browser tabs (with a browser extension).
Supporter from $3, Pro from $18 in total; new installs get 3 days of Pro to try. Details and terms:
[DONATE.md](DONATE.md).

## Build from source

Requirements: macOS 14.2 or later, Xcode Command Line Tools.

```bash
./build-core.sh        # → build/v015-core/SpotRoute.app (universal, signed locally)
./verify.sh            # build + self-tests (windows stay invisible)
open build/v015-core/SpotRoute.app
```

## Uninstall

Quit SpotRoute, then delete:

- `/Applications/SpotRoute.app`
- `~/Library/Application Support/SpotRoute/`
- `~/Library/Preferences/ru.spotroute.app.plist` (`ru.spotroute.app.core.plist` for a source build)
- the browser bridge of the official build, if you used tabs:
  `~/Library/Application Support/<browser>/NativeMessagingHosts/ru.spotroute.tabs.json`
  (for example `Google/Chrome`, `BraveSoftware/Brave-Browser`), and the SpotRoute extension in
  the browser.

To take back the audio permission: **System Settings → Privacy & Security → Screen & System Audio
Recording**.

## Help and feedback

Telegram group: https://t.me/spotroute. English first, all languages welcome. In the app,
**Feedback** saves a report file and opens the group; nothing is sent by itself.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

---

## По-русски

SpotRoute направляет звук каждого приложения и каждой вкладки браузера macOS на свой выход:
колонки, наушники, Bluetooth-колонку, монитор. Без виртуального драйвера, macOS 14.2+.

Скачать: [Releases](https://github.com/xyzizm/spotroute-core/releases/latest), файл `.dmg`.
Сборка пока не заверена Apple: как открыть её в первый раз, написано в
[OPEN-UNSIGNED.ru.md](OPEN-UNSIGNED.ru.md).

Это **открытое ядро** (GPL v3): до 3 приложений на своих выходах, пресеты эквалайзера, анализатор,
окно и значок в строке меню. Официальная сборка в Releases содержит ещё закрытый модуль с
функциями в знак благодарности за пожертвования (Supporter от $3, Pro от $18 в сумме):
подробности и условия в [DONATE.md](DONATE.md).

Помощь и отзывы: группа в Telegram https://t.me/spotroute.
Сборка из исходников: `./build-core.sh`, проверка: `./verify.sh`.
