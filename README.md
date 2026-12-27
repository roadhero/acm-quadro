# ACM

> **Unofficial.** ACM is not affiliated with, endorsed by or supported by Aqua Computer GmbH & Co. KG. It writes settings to hardware, and a wrong setting can stop a fan. Early software, provided as is; use it at your own risk. See [Disclaimer](#disclaimer).

ACM is an unofficial macOS configurator for the Aqua Computer QUADRO fan controller. It edits fan curves and settings, writes them to the device, saves them and reads them back, so that the QUADRO runs on its own from a temperature sensor, with no computer attached. "ACM" is the app's name; the repository is `acm-quadro` and the Swift package in it is `QuadroKit`.

## Status

- Version 0.2.1. Early software; see [`CHANGELOG.md`](./CHANGELOG.md).
- Tested on hardware, on one unit with firmware 1034: reading; writing and writing back a setting; persistence across a power cycle; restore; and, with a fan and a temperature sensor connected, writing a fan's mode, its curve and names, after which the fan followed the sensor through the written curve.
- Not yet shown: every other setting, any other unit, any other firmware.
- Lighting for the LED strip of a QUADRO that runs on its own is new in 0.2.0. It has been tried on the simulated demo device only. The layout of the lighting settings is not confirmed, no lighting setting has been written to an LED strip, every lighting setting is marked "Not yet confirmed", and after a write that changes the lighting the app says that it cannot see the LEDs. The Lighting page is on ⌘6; the Device page moved from ⌘6 to ⌘7.
- With no flags the app runs on a simulated demo device and touches no hardware.
- This release is source only. Build it with the steps below. The test suite is not part of this source release.

Two words are kept apart here and in the app. A setting's layout is confirmed when reading the device showed where the setting is stored and how its value is scaled. A setting's behaviour is shown when it was written and the device did what was expected. The list above is about behaviour: a confirmed layout does not say that writing the setting has been tested.

## Requirements

- macOS 26 on a Mac with Apple silicon.
- Xcode 26.6 or later. There is no Xcode project: the app is a Swift package, built with `swift`.
- No dependencies beyond the system's own frameworks.

Choose the Xcode by exporting `DEVELOPER_DIR`:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

## Build and run the demo

```bash
Scripts/bundle.sh                                # builds in release and writes .build/ACM.app, ad-hoc signed
.build/ACM.app/Contents/MacOS/ACM --check-demo   # no window: writes and restores on the demo device, see below
open -n .build/ACM.app                           # the app on the demo device
```

The demo device is a simulated QUADRO. Writes to it go through the same code as writes to hardware, and nothing is sent to a real device. The window says so in a banner.

`--check-demo` runs, on that simulated device, a write and its restore, a write with a fault that the read-back has to find, a write that changes the lighting and its restore, a write of the names, and a write that has to be refused. It prints each step and ends with the first that fails.

## Real hardware

```bash
open -n .build/ACM.app --args --hardware-read-only    # reads devices, sends nothing
open -n .build/ACM.app --args --hardware              # reads and writes
```

Give the flag alone. With `--hardware-read-only` the app reads the device and shows what it holds, and every command that writes or restores is disabled: a way to look at a unit before writing to it.

Without a terminal: open the app, which starts on the simulated demo device, and choose "Open on Hardware…" or "Open Read-Only…" beside the demo banner. The app asks first, then opens again on the connected QUADRO and closes the demo window. Changes made on the demo device are not carried over. If the app does not open there, the demo window stays and says so: another program may be using the device.

Before a write, with `--hardware`, the app:

- reads the device and validates what it read: length, report ID and checksum;
- stores a backup of the settings and the names. Without a stored backup nothing is sent;
- shows a review of every change, with a warning for a setting that can stop a fan or keep it from running;
- before the first write to each unit, and again when that unit runs a firmware it was not accepted on, shows a notice that has to be accepted. Before the first write or restore that changes the lighting it shows the notice once more, with a line about the lighting.

After a write it reads the device back and compares. When a write fails it says what a fresh read of the device shows and offers to restore the backup. Any backup can be restored from the Device page.

The app does not know what is connected to a channel. It warns, and it still writes. Check what is connected before you write, and read the review.

### Where the app keeps its files

| Launch                               | Folder                                   |
| ------------------------------------ | ---------------------------------------- |
| `--hardware`, `--hardware-read-only` | `~/Library/Application Support/ACM`      |
| Demo device                          | `~/Library/Application Support/ACM Demo` |

In that folder, `Backups/<serial>/<stamp>/` holds one backup of a device: `config.bin`, `names.bin` and `info.json`. `LightPresets/` holds the lighting presets, one file each, apart from the fan presets in `Presets/`; `strip-lengths.json` holds how many LEDs the strip of each device is said to have, which the app uses for its preview only. On real hardware, `Logs/<launch>/<serial>/` holds every exchange with a device: a numbered `.bin` file each, and one line each in `log.txt`.

Going back to an older version is not supported. The app's own record of an unfinished write or restore (`pending.json` in that folder) is not interchangeable between versions: once 0.1.2 has written it, 0.1.1 does not read it. A newer version reads what an older one wrote: 0.2.1 and 0.2.0 read what 0.1.2 wrote. The record of the notice before the first write (`first-write-notice.json`) is new in 0.2.1: an older version does not read it and shows the notice again. Backups have the same format in all four versions, and a backup always held the lighting settings.

### Recovery

If the app cannot put a device right, the way to recover it is the vendor's own Windows software. Have a machine with it at hand before the first write.

### The bench tool

The package also builds `quadro-bench`, an engineering tool with fewer safeguards than the app. It is not needed to use the app. `swift run quadro-bench --help` prints what it takes and opens no device; every other command of it talks to a real QUADRO.

## Disclaimer

**Independent project.** ACM is free, open-source software. It is independent of Aqua Computer GmbH & Co. KG and is not affiliated with, endorsed by or supported by that company. Do not ask the vendor for support with ACM.

**No vendor code.** ACM contains no code from the vendor. It cannot update the device's firmware.

**It writes to hardware.** ACM changes settings stored in the device. A wrong setting can stop a fan or keep it from running, and components can then overheat. Read the review of changes before every write.

**What ACM does to limit harm.** Before any write it reads the device, validates it and stores a backup. It shows a review of every change and warns about a setting that can stop a fan. It reads the device back after writing, and it can restore the backup. It has a read-only mode. It runs on a simulated demo device unless it is started with an explicit hardware flag. These steps reduce the risk. They do not remove it.

**What has been tested.** Version 0.2.1 is early software. Tested on hardware, on one unit with firmware 1034: reading; writing and writing back a setting; persistence across a power cycle; restore; and, with a fan and a temperature sensor connected, writing a fan's mode, its curve and names, after which the fan followed the sensor through the written curve. Not yet shown: every other setting, any other unit, any other firmware. Lighting has not been tested on an LED strip. Opening the app on a QUADRO from the demo window is new in 0.2.1 and was tried on the simulated demo device.

**No warranty.** ACM is provided "as is", without warranty of any kind, under the [MIT licence](./LICENSE). You use it at your own risk.

**Your hardware warranty.** Check the vendor's terms.

## Trademarks

"Aqua Computer", "aquasuite" and "QUADRO" are names or trademarks of Aqua Computer GmbH & Co. KG or of their respective owners. They are used here only to say what this software works with. Mac and macOS are trademarks of Apple Inc. Windows is a trademark of the Microsoft group of companies.

## Acknowledgements

ACM builds on what earlier open-source projects had already worked out and published about Aqua Computer devices: the Linux hwmon driver [`aquacomputer_d5next`](https://github.com/aleksamagicka/aquacomputer_d5next-hwmon) (GPL-2.0), [liquidctl](https://github.com/liquidctl/liquidctl), [medevil84/FanControl.AquacomputerDevices](https://github.com/medevil84/FanControl.AquacomputerDevices) (LGPL), [TimSC/quadroctl](https://github.com/TimSC/quadroctl), [detrophy/aqdctl](https://github.com/detrophy/aqdctl), [DanielRamosAcosta/quadro-ctl](https://github.com/DanielRamosAcosta/quadro-ctl), [stefanriegel/aquacontrol](https://github.com/stefanriegel/aquacontrol), [AquasuiteLinux](https://github.com/oreo1298/AquasuiteLinux) and [open-aqua](https://github.com/lamba92/open-aqua). Their published field layouts were the starting point, and the fields ACM writes were confirmed on the author's own device. No code from these projects is included in ACM, and each project remains under its own licence. Thank you to their authors.

## Licence

MIT. See [`LICENSE`](./LICENSE).
