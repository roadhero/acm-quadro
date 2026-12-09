# Changelog

## 0.1.2 - 2026-12-09

The window says more of what the app knows, and a page keeps still while its device is read. This release is source only: build the app with the steps in the README.

Added:

- The sensor that drives a fan has a row of its own, directly under the mode picker, in Curve mode and in Target temperature mode. A problem with the source is said under that row. The window first opens a little taller, at 1180 × 840, so that the whole curve card is still in view.
- "Restore Backup…" after a relaunch. When the save of a write was not confirmed and the app was quit, the app still knows which backup it took before that write and offers to put it back, through the same review as any restore. If that backup is gone, it says so.
- While a device is read again, the header says "Reading the QUADRO again…", and Write waits for the read.
- Write waits for readings. When the device's readings have stopped arriving, Write is disabled and says since when; the page says the same. Finishing a failed write or a restore is never held.
- A banner when more than one connected device gives the same serial, a way on from the page of a device that cannot be read, and a line after a settings-only file is imported that says whose serial and firmware the backup was given.
- With Differentiate Without Colour, an invalid cell of the curve table carries a mark as well as its colour.

Changed:

- A device that is read again keeps its page: the same scroll position, keyboard focus and unwritten edits.
- A device that is unplugged and plugged in again is taken as a new connection, and the alert about a device that was reconnected also comes when the first read after it failed.
- The app's messages were gone through again: one sentence for one state, the reconnect advice once in an alert, and a shorter alert for a write that was cancelled between its two parts.
- A number and its unit are no longer parted by a line break. A no-break space pasted into a name is taken as a space.
- A device label is at most 64 characters. A label that was refused and is still in its field holds "Remove from Sidebar", which says why.
- "Show" leads to the row of the source, and with keyboard navigation on it gives the keyboard only to a control that takes it.
- Finishing a restore of another device's backup always needs the answer to the question about another device.
- The bench tool says an interruption, an unconfirmed set and an unplug as what they are.

Fixed:

- The page reset and blinked whenever the device was read, and lost its scroll position, the keyboard focus and what was being typed.
- After a quick unplug and replug the app could stay on the connection of the device that had gone.
- A device that came back with a first read that failed never got the alert about the reconnection.

Known limits:

- Tested on hardware as 0.1.1 was: one unit with firmware 1034. What is new in 0.1.2 was tested on the simulated demo device.
- Right after a device connects, Write is disabled until its first readings have arrived.
- Going back to 0.1.1 is not supported: the app's record of an unfinished write or restore, once 0.1.2 has written it, is not read by 0.1.1. Backups have the same format in both versions.
- There is no download. A build made from this source is ad-hoc signed.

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
