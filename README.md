<img src="docs/icon.png" width="128" align="right" alt="">

# Bambu Controller

A native macOS menu bar app for Bambu Lab printers (built and tested on an A1 mini), aimed at people who swap
spools by hand.

Without an AMS, multi-colour prints mean pausing and swapping spools yourself, and with several PTFE tubes it is
easy to forget which spool is in the feeder and which one goes in next. Bambu Controller keeps that in the menu
bar: the loaded spool, the next planned pause, and at each pause the spool to insert.

![Menu bar](docs/menu-bar.png)

## Features

- **Menu bar capsule**: the loaded spool's colour, nozzle and bed temperature, layer, next pause and time left,
  filled as a progress bar in the colour of the loaded spool.
- **Pause steps**: the app downloads the running job's .3mf from the printer (FTPS), reads its pauses and
  filament switches, and shows which spool to insert at each one.
- **Glass island**: every status change (started, paused, resumed, finished, failed) and every printer error
  grows out of the menu bar icon and stays until you close it or open the app. Error texts come from Bambu's public HMS table.
- **Spools**: list your spools (name, colour, type) in Settings, any number of PTFE tubes. With an AMS the trays
  and the active tray are read from the printer automatically.
- **Control panel**: temperatures, part fan, speed, lamp, XY/Z jog, home, extrude/retract, external spool
  load/unload, pause/resume/stop.

| Paused, spool to insert | Island | AMS |
| --- | --- | --- |
| ![Popover](docs/popover-paused.png) | ![Island](docs/island.png) | ![AMS](docs/popover-ams.png) |

## Printer modes

- **Status and lamp** work in every mode, including cloud mode.
- **All other controls** need LAN-only mode plus Developer Mode on the printer (firmware 01.05+ rejects
  unsigned commands otherwise). That turns off Bambu Handy and cloud printing. The app reads the mode
  from the printer and greys the controls out when they would be rejected.
- Movement (jog, home, extrude, load/unload) is blocked while a print runs. Stop, Home, Load and Unload
  ask for a second tap.

## Setup

1. Build: `scripts/bundle.sh` builds the release binary, wraps it in `build/BambuController.app` (ad-hoc
   signed) and installs it to `~/Applications`. Needs Xcode 16+ and macOS 14+.
2. Enter the printer IP, serial number and access code in Settings (shown on the printer
   screen). They are stored in the macOS Keychain, never in a file.
3. Add your spools under Settings > Spools.

Tests: `swift test`. The icon is drawn in code: `swift scripts/icon.swift docs/icon.png`, then `iconutil` into `Resources/AppIcon.icns`.

## Spool registry

Spools live in `~/Library/Application Support/BambuController/spools.json`:

```json
{"spools": [{"name": "Black PLA", "color": "000000", "type": "PLA"}],
 "jobs": {"job-name": ["000000", "FFFFFF"]}}
```

`jobs` lets an external tool give a job's colour order (the starting colour, then one entry per pause) when the
sliced file has only pauses and no filament switches. Otherwise the app reads the switches from the .3mf.

## Privacy

The app talks only to your printer on the local network (MQTT on 8883, FTPS on 990, both TLS against Bambu's CA)
and, once a week, to Bambu's public error-text table, sending only the 3-character model prefix of the serial.

## License

MIT. Not affiliated with Bambu Lab.
