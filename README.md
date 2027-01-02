# RUNVI 0.0.1 — Parkour & Freerunning for GTA VI

**Developed by BIDLOV**

[Українська](README.uk.md) · [Downloads](https://github.com/LittleBitUA/RUNVI/releases/latest) · [Report a bug](https://github.com/LittleBitUA/RUNVI/issues)

RUNVI adds acrobatic parkour, freerunning and tricking to single-player GTA VI on Windows with Tequila and VISE. This is the first full public release under the new 0.0.x version line, based on development Preview 19. It is still an evolving fan project: movement depends on geometry, frame rate and the game’s animation system, and the final package has not been independently playtested in Tequila.

## What is included

- Parkour, FreeRunning, Tricking, Wall Flips and User Mode, with configurable keyboard and DualSense bindings.
- Running vault scanning, wall interactions, flips, landing rolls and a running slide.
- Original animation bank for both supported character rigs; 126 clips across 124 ZCD files (including experimental and diagnostic data).
- Updated motion for front/back/side flips, Gainer, Blansh and slide; a compact in-game interface with animated move previews and Ukrainian language.
- Optional game-native shoulder roll, when the native dictionary and an appropriate dry landing are available. The existing custom roll remains the fallback.
- Dry landing timing, verified wall contact and improved vault probes. Moves can still be rejected when safe contact cannot be confirmed.

Development videos: [original showcase](https://youtu.be/gHiT6XoZjgk) · [Superman development](https://youtu.be/hvMSjy0T6WQ).

## Installation from scratch

1. Install Tequila and a compatible [VISE](https://github.com/letilav0/VISE/releases) with Luau, VFS and VISE Menu. These are not bundled. Close the game and launcher.
2. Download **RUNVI_0.0.1_Windows.zip** from [v0.0.1](https://github.com/LittleBitUA/RUNVI/releases/tag/v0.0.1) and extract it into a separate folder. No previous RUNVI version is required.
3. Open PowerShell in the extracted folder. Substitute the path of your Tequila installation:

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Install-RUNVI.ps1" -GameRoot "D:\Games\Tequila"
~~~

The installer verifies all 208 payload files and backs up any known previous files it replaces. It supports fresh and recognized v0.35.1 / Preview 7–19 installations. It refuses unknown modified RUNVI files and competing scripts instead of overwriting them. Config, saves and other mods are not touched. If your launcher uses both root and native layouts, Auto detects an existing native runtime/layout; use `-Layout Both` explicitly only if that is your setup.

## Controls and usage

- **Home** enables or disables RUNVI. **Num8** opens the menu; **Num5** switches mode; **Num0** cancels. Enable Num Lock.
- **Left Ctrl** starts a slide while running. In Parkour, use **Num3** for Monkey and the displayed binding for other vaults. Press the roll binding during descent.
- Hold your configured DualSense modifier (Create/Share or Touchpad); modifier + L3 + R3 opens the menu. Delete switches modifier. Bindings, R2/L2, vibration, language and display are configurable.
- In the menu: Tab or L1/R1 switches tabs; Space/Square edits, Enter/Cross confirms, Esc/Circle returns. For Ukrainian, choose Display → Language / Мова.
- Use the current in-game binding list rather than relying on old screenshots. Num4/Num6 are diagnostics, not gameplay modes. Disable those and enable Direct Launch for normal tricks.
- For a vault, approach while running and press its assigned key toward a suitable obstacle; geometry and actual support remain required. Use at your own discretion in single-player, not missions or multiplayer.

## Troubleshooting and rollback

If moves conflict with a separate parkour mod, close the game and disable that mod yourself; RUNVI will never modify it. For a new install, no older RUNVI script is needed. For rollback, use the backup path printed by the installer:

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Restore-RUNVI.ps1" -GameRoot "D:\Games\Tequila" -BackupPath "C:\Users\YOU\AppData\Local\RUNVI\Backups\BACKUP"
~~~

Only the files changed by that installation are restored/removed; it rejects files that changed afterwards.
For a bug report include game, runner/VISE version, character, exact binding, frame rate and surface. Review logs before sharing:

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Collect-RUNVI-Log.ps1" -GameRoot "D:\Games\Tequila"
~~~

Optional update notification checker (no automatic download/install): `Check-RUNVI-Updates.ps1 -GameRoot "D:\Games\Tequila"`.

## Status and credits

482/482 deterministic tests passed in both Lua 5.4 and Luau; the installer was verified on disposable filesystem fixtures. This is not an in-game or multiplayer certification. Animation contributions and useful bug reports are welcome.

[Credits](THIRD_PARTY.md) · [Licensing](NOTICE.md)

Independent fan project, not affiliated with Rockstar Games or Take-Two Interactive. Developed by BIDLOV. Made in Ukraine 🇺🇦.
