# RUNVI

**Arcade parkour for GTA VI single-player on Windows with Tequila and VISE.**

[Українська](README.md) · [Offline checks in Ukrainian](reports/QA_0351.md)

Chain a vault into a flip and time a roll before landing. Each move has a separate binding. Walls, ledges, vaults and water entries depend on the surrounding geometry. Choose Parkour, FreeRunning, Tricking, Wall Flips or your own User Mode.

![Mode selection with Ukrainian text](docs/images/modes.png)

**v0.35.1 is a pre-release.** The scripts and animation packs have been checked offline. Gameplay in Tequila and a physical DualSense still need confirmation for this build.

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

An independent fan project by Little Bit. Unaffiliated with Rockstar Games or Take-Two Interactive.
