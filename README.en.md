<div align="center">

# ClearFrame

**Smoother, more stable frame rates in your games, in one click.**

[![Latest release](https://img.shields.io/github/v/release/iNUIZ/ClearFrame?label=latest%20release&color=7C5CFF)](https://github.com/iNUIZ/ClearFrame/releases/latest)
[![License](https://img.shields.io/github/license/iNUIZ/ClearFrame?color=2EA043)](LICENSE)
![Windows 10/11](https://img.shields.io/badge/Windows-10%20%2F%2011-0078D6?logo=windows&logoColor=white)

[🇹🇷 Türkçe](README.md) · 🇬🇧 English

[**Download now**](https://github.com/iNUIZ/ClearFrame/releases/latest)

</div>

---

## Why ClearFrame?

- **More stable FPS:** Gathers the Windows settings that help reduce sudden frame drops during play in one place.
- **Safe and reversible:** The original value of every change is backed up first. Undo a single setting or all of them with one click.
- **No ads:** No ads, no paid tiers, no "buy now" screens.
- **Free and open source:** The entire code is public and readable. Nothing is hidden.

> ClearFrame is not a magic "FPS booster". It applies small but measurable settings and clearly shows what it changes and why.

## How to install

1. Go to the [latest release page](https://github.com/iNUIZ/ClearFrame/releases/latest) and download the **`ClearFrame-*.msi`** file.
2. **Double-click** the file and finish the setup. No administrator rights needed.
3. Open **ClearFrame** from the **Start menu** or the desktop shortcut.

## Features

- **One-click system scan:** Gives your PC a score from 0 to 100 and fixes most of the problems it finds with one click.
- **Optimization settings:** Ultimate Performance power plan, turning off Game Bar background recording, Game Mode, hardware-accelerated GPU scheduling, turning off mouse acceleration, turning off Delivery Optimization (sharing Windows updates with other PCs), an improvement for windowed games (Windows 11 only), and turning off background apps (Windows 10 only). Each card explains what the setting does and its expected impact.
- **Enable all / Disable all:** Switch all settings on or off at once. "Enable all" warns you about settings that may cause problems and lets you enable only the safe ones.
- **Drivers page:** Lists the drivers on your PC and their versions. If Windows Update has a newer version, click **Update** to install it directly. The search can take 1–2 minutes. ClearFrame tries to create a restore point before updating. Buttons open the official motherboard and graphics card manufacturer websites. Some updates may require a restart.
- **Games (optional):** Off by default. Click **Turn on games** to see supported games on your PC. If a game is missing from the list, add it yourself with **Add game**.
- **Backup and undo:** Every changed value and its previous state is listed. Undo one setting or all changes.
- **Automatic updates:** When a new version is out, ClearFrame asks you first. If you agree, it downloads the update, verifies it and installs it.

## Frequently asked questions

**Is it safe?**
Yes. ClearFrame only changes the Windows settings it clearly shows, and it saves each original value before changing it, so those changes can be reverted. It also tries to create a Windows restore point when possible. Driver updates come from Windows Update and are Microsoft-signed. Settings that are unproven, risky or ineffective were deliberately left out.

**Does it collect or send my data?**
ClearFrame does not send personal data or usage information. It connects to the internet in two cases:
- **Update check:** It reads the latest version number from GitHub and sends nothing about you. You can turn this off on the **About** page; while it is off, ClearFrame never connects to GitHub.
- **Drivers page:** It uses Windows' own **Windows Update** service to search for and install drivers. That connects to Microsoft. The manufacturer buttons only open a page in your browser.

If you never use the Drivers page, ClearFrame only connects to GitHub.

**How do I undo the changes?**
- To undo one setting, turn its switch off and click **"Apply changes"**.
- To undo everything, go to the **Backup and undo** page and click **"Undo all"**.
- As a last resort, you can use Windows **System Restore**.
- **Driver updates** are not listed under "Undo all". To roll back a driver, open Device Manager, go to the device's properties and choose "Roll Back Driver", or use System Restore to return to an earlier point.

**How do I uninstall it?**
We recommend undoing the changes first from the **Backup and undo** page. Then go to **Settings → Apps → ClearFrame → Uninstall**.

**What language is the app in?**
The app's interface is currently in Turkish. An English interface is planned, and contributions are welcome.

**Which computers does it work on?**
Windows 10 or Windows 11. It needs Windows PowerShell 5.1, which comes built into Windows.

## Deliberately left out

Some settings that are widely shared online are either ineffective or risky, so we **deliberately** did not include them: stopping system services, network and timer registry tweaks, disabling Memory Integrity or Defender, "RAM cleaners", and disabling telemetry. The reasons are explained on the app's **About** page.

## License

Released under the [MIT](LICENSE) license. The software is provided "as is"; you are responsible for how you use it.

---

<details>
<summary><b>Technical details: file verification, building from source and contributing</b></summary>

### Verify the file (SHA256)

Compare the hash of the file you downloaded with the value listed in the release notes:

```powershell
Get-FileHash .\ClearFrame-*.msi -Algorithm SHA256
```

The release notes list the expected hash for each file.

### Run without installing

From an elevated PowerShell window:

```powershell
powershell -ExecutionPolicy Bypass -File ".\ClearFrame.ps1"
```

### Build from source

The installer is built with [WiX Toolset](https://wixtoolset.org/) v5. The sources are in the [`installer/`](installer/) folder, and `installer/build.ps1` produces the MSI.

### File locations

- Backup and log files: `%LOCALAPPDATA%\ClearFrame\`
- Installed application: `%LOCALAPPDATA%\Programs\ClearFrame\`

### Contributing

Contributions are welcome. One rule: a new tweak is only accepted if it has a measurable effect or a reliable source.

</details>
