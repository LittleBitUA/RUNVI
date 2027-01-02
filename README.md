# RUNVI — Parkour & Freerunning Mod for GTA VI

**A working, playable experimental parkour and freerunning mod for Grand Theft Auto VI single-player on Windows, powered by Tequila and VISE.**

![Version](https://img.shields.io/badge/version-0.35.1-blue)
![Development](https://img.shields.io/badge/status-early%20development-orange)
![Platform](https://img.shields.io/badge/platform-Windows-blue)
![Contributions](https://img.shields.io/badge/contributions-welcome-brightgreen)

**English** | [Українська](README.uk.md)

[Download RUNVI](https://github.com/LittleBitUA/RUNVI/releases) · [Report a bug](https://github.com/LittleBitUA/RUNVI/issues) · [Contribute](https://github.com/LittleBitUA/RUNVI/pulls)


## Gameplay Showcase

Watch RUNVI in action! This video demonstrates the current experimental parkour and freerunning system.

[![RUNVI Gameplay Showcase](https://img.youtube.com/vi/gHiT6XoZjgk/maxresdefault.jpg)](https://youtu.be/gHiT6XoZjgk)

[Watch on YouTube](https://youtu.be/gHiT6XoZjgk)

## Current Development Status

> [!IMPORTANT]
> RUNVI is a functional and playable mod, but it is still in early development. The current animations are rough, some movements look unnatural, and animation transitions need significant improvements.

The core parkour system works. However, the project is far from its intended level of visual quality and gameplay polish.

Our goal is to build a responsive, enjoyable and visually convincing parkour system that feels like a natural extension of GTA VI.

## Help Wanted — Animators and Modders Welcome!

**Animation quality is currently our biggest challenge.**

We are looking for people with experience in GTA modding, animation development, character movement systems and game scripting who would like to help improve RUNVI.

We would particularly appreciate help with:

- Improving existing parkour and freerunning animations.
- Creating new, more natural animations.
- Animation blending and smooth transitions.
- Root motion and movement synchronization.
- Wall interactions, vaults and obstacle detection.
- Landing, rolling and recovery animations.
- VISE and Luau scripting.
- Controller compatibility.
- Gameplay testing and performance improvements.

Even if you are not a developer, you can still help by sharing gameplay recordings, reporting bugs, testing different configurations or suggesting improvements.

If you know how to improve any part of RUNVI, please get involved!

[Open an issue](https://github.com/LittleBitUA/RUNVI/issues) or [submit a pull request](https://github.com/LittleBitUA/RUNVI/pulls).

**Let's build a better parkour system together.**

## About RUNVI

RUNVI introduces arcade-style parkour, freerunning, tricking and acrobatic movement to GTA VI.

The project focuses on giving players more freedom of movement through customizable tricks, movement modes and controller support.

Chain a vault into a flip and time a roll before landing. Each move has a separate binding. Walls, ledges, vaults and water entries depend on the surrounding geometry. Choose Parkour, FreeRunning, Tricking, Wall Flips or your own User Mode.

![Mode selection with Ukrainian text](docs/images/modes.png)

**v0.35.1 is an experimental pre-release.** The scripts and animation packs have been checked offline. Gameplay in Tequila and a physical DualSense still need confirmation for this build.

## Install

1. Close the game. Install [VISE for Windows](https://github.com/letilav0/VISE/releases/latest) with Luau, VFS and VISE Menu.
2. In **Releases → v0.35.1 → Assets**, download **RUNVI_0.35.1_Windows.zip**. Extract it to a separate folder. The optional **RUNVI_0.35.1_Previews.zip** contains two offline browser previews. Verify both downloads with **RUNVI_0.35.1_SHA256SUMS.txt**.
3. Open PowerShell in the extracted Windows package. Replace the example path with the folder containing both **tequila.exe** and **vise_core.dll**.

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Install-RUNVI.ps1" -GameRoot "D:\Games\Tequila"
~~~

The installer checks 117 files before copying them and backs up replaced files to **%LOCALAPPDATA%\RUNVI\Backups**. Keep the printed backup path.

4. Load a save and press **Home** once. Enable Num Lock, then open the menu with **Numpad 8**. English is the default. Choose **Display → Language / Мова** to change it.

## Controls

- **Numpad 5** switches modes. **Numpad 0** cancels a move. Use the top number row for tricks.
- With FRS Keys on, try **8** for a front flip, **1** for a backflip, **L** for Gainer and **N** for Superman in FreeRunning. In Parkour, press **Q** near a low rail for Monkey and **C** just before landing for a roll.
- Hold **Create** on DualSense. **L1** is an alternative with GameInput and L1 GameInput enabled. Press **Delete** on the keyboard to switch between Create and Touchpad. Some backends cannot detect Touchpad clicks.
- With the modifier held, press **L3 + R3** together for the menu. In FreeRunning, **R2** starts a front flip, **L2** a backflip, **R1 + L2** a Gainer and **R1 + R2** a Superman.
- In the menu, press **Tab** or **L1 / R1** to change tabs, **Space / Square** to edit bindings, **Enter / Cross** to confirm and **Esc / Circle** to go back. **System** controls rumble. **Display** controls the HUD, previews, water entries and springboards.

![Bindings for both devices with a move preview](docs/images/controls.png)

## Troubleshooting

For an invisible menu, check VISE Menu and the overlay. For animation-only or jump-only behavior, check that both Numpad 4 and Numpad 6 diagnostic modes are off and Direct Launch is enabled. Low frame rates and uneven landing surfaces may cause a move to be rejected.

To roll back, close the game, remove the new **scripts/runvi_30.luau** and copy the contents of the backup folder into the same game root. Files that did not exist before installation have no backup. Remove only newly added RUNVI files listed in **SHA256SUMS.txt**.

For a bug report, include the game build, VISE version, character, surface, mode and exact input. Run the following from the extracted package and review the filtered output for private data before sharing an excerpt.

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Collect-RUNVI-Log.ps1" -GameRoot "D:\Games\Tequila"
~~~

[Credits](THIRD_PARTY.md) · [Licensing status](NOTICE.md)

## About the Developer

RUNVI is an independent fan-made project developed by BIDLOV.

The project is not affiliated with, endorsed by or sponsored by Rockstar Games or Take-Two Interactive.

If you enjoy RUNVI, consider giving the repository a star. It helps other players, modders and animators discover the project.

---

**RUNVI — built for movement, improved by the community.**

Made in Ukraine 🇺🇦


### Development in progress: Superman

- [Watch the updated Superman trick](https://youtu.be/hvMSjy0T6WQ)

Smoother running takeoffs and landings are currently in development.
