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
    if fans.cooling { add(fans.recoveryLabel, nil) }
    menu.addItem(.separator())
    add("Open Vanelet", #selector(openApp))
    add(monitors.pinned ? "Hide Monitors" : "Show Monitors", #selector(toggleMonitors))
    if fans.mode == .smart || fans.cooling {
      add("Resume Smart after cooling", #selector(toggleResume))
      menu.items.last?.state = fans.autoResume ? .on : .off
    }
    if fans.mode != .auto || fans.cooling {
      add(fans.cooling ? "Stay in Auto" : "Return to macOS Auto", #selector(stop))
    }
    menu.addItem(.separator())
    add("Quit Vanelet", #selector(quit), key: "q")
  }

  @objc private func openApp() { monitors.showControls() }
  @objc private func toggleMonitors() { monitors.toggle() }
  @objc private func toggleResume() { fans.autoResume.toggle() }
  @objc private func stop() { fans.select(.auto) }
  @objc private func quit() { fans.quit() }
}

struct BackgroundSettings: View {
  @ObservedObject var app: Delegate
  @ObservedObject var monitors: Monitors
  @ObservedObject var fans: Fans
  @State private var showing = false
  var body: some View {
    Button { showing.toggle() } label: { Image(systemName: "gearshape") }
      .buttonStyle(.borderless)
      .keyboardShortcut(",", modifiers: .command)
      .accessibilityLabel("Settings").help("Settings")
      .popover(isPresented: $showing) {
        VStack(alignment: .leading, spacing: 10) {
          Toggle("Run in background", isOn: $app.background).toggleStyle(.switch)
            .tint(.teal).font(.headline)
          Text("Hide the Dock icon and keep fan control active when you close the window. Reopen from the fan icon in the menu bar.")
          Toggle("Show floating monitors", isOn: Binding(
            get: { monitors.pinned }, set: { _ in monitors.toggle() }
          )).toggleStyle(.switch).tint(.teal)
          Divider()
          Toggle("Resume Smart after cooling", isOn: $fans.autoResume)
            .toggleStyle(.switch).tint(.teal)
          Text("Smart → macOS Auto at 90°C → Smart after 15s at or below 78°C. A repeat trip extends the wait to 45s.")
            .font(.caption).foregroundStyle(.secondary)
          Text("Quit or sleep returns both fans to macOS.")
            .font(.caption).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true).frame(width: 248).padding(16)
      }
  }
}
