import Combine
import SwiftUI
import ServiceManagement

// The controller heartbeat and power observers must outlive the window.
@MainActor final class Delegate: NSObject, NSApplicationDelegate, ObservableObject, NSPopoverDelegate {
  let fans = Fans()
  let monitors = Monitors()
  private var subscriptions = Set<AnyCancellable>()
  private var item: NSStatusItem?
  private let quickPanel = NSPopover()
  private var lastMenuState = ""
  private var nextPeakRefresh = 0.0
  @Published var background = UserDefaults.standard.bool(forKey: "runInBackground") {
    didSet {
      UserDefaults.standard.set(background, forKey: "runInBackground")
      updatePolicy()
    }
  }

  @Published private(set) var loginStatus = SMAppService.mainApp.status
  @Published private(set) var loginError: String?

  func refreshLogin() {
    loginStatus = SMAppService.mainApp.status
    loginError = nil
  }

  func setLogin(_ enabled: Bool) {
    refreshLogin()
    do {
      if enabled {
        if loginStatus != .enabled { try SMAppService.mainApp.register() }
        background = true
      } else {
        try SMAppService.mainApp.unregister()
      }
    } catch {
      loginError = error.localizedDescription
    }
    loginStatus = SMAppService.mainApp.status
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    refreshLogin()
  }

  private func makeWindow() -> NSWindow {
    let host = NSHostingController(rootView: Panel(fans: fans, monitors: monitors, app: self))
    // Live values fit the same panel. Measure once instead of asking the
    // window to recompute its preferred size on every animated frame.
    let size = host.view.fittingSize
    host.sizingOptions = []
    let window = NSWindow(contentViewController: host)
    window.setContentSize(size)
    window.delegate = monitors
    window.title = "Vanelet"
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.center()
    window.setFrameAutosaveName("Vanelet")
    return window
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let event = NSAppleEventManager.shared().currentAppleEvent
    let atLogin = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
      == keyAELaunchedAsLogInItem || CommandLine.arguments.contains("--background")
    monitors.makeWindow = { [weak self] in self?.makeWindow() }
    if atLogin {
      background = true
      monitors.pinned = false // Hide only this session. Keep the saved pin preference.
    }
    if let icon = NSImage(named: "Vanelet") { NSApp.applicationIconImage = icon }
    fans.tick()
    Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
      .sink { [weak self] _ in
        self?.fans.tick()
        self?.updateStatus()
      }.store(in: &subscriptions)
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
      NSWorkspace.shared.notificationCenter.publisher(for: name).receive(on: RunLoop.main)
        .sink { [weak self] notification in
          if notification.name == NSWorkspace.willSleepNotification {
            self?.fans.systemSleep()
          } else {
            reset_key_formats()
            self?.fans.systemWake()
          }
        }.store(in: &subscriptions)
    }
    updatePolicy()
    monitors.refresh(fans)
    if !atLogin { monitors.showControls() }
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
        status.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        status.button?.target = self
        status.button?.action = #selector(togglePanel(_:))
        quickPanel.behavior = .transient
        quickPanel.delegate = self
        item = status
        nextPeakRefresh = 0
        updateStatus()
      }
      NSApp.setActivationPolicy(.accessory)
    } else {
      if quickPanel.isShown {
        quickPanel.close()
        monitors.showControls()
      }
      NSApp.setActivationPolicy(.regular)
      if let item { NSStatusBar.system.removeStatusItem(item) }
      item = nil
    }
  }

  private func updateStatus() {
    guard let button = item?.button else { return }
    // Update the small readout once a second, but show mode changes immediately.
    let now = ProcessInfo.processInfo.systemUptime
    let state = fans.menuTitle
    guard state != lastMenuState || now >= nextPeakRefresh else { return }
    lastMenuState = state
    nextPeakRefresh = now + 1
    let title = " " + fans.statusBarTitle
    if button.title != title {
      button.title = title
      button.setAccessibilityLabel("Vanelet · Peak" + title)
    }
    let tip = "Vanelet · " + fans.status + "\n" + fans.hint
    if button.toolTip != tip { button.toolTip = tip }
  }

  @objc private func togglePanel(_ sender: NSStatusBarButton) {
    if quickPanel.isShown {
      quickPanel.performClose(nil)
      return
    }
    let view = QuickPanel(app: self, fans: fans, monitors: monitors) { [weak self] in
      self?.quickPanel.close()
      self?.monitors.showControls()
    }
    let host = NSHostingController(rootView: view)
    host.sizingOptions = [.preferredContentSize]
    quickPanel.contentViewController = host
    quickPanel.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    quickPanel.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    host.view.window?.makeKey()
  }

  func popoverDidClose(_ notification: Notification) {
    quickPanel.contentViewController = nil
  }
}

struct BackgroundSettings: View {
  @ObservedObject var app: Delegate
  let fans: Fans
  @State private var showing = false

  var body: some View {
    Button { showing.toggle() } label: { Image(systemName: "gearshape") }
      .buttonStyle(.borderless)
      .keyboardShortcut(",", modifiers: .command)
      .accessibilityLabel("Settings").help("Settings")
      .popover(isPresented: $showing) {
        SettingsContent(app: app, fans: fans)
      }
  }
}

struct SettingsContent: View {
  @ObservedObject var app: Delegate
  @Bindable var fans: Fans

  private func setting(_ label: String, _ value: Binding<Bool>) -> some View {
    Toggle(isOn: value) {
      Text(label).frame(maxWidth: .infinity, alignment: .leading)
    }.toggleStyle(.switch).tint(.teal)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      setting("Open at login", Binding(
        get: { app.loginStatus == .enabled }, set: app.setLogin))
        .help("Start in the menu bar without opening windows. Resumes saved Smart switching.")
      if app.loginStatus == .requiresApproval {
        Button("Allow in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
          .buttonStyle(.link)
      } else if let error = app.loginError {
        Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      }
      setting("Run in background", $app.background)
      Text(app.loginStatus == .enabled ? "Login → menu bar only" : "Close → menu bar · No Dock icon")
        .font(.caption).foregroundStyle(.secondary)
      Divider()
      setting("Smart switching", Binding(get: { fans.smartSwitching }, set: fans.setSwitching))
        .disabled(!fans.canToggleSwitching)
        .help("Turn off to stop automatic switching across launches and wake.")
      Text(fans.switchingPaused ? "Paused · Resumes on launch or wake" : "Resumes on launch and wake").font(.caption).foregroundStyle(.secondary)
      ThresholdSlider(hot: true, thresholds: $fans.thresholds, delays: $fans.delays)
      ThresholdSlider(hot: false, thresholds: $fans.thresholds, delays: $fans.delays)
      HStack {
        Text("90°C → verified Max or macOS").foregroundStyle(.secondary)
        Spacer()
        Button {
          fans.thresholds = SwitchTemperatures()
          fans.delays = SwitchDelays()
        } label: {
          Label("Reset", systemImage: "arrow.counterclockwise")
        }
        .buttonStyle(.borderless)
        .disabled(fans.thresholds == SwitchTemperatures() && fans.delays == SwitchDelays())
        .help("Reset Smart to 70°C for 2s and Auto to 60°C for 20s")
        .accessibilityLabel("Reset temperatures and delays")
      }.font(.caption)
    }.fixedSize(horizontal: false, vertical: true).frame(width: 248).padding(16)
      .onAppear { app.refreshLogin() }
  }
}

private struct ThresholdSlider: View {
  let hot: Bool
  @Binding var thresholds: SwitchTemperatures
  @Binding var delays: SwitchDelays
  private var delay: Binding<Int> {
    Binding(get: { hot ? delays.hot : delays.cool }, set: { seconds in
      delays = hot ? SwitchDelays(hot: seconds, cool: delays.cool)
                   : SwitchDelays(hot: delays.hot, cool: seconds)
    })
  }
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
        Stepper(value: delay, in: hot ? SwitchDelays.hotRange : SwitchDelays.coolRange) {
          Text("\(delay.wrappedValue)s").monospacedDigit().foregroundStyle(.secondary)
            .frame(width: 26, alignment: .trailing)
            .contentTransition(.numericText())
            .animation(reduce ? nil : .easeOut(duration: 0.12), value: delays)
        }
        .fixedSize().controlSize(.small)
        .accessibilityLabel(hot ? "Smart delay" : "Auto delay")
        .accessibilityValue("\(delay.wrappedValue) seconds")
        .help("How long Peak must stay at the threshold before switching")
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
