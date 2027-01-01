# Vanelet

See what’s heating up your Mac and adjust both fans from a floating monitor. Built for **MacBook Pro with M4 Pro (Mac16,8)**.

[**Download Vanelet.dmg**](https://github.com/andiq123/vanelet/releases/latest/download/Vanelet.dmg) · [Releases](https://github.com/andiq123/vanelet/releases) · [Technical guide](docs/Reference.md)

<p align="center">
  <img src="docs/monitor.png" width="346" alt="Floating monitor showing peak chip, CPU and GPU temperatures and both fan speeds"><br><br>
  <img src="docs/vanelet.png" width="420" alt="Vanelet in Smart mode with a 30-second temperature chart and live fan speeds">
</p>

## Get started

1. Open the DMG and drag **Vanelet** into **Applications**. Launch it there.
2. To control fans, quit other fan utilities and click **Enable**. Allow Vanelet in **System Settings → General → Login Items & Extensions**.
3. Choose **Smart** for gradual cooling. Choose **Peak** for the hottest current reading, or follow **CPU cores** or **GPU**. Click ⓘ in the menu bar dropdown to identify the peak sensor.

**Auto** gives control to macOS. **Boost** adds 1,200 RPM. **Manual** sets one speed for both fans.

Enable **Settings → Open at login** for a quiet menu bar start with your saved Smart switching preference. **Run in background** keeps Vanelet active when you close the window. The menu bar shows Peak and the current mode. Click it to choose a sensor, switch modes, adjust both fans or open settings. Drag the monitor to move it and hover for controls.

Turn on **Settings → Smart switching** to start watching Peak. Adjust each temperature and delay, or choose **Reset** to restore these defaults.

- **Peak ≥70°C for 2s → Smart ↻** ramps up cooling.
- **Peak ≤60°C for 20s → Auto ↻** returns control to macOS and watches for heat.

Smart switching stays enabled through updates, relaunches and sleep. **Auto**, **Manual** and **Boost** pause switching until you select **Smart**, reopen the app after quitting or wake the Mac. Turn off **Smart switching** to keep it off.

The countdown shows the next mode. Smart responds faster to sustained rises and eases off gradually after cooling. At a sustained 80°C, active Smart requests maximum cooling. At 90°C or above, only verified maximum cooling can continue. All other cases return to macOS.

> Experimental, development-signed and unnotarized. Gatekeeper may block the download. [Build from source](docs/Reference.md#build).
