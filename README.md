# SpotRoute

Per-app audio router for macOS. Send each app to any output: speakers, headphones, a Bluetooth
speaker, a display. No virtual audio driver, no third-party libraries: Objective-C, Cocoa,
Core Audio process taps and AVAudioEngine.

This repository is the **open core** of SpotRoute, under the GNU GPL v3 (see `LICENSE`).

## What the open core does

- Route up to 3 apps to their own output; everything else follows the macOS output
  (the macOS output takes no slot).
- EQ presets per app, live spectrum analyzer.
- Main window and a menu bar item with every route.
- Self-checks of each route, a bug report saved to a file.

The official SpotRoute build adds thank-you features for donors (more apps, per-app volume,
your own EQ curve, Bluetooth auto-restore, browser tabs) from a closed module. The open core
builds and runs on its own without it.

## Build

Requirements: macOS 14.2 or later, Xcode Command Line Tools.

```bash
./build-core.sh        # → build/v015-core/SpotRoute.app (universal, signed locally)
./verify.sh            # build + self-tests (windows stay invisible)
open build/v015-core/SpotRoute.app
```

On first start macOS asks for permission to capture system audio: SpotRoute needs it to send an
app's sound to another output. Sound is never recorded or sent anywhere.

## Donations

SpotRoute is free. If it helps you, see `DONATE.md`.

## Help and feedback

Telegram group: https://t.me/spotroute. In the app, **Report Bug** saves a report file and opens the
group; nothing is sent by itself.

## Contributing

See `CONTRIBUTING.md`.

---

## По-русски

SpotRoute направляет звук каждого приложения macOS на свой выход: колонки, наушники,
Bluetooth-колонку, монитор. Без виртуального драйвера.

Это **открытое ядро** (GPL v3). Бесплатно: до 3 приложений на своих выходах, пресеты
эквалайзера, анализатор, окно и значок в строке меню. Официальная сборка добавляет функции в
знак благодарности за пожертвования (Supporter от $3, Pro от $18 в сумме): подробности и
условия в `DONATE.md`.

Помощь и отзывы: группа в Telegram https://t.me/spotroute.

Сборка: `./build-core.sh`, проверка: `./verify.sh`.
