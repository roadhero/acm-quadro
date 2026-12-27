# Changelog

## 0.2.1 - 2026-12-27

The app can be opened on a QUADRO from its own window, without a terminal, and the notice before the first write is asked for each QUADRO. Lighting is still not confirmed: no lighting setting has been written to an LED strip, and every lighting setting is marked "Not yet confirmed". "Open on Hardware…" and "Open Read-Only…" were built and tried on the simulated demo device. This release is source only: build the app with the steps in the README.

Added:

- "Open on Hardware…" and "Open Read-Only…" beside the demo banner, and in the empty window, of the bundled app on the demo device. Each asks first, then opens the app again on real hardware and closes the demo window once it has opened; changes made on the demo device are not carried over. If the app does not open, the demo window stays and says so. The flags on the command line work as before.
- The Help menu has one item, "ACM Help", which opens this repository's README in the browser.

Changed:

- The first session of the app on a QUADRO no longer has to be read-only: the notice before the first write to it is the gate.
- The notice before the first write is asked once for each QUADRO, and again when that QUADRO runs a firmware it was not accepted on. Until now it was asked once for a firmware version, whichever QUADRO. The notice before the first write that changes the lighting follows the same rule. After the update each QUADRO is asked once more. Version 0.2.0 does not read the new record of this (`first-write-notice.json`): started again after this version, it shows the notice again, once in each run, and leaves the record as it is; 0.1.2 and earlier replace it with their own.
- A number field takes a number with one leading plus: "+5" is entered as 5.
- While a zone is dragged whole, its caption names an end only where the zone cannot go farther, and a zone that covers the whole strip shows its count.
- "may stop" on the fan-power axis is one line, clear of the degrees under the plot.
- The strip preview draws no frames while its window is in the Dock or covered whole.

Fixed:

- A line in a page's row that answers a button of an alert about another device leads with that device's name.
- One reconnection is asked about once, also when a read fails and is answered again in between.
- The review of "Restore Backup…" after a restore that did not finish and whose settings were edited since says that the restore is abandoned, as well as that the changes are kept. It no longer says "Unwritten changes are kept." where it lists no change.
- A file of the same QUADRO and second as a backup in the list, with another firmware number, other settings or other names, was refused as "Not imported again: this backup is already in the list.", and the old backup was selected as if it were the file. It is now refused as what it is, "Not imported: another backup of this QUADRO from the same second is in the list.", and the selection stays where it was.

Known limits:

- Lighting has not been tested on an LED strip. Every lighting setting is marked "Not yet confirmed".
- Tested on hardware remains what the README lists; nothing new was written on hardware for this version.

## 0.2.0 - 2026-12-15

Lighting for the LED strip of a QUADRO that runs on its own. It has been tried on the simulated demo device only: no lighting setting has been written to an LED strip, and every lighting setting is marked "Not yet confirmed". This release is source only: build the app with the steps in the README.

Added:

- A Lighting page, between Sensors and Device: the strip's switch and brightness, eight zones with their LED ranges, the 19 effects that need no computer with their settings and colours, effects that follow one of the device's sensors, and a preview that imitates the strip. The sidebar says "Off", "No zones" or how many zones are in use.
- A Lighting menu: Play Preview (⌥⌘P), Next Zone (⌘]), Previous Zone (⌘[), Move Zone Up (⌥⌘↑), Move Zone Down (⌥⌘↓), Set Up Zone, Remove Zone, and the lighting presets.
- Lighting presets, with "Factory lighting" built in. A preset is the whole lighting and the eight zone names.
- Lighting changes are written by "Write to Device…" together with the fan settings, after the same review. Nothing reaches the strip while a control is moved.
- The review lists lighting changes by zone and counts them as a person does: a changed effect, a run of LEDs, a colour, a colour list and a sensor's curve are one row each. A colour is shown with its swatch, and a changed effect opens to the settings the new effect starts with.
- Before the first write or restore that changes the lighting the notice is shown once more, with a line about the lighting. After such a write the app says that it cannot see the LEDs, and after a save that was not confirmed that the lights may still show the settings from before.
- The demo device has a lighting of four zones on a strip of 60 LEDs.
- A lighting preset file or a strip-lengths file that cannot be read is said on the Device page.
- A stored effect or source the app has no name for is said on the page and kept as it is.
- What is done to a zone and a lighting preset applied are said once to assistive technology. While a zone or one of its handles is dragged, a caption under its bar says its LEDs and their count; with Differentiate Without Colour a bar carries its zone's number.
- The three sliders of the colour popover are tracks that show their colours and take a drag and the arrow keys.
- `--check-demo` also runs a write that changes the lighting with its restore, a write of the names and a write that has to be refused.

Changed:

- The Device page is on ⌘7. ⌘6 is now Lighting.
- A curve point moved on the chart stops at the last temperature its field takes.
- The review of "Restore Backup…" says what going back does with the draft: that unwritten changes are kept, how many will be discarded, or that the restore that was not finished is abandoned.
- In the preview an unlit LED has a dashed outline, and a lit LED whose colour is close to the card's is outlined.
- In the review a colour stands as swatch then hex on one line, and the count of a colour list, of steps or of parts has a row of its own.
- A value the app only carries is shown in the review as "value 217".

Fixed:

- A draft that took up the settings of another unit's backup, without the question about another unit being answered, is not written after an edit: the app asks first.
- The review of a draft is held while the device's readings have stopped.
- A number typed into "LEDs on the strip" is entered before the page is left or the app quits.
- The question before deleting the backup of a restore that was not finished says that the restore can then be finished only until the app quits, or, where nothing can be sent, that it cannot be finished.
- A row of the Zones card fits its column, a zone's handle is offered only at an end that lies on the strip, and a step's row says its name once.
- `quadro-bench ladder strip` and `ladder chart` send nothing to a device that changed between their two reads.

Known limits:

- Lighting has not been tested on an LED strip, and the layout of its settings is not confirmed.
- Which of two zones shows where they overlap is not known. The app says the upper one should, and marks it.
- The app cannot see the LEDs. After a write that changes the lighting, look at the strip.
- An effect that needs a computer to feed it is named and kept as it is. It is not offered.
- No download: the app is built from source and is ad-hoc signed.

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
