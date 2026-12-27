# Kadeh

**English** · [Türkçe](README.tr.md)

Kadeh ("wine glass" in Turkish) is a small Mac app for running Windows games on Apple Silicon. It puts Wine, Apple's D3DMetal and the open source DXMT behind one simple window.

> **Beta.** Tested on a single Mac with a handful of games. Expect bugs.

![Kadeh main window](docs/app.png)

## Why

- Run Windows Steam games on a Mac without learning Wine.
- Stay light: a small native app, no background services.
- Get playable frame rates on a fanless MacBook Air.

## Features

- **Bottles:** separate Windows environments, with one-click Steam setup. Right-click one to move it to the Trash
- **Translator choice:** D3DMetal or DXMT, per bottle
- **MetalFX upscaling:** Quality, Balanced and Performance
- **Frame generation (2×):** shows a 60 fps game at 120 fps
- **FPS limit and overlay:** FPS, temperature, memory and load on top of the game

The app is in English and Turkish, with light and dark appearance. Upscaling and frame generation need D3DMetal and a 64-bit game.

## Performance

M2 MacBook Air (8-core GPU, 16 GB, no fan), 1920×1080 at 120 Hz, macOS 27, one game: Aviassembly. Your results will differ.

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

1. Download `Kadeh-0.2.0-beta.zip` from [Releases](../../releases) and unzip it.
2. Move Kadeh to Applications and open it. macOS will block it, because the app is not notarized by Apple.
3. Open **System Settings → Privacy & Security** and click **Open Anyway**.
4. In Kadeh, press **Start Setup**. It downloads Wine, DXMT and D3DMetal, about 470 MB in total.

Those three are not included in the download and keep their own licenses. D3DMetal is part of Apple's Game Porting Toolkit and is covered by Apple's license.

To build it yourself you need Xcode or the Command Line Tools: run `scripts/setup-wine.sh`, `scripts/setup-dxmt.sh`, `scripts/setup-d3dmetal.sh` and then `scripts/build.sh`.

## Permissions

Kadeh never asks for Screen Recording, Accessibility or Full Disk Access, and games do not see your Documents or Desktop folders. macOS may ask about the local network (Steam), the microphone (voice chat) or external disks. You can say no.

## Known limits

- Most online games with anti-cheat will not run.
- The first launch of a game can be slow while Rosetta translates it.
- On-screen text gets softer with upscaling and in generated frames.

## Made with AI

The code, tests and measurements in this project were written and run by an AI assistant, Claude Code. A human decides what gets built and tests it with real games. Please read the code with that in mind, and report anything that looks wrong.

Technical decisions and measurements, in Turkish: [CLAUDE.md](CLAUDE.md)

## Credits

[Wine](https://www.winehq.org), [DXMT](https://github.com/3Shain/dxmt), Apple's Game Porting Toolkit, the macOS builds by [Gcenx](https://github.com/Gcenx), and [steam-on-m1-wine](https://github.com/notpop/steam-on-m1-wine) for the Steam window research.

## License

Kadeh's own code is under the [MIT License](LICENSE). Wine, DXMT and D3DMetal are downloaded separately and keep their own licenses.

Not affiliated with Apple, Valve or CodeWeavers.
