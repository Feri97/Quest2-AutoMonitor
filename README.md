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

## Optional game close on disconnect

Disconnect Virtual Desktop first. To enable this feature, install with:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Quest2-AutoMonitor.ps1" -CloseGameOnDisconnect
```

Reinstall without the switch to disable game closing. Installation starts the scheduled task.

While the virtual monitor is active, the worker samples the foreground window once per second. It considers only a fullscreen main window on the sole virtual display and requires a matching executable path in Windows GameConfigStore. This is a heuristic. Unregistered or windowed games can be missed, and Windows can classify other applications as games.

If the virtual display disappears for ten seconds, the worker checks the same process, start time, executable and window before requesting a normal close once. A detected reconnect cancels the request. Switching away manually also counts. USB removal alone does nothing if Wi-Fi keeps the virtual display active. Games may prompt, ignore the request or quit without saving. Test from a game menu first. The worker never force-kills a game.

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
