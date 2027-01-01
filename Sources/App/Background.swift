import Combine
import SwiftUI

// The controller heartbeat and power observers must outlive the window.
@MainActor final class Delegate: NSObject, NSApplicationDelegate, ObservableObject, NSMenuDelegate {
  let fans = Fans()
  let monitors = Monitors()
  private var subscriptions = Set<AnyCancellable>()
  private var item: NSStatusItem?
  @Published var background = UserDefaults.standard.bool(forKey: "runInBackground") {
    didSet {
      UserDefaults.standard.set(background, forKey: "runInBackground")
      updatePolicy()
    }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    if let icon = NSImage(named: "Vanelet") { NSApp.applicationIconImage = icon }
    fans.tick()
    Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
      .sink { [weak self] _ in
        self?.fans.tick()
        self?.updateStatus()
      }.store(in: &subscriptions)
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
      NSWorkspace.shared.notificationCenter.publisher(for: name).receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.fans.systemSleep() }.store(in: &subscriptions)
    }
    updatePolicy()
    monitors.refresh(fans)
  }

  func applicationDidChangeScreenParameters(_ notification: Notification) {
    monitors.refresh(fans)
  }

  func applicationWillTerminate(_ notification: Notification) { fans.closeSession() }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !background }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    monitors.showControls()
    return false
  }

  private func updatePolicy() {
    if background {
      if item == nil {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "fanblades", accessibilityDescription: "Vanelet")
        status.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        item = status
        updateStatus()
      }
      NSApp.setActivationPolicy(.accessory)
    } else {
      NSApp.setActivationPolicy(.regular)
      if let item { NSStatusBar.system.removeStatusItem(item) }
      item = nil
    }
  }

  private func updateStatus() {
    guard let button = item?.button else { return }
    let title = " " + fans.menuTitle
    if button.title != title { button.title = title }
    let detail = fans.cooling ? fans.recoveryLabel : fans.hint
    let tip = "Vanelet · " + detail
    if button.toolTip != tip { button.toolTip = tip }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func add(_ title: String, _ action: Selector?, key: String = "") {
      let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
      entry.target = self
    }
    let peak = fans.temperature > 0 ? " · \(fans.temperature)°C" : ""
    add(fans.status + peak, nil)
    if fans.standby { add(fans.hint, nil) }
    menu.addItem(.separator())
    add("Open Vanelet", #selector(openApp))
    add(monitors.pinned ? "Hide Monitors" : "Show Monitors", #selector(toggleMonitors))
    if fans.selectedMode == .smart {
      add("Smart switching", #selector(toggleSwitching))
      menu.items.last?.state = fans.smartSwitching ? .on : .off
    }
    if fans.selectedMode != .auto {
      add(fans.standby ? "Stay in Auto" : "Return to macOS Auto", #selector(stop))
    }
    menu.addItem(.separator())
    add("Quit Vanelet", #selector(quit), key: "q")
  }

  @objc private func openApp() { monitors.showControls() }
  @objc private func toggleMonitors() { monitors.toggle() }
  @objc private func toggleSwitching() { fans.smartSwitching.toggle() }
  @objc private func stop() { fans.select(.auto) }
  @objc private func quit() { fans.quit() }
}

struct BackgroundSettings: View {
  @ObservedObject var app: Delegate
  @ObservedObject var monitors: Monitors
  @ObservedObject var fans: Fans
  @State private var showing = false

  private func setting(_ label: String, _ value: Binding<Bool>) -> some View {
    Toggle(isOn: value) {
      Text(label).frame(maxWidth: .infinity, alignment: .leading)
    }.toggleStyle(.switch).tint(.teal)
  }

  var body: some View {
    Button { showing.toggle() } label: { Image(systemName: "gearshape") }
      .buttonStyle(.borderless)
      .keyboardShortcut(",", modifiers: .command)
      .accessibilityLabel("Settings").help("Settings")
      .popover(isPresented: $showing) {
        VStack(alignment: .leading, spacing: 10) {
          setting("Run in background", $app.background)
          Text("Close → menu bar · No Dock icon").font(.caption).foregroundStyle(.secondary)
          setting("Floating monitors", Binding(
            get: { monitors.pinned }, set: { _ in monitors.toggle() }
          ))
          Divider()
          setting("Smart switching", $fans.smartSwitching)
          ThresholdSlider(hot: true, thresholds: $fans.thresholds)
          ThresholdSlider(hot: false, thresholds: $fans.thresholds)
          HStack {
            Text("90°C cutoff → macOS").foregroundStyle(.secondary)
            Spacer()
            Button { fans.thresholds = SwitchTemperatures() } label: {
              Label("Reset", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.borderless)
            .disabled(fans.thresholds == SwitchTemperatures())
            .help("Reset switching temperatures to 70°C and 60°C")
            .accessibilityLabel("Reset switching temperatures")
          }.font(.caption)
        }.fixedSize(horizontal: false, vertical: true).frame(width: 248).padding(16)
      }
  }
}

private struct ThresholdSlider: View {
  let hot: Bool
  @Binding var thresholds: SwitchTemperatures
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var dragging = false

  private var value: Int { hot ? thresholds.hot : thresholds.cool }
  private var range: ClosedRange<Int> { hot ? thresholds.smartRange : thresholds.autoRange }
  private var tint: Color { hot ? .orange : .teal }

  private func setValue(_ input: Double) {
    let next = min(range.upperBound, max(range.lowerBound, Int(input.rounded())))
    if next == value { return }
    thresholds = hot
      ? SwitchTemperatures(hot: next, cool: thresholds.cool)
      : SwitchTemperatures(hot: thresholds.hot, cool: next)
  }

  var body: some View {
    VStack(spacing: 2) {
      HStack(spacing: 5) {
        Image(systemName: hot ? "arrow.up" : "arrow.down").foregroundStyle(tint)
        Text(hot ? "Smart" : "Auto").fontWeight(.medium)
        Text("· \(hot ? SmartSwitch.hotSeconds : SmartSwitch.coolSeconds)s")
          .foregroundStyle(.secondary)
        Spacer()
        Text("\(value)°C").monospacedDigit().fontWeight(.semibold).foregroundStyle(tint)
          .contentTransition(.numericText())
          .animation(reduce ? nil : .easeOut(duration: 0.12), value: value)
      }.font(.callout)
      Slider(value: Binding(get: { Double(value) }, set: setValue),
             in: Double(SwitchTemperatures.coolRange.lowerBound)...Double(SwitchTemperatures.hotRange.upperBound),
             onEditingChanged: { dragging = $0 })
        .controlSize(.small).tint(tint)
        .accessibilityLabel(hot ? "Start Smart at" : "Return to macOS Auto at")
        .accessibilityValue("\(value) degrees Celsius")
        .accessibilityAdjustableAction { direction in
          setValue(Double(value + (direction == .increment ? 1 : -1)))
        }
        .help("\(range.lowerBound)–\(range.upperBound)°C · Keep thresholds at least \(SwitchTemperatures.gap)°C apart")
        .animation(dragging || reduce ? nil : .easeInOut(duration: 0.2), value: thresholds)
    }
  }
}
