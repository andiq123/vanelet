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
3. Choose **Smart** for gradual cooling. Click **Peak** for the hottest chip, CPU or GPU sensor, or select **CPU** or **GPU** directly.

**Auto** gives control to macOS. **Boost** adds 1,200 RPM. **Manual** sets one speed for both fans.

Pin the monitor, drag it into place and hover to reveal controls. Click either end to show or minimize the window.

At 90°C, Vanelet returns control to macOS. Smart resumes after cooling. Select Auto to cancel.

> Experimental, development-signed and unnotarized. Gatekeeper may block the download. [Build from source](docs/Reference.md#build).
