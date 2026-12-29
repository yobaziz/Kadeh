# Kadeh

**English** · [Türkçe](README.tr.md)

Kadeh ("wine glass" in Turkish) is a small Mac app for running Windows games on Apple Silicon. It puts Wine, Apple's D3DMetal and the open source DXMT behind one simple window.

> **Beta.** Tested on a single Mac with a handful of games. Expect bugs.

![Kadeh main window](docs/app.png)

## New in 0.5.1

- **Leftovers are cleaned up.** If Wine crashes, Kadeh closes the pieces it leaves running, so they no longer use the processor for nothing.

From 0.5.0:

- **Know before you play.** Games that cannot open because of their anti-cheat are marked, with the name of the protection.
- **Suggestions from other players.** The translator a game was reported to work with, and its known issues.
- **Why did it close?** When a game crashes, its page says why in one sentence, with one thing to try.
- **Steam no longer freezes at start** because of a rare bug in Wine.

Everything that changed is on the [Releases](../../releases) page.

## Why

- Run Windows Steam games on a Mac without learning Wine.
- Stay light: a small native app, no background services.
- Get playable frame rates on a fanless MacBook Air.

## Features

- **Game list:** your installed Steam games with a Play button
- **Settings per game:** upscaling, frame generation, FPS limit and overlay, or the general settings
- **Game notes:** anti-cheat warnings, suggested translator and known issues for about 680 games, stored in the app
- **Crash reasons:** why a Steam game closed, with a button that opens its log
- **Bottles:** separate Windows environments, with one-click Steam setup
- **Translator choice:** D3DMetal or DXMT, per bottle
- **MetalFX upscaling:** Off, Quality, Balanced and Performance, sized for each screen
- **Frame generation:** 60 → 120 fps on a 120 Hz screen, 45 → 60 fps on a 60 Hz one
- **FPS limit and overlay:** FPS, resolution, temperature, memory and load on top of the game

The app is in English and Turkish, with light and dark appearance. Upscaling and frame generation need D3DMetal and a 64-bit game.

## Performance

M2 MacBook Air (8-core GPU, 16 GB, no fan), macOS 27. Your results will differ.

### On the MacBook screen (60 Hz)

What each mode draws:

| Mode | MacBook Air screen | 1080p monitor |
|---|---|---|
| Off | 2560 × 1664 | 1920 × 1080 |
| Quality | 2048 × 1332 | 1600 × 900 |
| Balanced | 1710 × 1112 | 1280 × 720 |
| Performance | 1280 × 832 | 1024 × 576 |

![Game menu text in 0.2.0 and 0.3.0](docs/sharpness.jpg)

How to Fish with frame generation draws 45 fps and shows 60 fps in Off, Quality and Balanced. Full resolution is heavy, so use Balanced in demanding games.

![Overlay on the MacBook screen](docs/mac-screen.jpg)

### On a 1080p monitor (120 Hz)

Measured in Aviassembly with version 0.1.

**Upscaling**, in game, plane parked on the runway:

| Mode | Rendered at | FPS |
|---|---|---|
| Off | 1080p | 76 |
| Quality | 900p | 84 |
| Balanced | 720p | 99 |
| Performance | 576p | about 115 |

![The same scene in all four modes](docs/upscaling.jpg)

**Frame generation**, main menu, Balanced upscaling:

| Game renders | Screen shows | Frame pacing |
|---|---|---|
| 60 fps | 120 fps | every frame on time |
| 45 fps | 90 fps | slightly uneven, 90 does not divide into 120 Hz |
| 30 fps | 60 fps | every frame on time |

![A generated frame between two real ones](docs/frame-generation.jpg)

Motion looks smoother, but input does not get faster. It adds a small delay, so leave it off in competitive games.

**Translators**, main menu, 1080p, no upscaling: D3DMetal 69–74 fps, DXMT 41–42 fps.

A fanless Mac slows down when it gets hot. A 45 or 30 fps limit helps in long sessions.

## Install

You need an Apple Silicon Mac with macOS 15 or later, Rosetta and about 3 GB of free space. If Rosetta is missing, Kadeh tells you how to install it. Frame generation needs macOS 26.

1. Download `Kadeh-0.5.1-beta.zip` from [Releases](../../releases) and unzip it.
2. Move Kadeh to Applications and open it. macOS will block it, because the app is not notarized by Apple.
3. Open **System Settings → Privacy & Security** and click **Open Anyway**.
4. In Kadeh, press **Start Setup**. It downloads Wine, DXMT and D3DMetal, about 470 MB in total.

Those three are not included in the download and keep their own licenses. D3DMetal is part of Apple's Game Porting Toolkit and is covered by Apple's license.

To build it yourself you need Xcode or the Command Line Tools: run `scripts/setup-wine.sh`, `scripts/setup-dxmt.sh`, `scripts/setup-d3dmetal.sh` and then `scripts/build.sh`.

## Permissions

Kadeh never asks for Screen Recording, Accessibility or Full Disk Access, and games do not see your Documents or Desktop folders. macOS may ask about the local network (Steam), the microphone (voice chat) or external disks. You can say no.

## Known limits

- Most online games with anti-cheat will not run. Kadeh marks the ones it knows about, but its list is not complete.
- Suggestions and known issues come from other players and other setups. They are hints, not promises.
- The first launch of a game can be slow while Rosetta translates it.
- On-screen text gets softer with upscaling and in generated frames.
- Some games save their own resolution. If one looks soft, choose the highest resolution in its settings once.
- While a game runs at full resolution on the MacBook screen, the Steam window looks smaller. It returns to its size afterwards.
- If you plug in a monitor during a game, restart the game to get the right size.

## Made with AI

The code, tests and measurements in this project were written and run by an AI assistant, Claude Code. A human decides what gets built and tests it with real games. Please read the code with that in mind, and report anything that looks wrong.

Technical decisions and measurements, in Turkish: [CLAUDE.md](CLAUDE.md)

## Credits

[Wine](https://www.winehq.org), [DXMT](https://github.com/3Shain/dxmt), Apple's Game Porting Toolkit, the macOS builds by [Gcenx](https://github.com/Gcenx), and [steam-on-m1-wine](https://github.com/notpop/steam-on-m1-wine) for the Steam window research. Game notes come from [highball-db](https://github.com/gauthierpiarrette/highball-db) (CC0).

## License

Kadeh's own code is under the [MIT License](LICENSE). Wine, DXMT and D3DMetal are downloaded separately and keep their own licenses.

Not affiliated with Apple, Valve or CodeWeavers.
