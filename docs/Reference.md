# Vanelet reference

## Build

Build with Xcode, Rust 1.89 or later and an Apple Development identity.
The native interface is in Sources/App, the Rust worker and supervisor in
Sources/Controller and the read-only Rust sampler and IOKit bridge in Sources/Hardware.
The app samples every 250 ms. Routine readings refresh every 500 ms, while safety checks use every sample. Only the UI caches key formats, clearing them after wake or a failed read. Both processes read live values independently. Menu bar temperatures refresh once per second and mode changes appear on the next sample.

```sh
make test release
make install
```

With the app closed, run
`/Applications/Vanelet.app/Contents/MacOS/Vanelet --check-helper`
for an Auto-only connection check. To uninstall, turn off **Open at login** in Vanelet before quitting, then use the same path with
`--remove-helper` before moving the app to Trash.

## Release workflow

The marketing version and build number live in `Resources/Info.plist`.
Run `make bump` for a patch or `make bump PART=minor` or `PART=major`.
Commit the resulting plist and changes, then push main. GitHub Actions
tests the controller and thermal curve, builds on Apple silicon and checks
the mounted DMG. CI uses ad hoc signatures for verification only.

On the signing Mac, run `make publish` with GitHub CLI authenticated.
It waits for the matching GitHub build, rebuilds from the committed
source with a local signing identity, verifies the mounted app and
publishes a versioned GitHub release with a DMG and SHA-256 checksum.
Existing release versions are refused. The README download link
follows the latest release. Verify a download with
`shasum -a 256 -c Vanelet.dmg.sha256` in the folder containing both files.

## Pinned readings

The pin button or Shift-Command-P toggles a translucent live strip on each
display. Click Peak, CPU or GPU to choose what Smart follows. The
highlight shows the saved choice. Changing this setting leaves the current
mode alone. Drag the mode or RPM section to move the strip, or click
either end to show or minimize the main window. Each screen remembers
its position. Hover to reveal modes, the speed slider, the sensor behind
Peak and the unpin button. The strip opens upward near the lower edge.
The power button in the expanded strip or the window quits Vanelet
and requests macOS control. Command-Q does the same. With Run in background enabled,
closing the window keeps the current mode active without a Dock icon.
**Open at login** registers Vanelet with macOS and enables background mode. At login the window and floating monitors stay hidden. A normal launch retains your pin preference.
The menu bar shows Peak in °C. Smart · Auto means Smart is watching while macOS controls both fans. Smart ↻ means Vanelet is cooling. Hold indicates thermal protection. Click the fan for controls, the pin for floating monitors, the gear for settings or the Vanelet name for the full window. Vanelet starts in macOS Auto. If Smart switching was armed, it reconnects to the approved helper after launch or wake and watches fresh readings. The menu bar, window and floating strip show the destination and remaining seconds.

## Controls

Quit other fan controllers first. Choose a preset or move the slider.

- **Auto · macOS** hands both fans back to macOS. Quitting does the same.
- **Smart · Vanelet** follows the selected temperature source. The curve rises
  from 300 RPM above the starting floor at 55°C to the maximum at 80°C.
  Smart starts at a minimum of 4200 RPM from 75°C or 5500 RPM from 80°C.
  A three-sample median and slower cooling filter suppress brief changes.
  A rapidly rising median from 65°C gives the Rust curve up to 3°C of
  headroom. It fades as the temperature levels out and clears on a decline.
  Every half second, demand can rise by 300 RPM, or 500 RPM during a
  rapid rise or from 73°C.
  A median of 80°C requests maximum with the worker limiting live
  increases to 500 RPM per update. It holds until demand stays over 150 RPM below
  the target for eight samples, then falls by up to 80 RPM per sample.
  Increases under 100 RPM are ignored. Thermal protection and Auto
  bypass the curve.
- **Boost** adds 1200 RPM to the starting floor, capped at 7826.
- **Manual** sets one target for both fans. Move the slider to change it
  live. While running, each controller update can increase the target by
  500 RPM or decrease it by 300. Auto and recovery bypass this ramp.
- **6s test** adds 600 RPM for six seconds after manual mode is detected.

The floor is the highest measured speed, target or minimum at startup.
Normal control has no duration limit. Turn on Smart switching in Settings
or the menu bar to arm the cycle from Auto. Auto ↻ means Vanelet is
watching Peak while macOS controls the fans. Plain Auto stays with macOS. Peak controls the handoff even if CPU or GPU
is selected for the speed curve. Settings saves both thresholds in 1°C
steps, with Smart at 55–85°C and Auto at 45–75°C. They stay at least
5°C apart. The delay steppers allow 1–10 seconds for Smart and 5–60
seconds for Auto. Reset restores both temperatures and both delays.
Changing any value restarts the switching timer.

By default, at 70°C or above for two continuous
seconds, Smart takes over. At 60°C or below for 20 continuous seconds,
macOS takes over. Between thresholds the current controller stays active.

At 90°C and above, the worker rejects new overrides. Smart can maintain
an existing maximum only when both targets are 7826 RPM, both measured
speeds are 7044–8200 RPM, sensors are valid and thermal pressure stays
below serious. The worker verifies feedback and a dedicated heartbeat.
It makes no target changes in this state. Otherwise control returns to
macOS. Above the limit, enabling Smart only arms recovery.
After a safety stop the cycle re-arms only after 15 seconds at or below
78°C with acceptable thermal pressure. A repeat trip within two minutes
extends this to 45 seconds. Re-arming still requires the hot threshold
before Smart takes control. Sleep and quit release both fans. Persistent missing readings, another detected fan controller or a lost session stop the current cycle. Auto, Manual and Boost pause switching for this session. Choose Smart to resume immediately. The six-second test returns to macOS and re-arms saved switching. Only switching off the toggle clears the saved choice. Manual and Boost never restart automatically.

The app does not intentionally prevent
idle sleep. The chart shows up to 30 seconds of peak readings. Rotor
animation is illustrative and slows or speeds up with measured RPM.

## Temperature sources

The **Smart** menu saves a choice of Peak, CPU or GPU. Peak uses the
highest eligible reading across 16 monitored keys. The live label identifies
the current leader independently of the chosen source. CPU E and CPU P
are efficiency and performance readings. CPU cores and GPU each show the highest value within their own group.
The asterisk marks inferred labels. [OSHI](https://www.oshi.ooo/xref/oshi/util/platform/mac/SmcUtil.html)
identifies TCMz as the CPU die maximum and TCMb as its average. These
firmware readings can differ from the subset of core sensors Vanelet reads.
The dropdown and expanded monitor explain changes to the requested RPM.
Actual speeds can lag behind that target.
The exact physical sensor locations are undocumented. The grouping uses
[this M4 sensor map](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift)
and readings observed on this Mac.

The controller excludes idle performance readings at 40°C or below 10°C
and ignores missing optional performance keys. Missing required data immediately stops the override.
A brief UI sampling failure while switching can recover after a safety
hold. Two seconds of missing readings stop the session without changing the saved preference. Before smoothing, Smart limits the difference between its
input and the hottest reading to 8°C. From 72°C to 80°C the gap narrows to zero. Peak takes priority from 80°C. These are app settings, not Apple
limits. The controller only accepts Mac16,8 and its observed fan limits.
The UI also checks
macOS thermal pressure, competing Macs Fan Control and sleep notifications.
This cannot guarantee recovery under a system crash, simultaneous loss
of both helper processes, sleep before cleanup or firmware failure.
If recovery cannot be confirmed, stop heavy workloads and restart the Mac.

## Independent read-only probe

No administrator privileges required.

```sh
make probe
./build/vanelet sensors
smartctl -A /dev/disk0   # optional, internal SSD on this Mac
```

## Interpreting a snapshot

The probe reads the private AppleSMC interface through IOKit. It requests key
metadata (9), bytes (5) and key names by index (8). It has no write command.
Unsupported values appear as nan. The ABI may change with macOS or hardware.

| Key | Meaning |
| --- | --- |
| FNum | Fan count |
| F0Ac, F1Ac | Measured RPM |
| F0Tg, F1Tg | Target RPM, which may differ from measured speed while ramping |
| F0Mn, F1Mn and F0Mx, F1Mx | Reported limits, 2317 to 7826 RPM on this machine |
| F0Md, F1Md | Modes 0 and 3 indicate macOS control when Ftst is clear. Mode 1 is forced |
| Ftst | Shared test flag, observed at 0 in automatic mode |

The sensor scan lists candidate T keys with numeric readings between 0 and
130. Names, units and locations need model-specific validation. Several Tp
keys returned 40.0 simultaneously. Idle clusters can give fixed readings.
Check changes under normal workloads and sleep/wake before choosing inputs.
SMART supplies separate drive telemetry and has no fan control role.

## Controller design

[Stats' SMC code](https://github.com/exelban/stats/blob/master/SMC/smc.swift)
uses per-fan mode and target keys. [M4 reports](https://github.com/exelban/stats/issues/2928)
describe a shared Ftst override that can affect both fans. The worker
checks hardware readback and restores both modes and the shared flag on exit.
It listens for system power notifications and defers acknowledging a sleep
request until after recovery. The window independently requests Auto on
sleep and wake.
The UI serves RPM requests over a local socket with peer checks. A missed
reply triggers recovery after two seconds. A separate supervisor holds an
exclusive lock, monitors worker pulses and attempts recovery independently
if the worker crashes or stalls. The signed on-demand service authenticates the
app and checks the console user. The app verifies the service before
accepting the socket. The supervisor stages its embedded signed worker
in a root-only executable file for the session, removes it on exit and
waits up to 30 seconds for another connection before exiting.

[Macs Fan Control features](https://crystalidea.com/macs-fan-control) and
[release notes on sensor behavior](https://crystalidea.com/macs-fan-control/release-notes).

## Local verification

On Mac16,8 with macOS 27.0.1, the independent probe verified the following
during development.

- The six-second test reached 3107 RPM and returned to automatic control.
- On a real sleep request while running at 4100 RPM, both mode keys and
  Ftst read zero within one second. The power log showed display off/on
  but did not confirm deep sleep. Smart worked afterwards without a prompt.
- Force-killing the UI with both targets at 5930 RPM restored Auto in
  approximately 0.7 seconds. Both helper processes exited.
- After adding the live ramp, both targets moved from 3704 to 5300 to
  3500 RPM in steps. Auto returned them to 2317 and 2502 RPM.

Run `make test` for Smart spike, load and cooldown checks and simulated disconnect, sleep, write failure, range,
ramp, recovery and extended-session checks. The extended test exercises
14,400 controller iterations without wall-clock delays. Extended hardware
operation and deep sleep remain unverified.
