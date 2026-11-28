# Changelog

## 0.1.1 - 2026-11-27

First public release. It is source only: build the app with the steps in the README.

What the app does:

- Shows the four fans and the four temperature sensors of a QUADRO with what the device reports: fan power, speed, voltage, current, and the sensors' readings.
- Edits a fan's mode (power preset, target temperature, curve, or following another fan), its 16-point curve in a chart and a table, with an auto setup that fills the curve, and its setup: minimum and maximum power, hold minimum power, start boost and fallback power.
- Edits the names of fans and sensors and the sensors' offsets.
- Keeps every edit in a draft, with undo and redo, and sends nothing until a write is confirmed in a review that lists every change.
- Warns about a setting that can stop a fan or keep it from running, and refuses a write that breaks a rule of the device's settings.
- Writes the settings and the names, saves them to the device's permanent memory, and reads them back after each step.
- Stores a backup before every write, lists the backups of a device and restores one. It imports a backup folder of its own, a settings export of the vendor's Windows software, and a settings-only file.
- Says what the device holds when a write fails, and offers to restore the backup. A restore that was begun is taken up again after a relaunch.
- Stores fan presets and a label for each device.
- Shows a notice that has to be accepted before the first write to real hardware.
- Runs read-only on real hardware with `--hardware-read-only`, and on a simulated demo device when no flag is given.

Known limits:

- Tested on one unit with firmware 1034. The README's Disclaimer says what was tested and what was not.
- Fields marked "Not yet confirmed" in the app are ones whose layout is not yet confirmed. A confirmed layout says where a setting is stored and how it is scaled; it does not say that writing the setting has been tested. The README says which is which.
- There is no download. A build made from this source is ad-hoc signed.
