import Observation
import ServiceManagement
import SwiftUI

enum Mode: String, CaseIterable {
  case auto = "Auto"
  case smart = "Smart"
  case boost = "Boost"
  case manual = "Manual"
  var subtitle: String {
    switch self {
    case .auto: "macOS"
    case .smart: "Vanelet"
    case .boost: "+1,200 RPM"
    case .manual: "Set RPM"
    }
  }
  var symbol: String {
    switch self {
    case .auto: "apple.logo"
    case .smart: "waveform.path.ecg"
    case .boost: "wind"
    case .manual: "slider.horizontal.3"
    }
  }
}

@MainActor @Observable final class Fans {
  var speeds = [0, 0]
  var targets = [0, 0]
  private(set) var readings = Readings()
  @ObservationIgnored private var live = Readings()
  var temperature: Int { readings.peak }
  private(set) var source =
    Source(rawValue: UserDefaults.standard.string(forKey: "smartSource") ?? "") ?? .peak
  func setSource(_ newSource: Source) {
    source = newSource
    UserDefaults.standard.set(source.rawValue, forKey: "smartSource")
  }
  var history: [Int] = []
  var rpm = 3500.0
  var status = "Connecting…"
  var note = ""
  var mode = Mode.auto
  var busy = false
  var ready = false
  var testing = false
  var minimum = 2317
  var authorized = false
  private(set) var systemActive = false
  var serviceEnabled = FanService.enabled
  @ObservationIgnored private var client: Int32 = -1
  @ObservationIgnored private var deadline: Double?
  @ObservationIgnored private var connectionID = UUID()
  private let connected = smc_open()
  @ObservationIgnored private var activity: NSObjectProtocol?
  @ObservationIgnored private var sample = 0
  @ObservationIgnored private var sleeping = false
  @ObservationIgnored private var resumeAfter = ProcessInfo.processInfo.systemUptime + 1
  // The saved switch is independent of temporary modes and safety stops.
  private(set) var smartSwitching = UserDefaults.standard.bool(forKey: "rememberSmart") {
    didSet { UserDefaults.standard.set(smartSwitching, forKey: "rememberSmart") }
  }
  private var resumePending = true
  var switchingPaused: Bool { smartSwitching && !smartCycle && !resumePending }

  var thresholds: SwitchTemperatures = {
    let saved = UserDefaults.standard.dictionary(forKey: "switchTemperatures") as? [String: Int]
    guard let hot = saved?["hot"], let cool = saved?["cool"] else { return SwitchTemperatures() }
    return SwitchTemperatures(hot: hot, cool: cool)
  }() {
    didSet {
      guard thresholds != oldValue else { return }
      switchTimer = SmartSwitch()
      UserDefaults.standard.set(["hot": thresholds.hot, "cool": thresholds.cool],
                                forKey: "switchTemperatures")
    }
  }
  var delays = SwitchDelays(
    hot: UserDefaults.standard.integer(forKey: "smartDelay"),
    cool: UserDefaults.standard.integer(forKey: "autoDelay")
  ) {
    didSet {
      guard delays != oldValue else { return }
      switchTimer = SmartSwitch()
      UserDefaults.standard.set(delays.hot, forKey: "smartDelay")
      UserDefaults.standard.set(delays.cool, forKey: "autoDelay")
    }
  }

  func setSwitching(_ enabled: Bool) {
    if enabled {
      select(.smart)
    } else {
      smartSwitching = false
      resumePending = false
      if standby { changeMode(.auto) }
      switchTimer = SmartSwitch()
    }
  }

  @ObservationIgnored private var missingSince: Double?
  private(set) var canArm = false
  private var recovery = SmartRecovery()
  private var switchTimer = SmartSwitch()
  private(set) var standby = false
  var selectedMode: Mode { standby ? .smart : mode }
  var cooling: Bool { recovery.remaining != nil }
  var smartCycle: Bool { selectedMode == .smart && smartSwitching }
  var countdown: (target: String, seconds: Int)? {
    if cooling {
      guard recovery.counting, let seconds = recovery.remaining else { return nil }
      return ("Rearm", seconds)
    }
    guard smartCycle, let seconds = switchTimer.remaining else { return nil }
    return (standby ? "Smart" : "Auto", seconds)
  }
  var menuTitle: String {
    if let countdown { return "→ \(countdown.target) \(countdown.seconds)s" }
    if cooling { return "Hold" }
    if mode == .smart && temperature >= 90 { return "Max" }
    if standby && systemActive { return authorized ? "Smart · Auto" : "Starting…" }
    if mode == .auto && systemActive && temperature >= 90 { return "Auto !" }
    if mode == .auto && systemActive && switchingPaused { return "Auto · Paused" }
    if mode == .auto { return systemActive ? "Auto" : "Check" }
    if systemActive || !authorized { return "Starting…" }
    return smartCycle ? "Smart ↻" : mode.rawValue
  }
  var statusBarTitle: String {
    let peak = live.available && live.peak > 0 ? "\(live.peak)°" : "—°"
    return "\(peak) \(menuTitle)"
  }
  var recoveryLabel: String {
    if let key = readings.missingKey { return "Missing sensor · \(key)" }
    return "Safety hold · ≤78°C · \(recovery.remaining ?? 0)s"
  }
  private(set) var scenario = SmartScenario.starting
  @ObservationIgnored private var curve = SmartCurve(temperature: 55)

  func canSelect(_ choice: Mode) -> Bool {
    choice == .auto || ready || (choice == .smart && canArm)
  }
  var canToggleSwitching: Bool { smartSwitching || canSelect(.smart) }

  var thermalColor: Color { temperature >= 90 ? .red : temperature >= 80 ? .orange : .teal }
  var hint: String {
    if cooling { return recoveryLabel }
    if mode == .smart && (scenario == .maximum || scenario == .protection) { return scenario.reason }
    if smartCycle, let remaining = switchTimer.remaining {
      return "Peak \(temperature)° → \(standby ? "Smart" : "Auto") in \(remaining)s"
    }
    if standby && authorized && systemActive {
      return "Peak ≥\(thresholds.hot)° for \(delays.hot)s → Smart"
    }
    if !note.isEmpty { return note }
    if smartSwitching && resumePending && serviceEnabled { return "Waiting to resume Smart…" }
    if mode == .auto && !systemActive { return "Waiting for macOS control of both fans." }
    if !serviceEnabled { return "Enable fan control once in Login Items & Extensions." }
    if busy && !authorized { return "Connecting to the signed fan controller…" }
    if testing { return "Six-second check · Returns to Auto" }
    switch mode {
    case .auto:
      return switchingPaused ? "Smart paused · Resumes on launch or wake" : "macOS controls both fans."
    case .smart:
      return readings.smartSummary(source) + (smartSwitching ? " · ≤\(thresholds.cool)° for \(delays.cool)s → Auto" : " · Peak priority")
    case .boost: return "1,200 RPM above starting speed · Auto at 90°C"
    case .manual: return "Changes apply live · Auto at 90°C"
    }
  }

  func select(_ newMode: Mode, test: Bool = false) {
    guard canSelect(newMode) else { return }
    if newMode == .smart && standby { return }
    resumePending = false
    if newMode == .smart && !smartSwitching { smartSwitching = true }
    changeMode(newMode, test: test)
  }

  private func changeMode(_ newMode: Mode, test: Bool = false) {
    recovery = SmartRecovery()
    switchTimer = SmartSwitch()
    standby = false
    if newMode == .smart && smartSwitching && mode == .auto {
      if !busy { authorize() }
      guard busy else { return }
      standby = true
      note = ""
      return
    }
    startMode(newMode, test: test)
  }

  private func startMode(_ newMode: Mode, test: Bool = false) {
    let wasAuto = mode == .auto
    mode = newMode
    testing = test
    note = ""
    if authorized { deadline = nil }
    switch mode {
    case .auto:
      if busy && !authorized { closeSession() }
      return
    case .boost: rpm = Double(min(7826, minimum + (test ? 600 : 1200)))
    case .manual: rpm = max(rpm, Double(minimum))
    case .smart:
      if wasAuto { rpm = SmartCurve.initial(peak: live.peak, minimum: minimum) }
      scenario = .starting
      curve = SmartCurve(temperature: live.input(source))
    }
    if wasAuto && !busy { authorize() }
  }

  func systemSleep() {
    sleeping = true
    closeSession()
    ready = false
  }

  func systemWake(now: Double = ProcessInfo.processInfo.systemUptime) {
    closeSession()
    sleeping = false
    sample = 0
    resumeAfter = now + 1 // Allow the previous signed worker to release its socket.
    ready = false
    note = ""
    resumePending = true
  }

  func tick(now: Double = ProcessInfo.processInfo.systemUptime) {
    guard !sleeping else { return }
    guard connected else {
      status = "SMC unavailable"
      return
    }
    let data = sample_telemetry(read_key)
    let speeds = [Int(data.speeds.0), Int(data.speeds.1)]
    let targets = [Int(data.targets.0), Int(data.targets.1)]
    live = Readings(data)
    let temperature = live.peak
    sample += 1
    // Keep every sample for control. Batch routine visual updates with the chart.
    if sample == 1 || sample % 2 == 0 || live.valid != readings.valid || !live.available {
      self.speeds = speeds
      self.targets = targets
      readings = live
    }
    if sample % 8 == 0 && !busy {
      let enabled = FanService.enabled
      if enabled != serviceEnabled {
        serviceEnabled = enabled
        note = ""
      }
    }
    if sample % 2 == 0 {
      if history.count == 60 { history.removeFirst() }
      history.append(temperature)
    }
    let auto = data.automatic
    let manual = data.manual
    systemActive = auto
    let other = !NSRunningApplication.runningApplications(
      withBundleIdentifier: "com.crystalidea.macsfancontrol"
    ).isEmpty
    let available = live.available && speeds.allSatisfy { $0 >= 0 } && targets.allSatisfy { $0 >= 0 }
    let pressure = ProcessInfo.processInfo.thermalState.rawValue
    let safe = available && live.valid && pressure < 2 && !other
    // A missing sample stops writes immediately. Keep the intent through a
    // short dropout, but require a complete safety hold before re-arming.
    if smartCycle && !available {
      missingSince = missingSince ?? now
    } else {
      missingSince = nil
    }
    let lost = missingSince.map { now - $0 >= 2 } ?? false
    if smartCycle && (other || lost) {
      changeMode(.auto)
      note = other ? "Another controller opened." : "Missing reading · " + (live.missingKey ?? "Fan RPM")
    }
    let verifiedMax = mode == .smart && authorized && manual && rpm == 7826
      && targets.allSatisfy { $0 == 7826 } && speeds.allSatisfy { (7044...8200).contains($0) }
    let holdMax = verifiedMax && available && pressure < 2 && !other && temperature >= 90
    let floor = min(7826, max(2317, speeds[0], speeds[1], targets[0], targets[1]))
    if mode == .auto && auto { minimum = floor }
    if busy && !authorized && deadline.map({ now >= $0 }) == true {
      closeSession()
      note = "Controller connection timed out."
    }
    if standby && !safe && !other { recovery.pause(at: now) }
    if !safe && !holdMax && mode != .auto {
      if mode == .smart && smartSwitching && !other {
        standby = true
        recovery.pause(at: now)
      }
      mode = .auto
      testing = false
      note = other ? "Another controller opened." : "Thermal protection · Returning to Auto"
    }
    if mode == .smart {
      if holdMax {
        scenario = .protection
        curve = SmartCurve(temperature: Double(temperature))
      } else if auto {
        minimum = max(minimum, floor)
        rpm = SmartCurve.initial(peak: temperature, minimum: minimum)
        scenario = .starting
        curve = SmartCurve(temperature: live.input(source))
      } else if manual && authorized && sample % 2 == 0 {
        rpm = curve.next(
          temperature: live.input(source), minimum: Double(minimum), current: rpm)
        if scenario != curve.scenario { scenario = curve.scenario }
      }
    }
    if client >= 0 {
      var event: CChar = 0
      // HOLD_MAX is accepted only during an established maximum-speed session.
      let request: Int32 = mode == .auto ? 0 : (verifiedMax && rpm == 7826 ? -7826 : Int32(rpm))
      guard serve_ui(client, request, &event) else {
        closeSession()
        note = "Controller disconnected. Check automatic mode."
        return
      }
      if event != 0 && !authorized {
        authorized = true
        deadline = nil
      }
      if event != 0 && event != 63 {
        // T is a verified heat stop. A acknowledges our own Auto request.
        // Neither should erase a pending cooldown or undo a user's cancellation.
        if event == 84 && smartCycle && available && !other {
          standby = true
          recovery.pause(at: now)
        }
        if event == 84 || (event == 65 && standby) {
          startMode(.auto)
        } else {
          changeMode(.auto)
        }
        switch event {
        case 83: note = "Sleep or heartbeat gap · Staying in Auto"
        case 84: note = "Thermal protection · Returning to Auto"
        case 65: note = switchingPaused ? "" : "macOS control verified"
        default: note = "Controller stopped · Check fan readings"
        }
      }
      if testing && manual && authorized {
        if deadline == nil { deadline = now + 6 }
        if let deadline, now >= deadline {
          changeMode(.auto)
          resumePending = smartSwitching
        }
      }
    }
    ready = safe && (mode != .auto || auto) && (!busy || (authorized && client >= 0))
    canArm = mode == .auto && auto && available && !other && (!busy || authorized)
    // Only reconnect to an already approved service. Start with Auto and
    // fresh samples, never a saved RPM or a pre-sleep countdown.
    if resumePending && smartSwitching && canArm && serviceEnabled && now >= resumeAfter && FanService.enabled {
      resumePending = false
      changeMode(.smart)
      if standby && !safe { recovery.pause(at: now) }
    }
    if cooling {
      // Clearing the safety hold only re-arms the temperature thresholds.
      switchTimer = SmartSwitch()
      _ = recovery.update(at: now, peak: temperature, eligible: ready && authorized && auto)
    } else if smartCycle && switchTimer.shouldSwitch(
      at: now, peak: temperature, running: !standby,
      eligible: ready && authorized && (standby ? auto : manual), thresholds: thresholds, delays: delays
    ) {
      standby.toggle()
      startMode(standby ? .auto : .smart)
    }
    if other {
      status = "Quit Macs Fan Control"
    } else if mode == .auto && !auto {
      status = busy ? "Checking recovery…" : "Check fan control"
    } else if countdown != nil {
      status = menuTitle
    } else if cooling {
      status = "Safety hold"
    } else if holdMax {
      status = "Smart · Max"
    } else if !safe {
      status = "Thermal protection"
    } else if busy && !authorized {
      status = "Connecting…"
    } else if mode == .auto {
      status = standby ? "Auto ↻ Smart" : (switchingPaused ? "Smart paused" : "macOS · Auto")
    } else if !manual {
      status = "Starting…"
    } else if testing {
      status = "Test · \(max(0,Int(ceil((deadline ?? now) - now))))s"
    } else {
      status = "Vanelet · \(mode.rawValue)"
    }
  }

  func closeSession() {
    standby = false
    canArm = false
    missingSince = nil
    switchTimer = SmartSwitch()
    recovery = SmartRecovery()
    connectionID = UUID()
    mode = .auto
    testing = false
    deadline = nil
    if client >= 0 {
      close(client)
      client = -1
    }
    authorized = false
    busy = false
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    }
  }

  func quit() {
    closeSession()
    NSApp.terminate(nil)
  }

  func authorize() {
    guard connected && !busy else { return }
    do { try FanService.register() } catch {
      mode = .auto
      note = "Unable to register fan control. Install Vanelet in Applications."
      return
    }
    serviceEnabled = FanService.enabled
    guard serviceEnabled else {
      mode = .auto
      note = "Allow Vanelet in Login Items & Extensions, then select a mode."
      SMAppService.openSystemSettingsLoginItems()
      return
    }
    busy = true
    ready = false
    deadline = ProcessInfo.processInfo.systemUptime + 10
    activity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep], reason: "Monitor manual fan speed")
    let id = UUID()
    connectionID = id
    Task {
      let fd = await Task.detached(priority: .userInitiated) { connect_controller() }.value
      guard connectionID == id else {
        if fd >= 0 { close(fd) }
        return
      }
      guard fd >= 0 else {
        closeSession()
        note = "Controller unavailable. Check Login Items or close another copy."
        return
      }
      client = fd
    }
  }
}
