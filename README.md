# Quest2-AutoMonitor

An event-driven Windows PowerShell utility that automatically makes the Virtual Desktop virtual monitor the only active display when connecting a Meta Quest 2.

This was tested on a Windows 11 laptop with a Quest 2 and Virtual Desktop using a USB connection.

## Features

- Detects device changes through Windows WMI notifications, with no periodic polling while idle.
- Identifies the virtual monitor by its `LNX0000` PnP ID and `Linux FHD` display name.
- Attempts to set the virtual monitor to 2560 × 1440 at 120 Hz.
- Uses a staged resolution change and a GDI fallback if Windows initially selects a lower resolution.
- Keeps the working virtual-only display active if the exact resolution cannot be set.
- Leaves the normal display configuration restoration to Virtual Desktop on disconnect.
- Starts automatically at Windows sign-in, including on battery power.
- Uses a locally compiled windowless launcher so an empty terminal does not appear at sign-in.

## Requirements

- Windows 11 with Windows PowerShell 5.1 and the Windows Task Scheduler.
- Meta Quest 2 with the Virtual Desktop headset application and Virtual Desktop Streamer for Windows.
- Virtual Desktop's virtual monitor enabled. The script does not configure the headset, its USB connection, or Virtual Desktop itself.

Other headsets, monitor IDs and Windows versions have not been tested.

## Installation

Download [Quest2-AutoMonitor.ps1](Quest2-AutoMonitor.ps1), disconnect Virtual Desktop, and open PowerShell in the folder containing the downloaded file:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Quest2-AutoMonitor.ps1"
```

The execution policy parameter applies only to the launched PowerShell process. Review the script before running it.

The installer copies the script into your local application data folder, compiles a small launcher using the built-in .NET compiler, and registers the `Quest2-VirtualDesktop-AutoMonitor` scheduled task for your interactive user. It does not install third-party dependencies or drivers. Run the same command with the latest script to update an existing installation.

After installation, connect to Virtual Desktop. The display switch can take a few seconds.

## Optional immediate session close

Disconnect Virtual Desktop. Run the downloaded v5 file from Windows PowerShell:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Quest2-AutoMonitor.ps1" -CloseSessionApps
```

This opt-in replaces the v4 game filter. Reinstall without the switch to disable it. Installation starts the scheduled task.

**Save your work first. Even a brief loss of the virtual display triggers close requests.** While connected the script checks the active display paths about every 100 ms. When the virtual path disappears and another display is active, it immediately queues the Windows Close command (WM_SYSCOMMAND / SC_CLOSE) to visible application windows in this Windows session whose processes started between virtual display detection and detected loss. There is no grace period or game classification. This includes newly launched non-game apps. Windows from processes already running when detection began, tool windows, hidden services and shell/streaming components are excluded. A new tab or window in an existing process can stay open.

A manual switch counts. Disconnecting USB while Wi-Fi keeps the virtual monitor active does not. Detection happens after Windows changes display paths, so the script cannot guarantee protection from a game freezing during the switch. Apps may show a prompt, ignore the request, or exit without saving. Elevated apps can reject requests. No game or application is force-killed.

Test with a disposable window opened before connecting and a different application started after connecting. On disconnect only the latter should get a close request. Check monitor.log for the number of queued requests and failures.

## Status and troubleshooting

Check the log:

```powershell
Get-Content "$env:LOCALAPPDATA\Quest2-VirtualDesktop-AutoMonitor\monitor.log" -Tail 30
```

A successful switch is reported as an applied configuration with `active paths=1`. If the driver cannot provide the requested resolution, the script logs a warning while retaining virtual-only mode when possible.

Check the scheduled task and recent log with:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Quest2-VirtualDesktop-AutoMonitor\Quest2-AutoMonitor.ps1" -Mode Status
```

If you lose the display, exit Virtual Desktop or disconnect the headset. Windows' **Win + P** display mode selector can also be used to recover the laptop display if needed.

## Uninstallation

Disconnect Virtual Desktop, then run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Quest2-VirtualDesktop-AutoMonitor\Quest2-AutoMonitor.ps1" -Mode Uninstall
```

This removes the scheduled task and the files created by the installer.

## Notes

The target display ID, display name, resolution and refresh rate are currently fixed in the script. Your Virtual Desktop version and PC configuration may require different values.

This is an independent utility, not an official product of Meta or Virtual Desktop. No license file is included.
