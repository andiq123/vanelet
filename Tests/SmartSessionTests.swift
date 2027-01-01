import Foundation

// Stand-ins for the hardware bridge and signed service. No SMC writes.
private var peak = 55.0
private var output: Int32 = 0
func smc_open() -> Bool { true }
func read_key(_ name: UnsafePointer<CChar>?) -> Double {
  let key = String(cString: name!)
  if key.hasSuffix("Md") { return output == 0 ? 0 : 1 }
  if key.first == "T" { return peak }
  if key.hasSuffix("Ac") || key.hasSuffix("Tg") {
    return output == 0 ? 2500 : Double(abs(output))
  }
  return 0
}
func connect_controller() -> Int32 { open("/dev/null", O_RDONLY) }
func serve_ui(_ client: Int32, _ rpm: Int32, _ event: inout CChar) -> Bool {
  event = 63
  output = rpm
  return true
}
enum FanService {
  static var enabled = true
  static func register() throws {}
}

@main struct SmartSessionTests {
  @MainActor static func main() async throws {
    let snapshot = sample_telemetry { name in
      switch String(cString: name!) {
      case "F0Md", "F1Md": return 3
      case "Ftst": return 0
      case "F0Ac": return 2350.2
      case "F1Tg": return .nan
      case "Tg05": return 82.4
      case "Tp01": return .nan
      case "Tp05": return 40
      case "Te0S": return 82.2
      default: return 54
      }
    }
    let readings = Readings(snapshot)
    precondition(snapshot.automatic && !snapshot.manual)
    precondition(snapshot.speeds.0 == 2351 && snapshot.targets.1 == -1)
    precondition(readings.available && readings.cpu == 83 && readings.gpu == 83)
    precondition(readings.key == "Tg05" && readings.leader == "GPU")
    let die = Readings(sample_telemetry { name in
      let key = String(cString: name!)
      return key == "TCMz" ? 77 : key.hasPrefix("Tg") ? 50 : 53
    })
    precondition(die.peakLabel == "CPU die max* · TCMz")
    precondition(die.peak == 77 && die.cpu == 53 && die.gpu == 50)
    let missing = Readings(sample_telemetry { name in
      String(cString: name!) == "TCMz" ? .nan : 66
    })
    precondition(!missing.available && missing.missingKey == "TCMz" && missing.key == "TCMb")
    precondition(missing.peakLabel == "—")
    var mixed = Readings()
    mixed.cpu = 60
    mixed.gpu = 68
    for (hot, expected) in [(70, 62), (72, 64), (75, 70), (78, 76), (80, 80), (86, 86)] {
      mixed.peak = hot
      precondition(mixed.input(.cpu) == Double(expected))
      precondition(mixed.input(.gpu) == Double(max(68, expected)))
      precondition(mixed.input(.peak) == Double(hot))
    }
    print("Rust sampling passed idle, missing, peak, rounding and fan mode checks.")

    let defaults = UserDefaults.standard
    for key in ["autoResumeSmart", "rememberSmart"] { defaults.removeObject(forKey: key) }
    var now = ProcessInfo.processInfo.systemUptime + 2
    var fans = Fans()
    func sample(_ temperature: Double, ticks: Int = 1) {
      peak = temperature
      for _ in 0..<ticks {
        now += 0.25
        fans.tick(now: now)
      }
    }
    func connect() async throws {
      for _ in 0..<100 {
        try await Task.sleep(nanoseconds: 10_000_000)
        fans.tick(now: now)
        if fans.authorized { return }
      }
      fatalError("Smart did not connect at \(peak)° \(fans.status) \(fans.hint) \(fans.busy) \(fans.canArm) \(fans.serviceEnabled)")
    }

    sample(75)
    precondition(!fans.busy && fans.statusBarTitle == "75° Auto")
    fans.select(.smart)
    precondition(defaults.bool(forKey: "rememberSmart"), "not persisted")
    try await connect()
    sample(75, ticks: 4)
    precondition(fans.statusBarTitle == "75° → Smart 1s")
    fans.systemSleep()
    sample(75, ticks: 20)
    precondition(!fans.busy && output == 0 && fans.countdown == nil)
    now = ProcessInfo.processInfo.systemUptime // Rejoin the helper’s real connection clock.
    fans.systemWake(now: now)
    sample(75, ticks: 4)
    try await connect()
    precondition(fans.menuTitle == "→ Smart 2s" && output == 0)
    sample(65)
    precondition(fans.countdown == nil && fans.statusBarTitle == "65° Smart · Auto")
    sample(75, ticks: 10)
    precondition(output > 0 && fans.mode == .smart && fans.statusBarTitle == "75° Starting…")
    sample(75) // The next reading confirms both fan modes.
    precondition(fans.statusBarTitle == "75° Smart ↻")
    sample(55)
    precondition(fans.menuTitle == "→ Auto 20s")
    sample(55, ticks: 82)
    precondition(fans.standby && output == 0)
    precondition(defaults.bool(forKey: "rememberSmart"), "before restart")
    fans.closeSession()

    FanService.enabled = false
    fans = Fans()
    sample(95, ticks: 8)
    precondition(!fans.busy)
    FanService.enabled = true
    now = ProcessInfo.processInfo.systemUptime + 3
    sample(95, ticks: 8)
    try await connect()
    precondition(fans.cooling && fans.countdown == nil && output == 0)
    precondition(fans.statusBarTitle == "95° Hold")
    sample(65)
    precondition(fans.menuTitle == "→ Rearm 15s")
    // Temporary overrides pause the current session, not the saved choice.
    fans.select(.auto)
    sample(75, ticks: 12)
    precondition(fans.switchingPaused && fans.menuTitle == "Auto · Paused" && output == 0)
    for mode in [Mode.manual, .boost, .auto] {
      fans.select(mode)
      precondition(fans.smartSwitching && defaults.bool(forKey: "rememberSmart"))
    }
    fans.select(.boost, test: true)
    sample(65, ticks: 30)
    precondition(fans.smartCycle && fans.standby && output == 0)
    fans.closeSession()

    // A replacement build reads the saved setting even after a manual session.
    fans = Fans()
    precondition(fans.smartSwitching)
    now = ProcessInfo.processInfo.systemUptime + 2
    sample(65)
    try await connect()
    precondition(fans.standby)
    // A safety trip on the very next 250 ms sample must not wait for a UI refresh.
    sample(75, ticks: 11)
    precondition(fans.mode == .smart && output > 0)
    sample(95)
    precondition(fans.cooling && output == 0 && fans.readings.peak == 95)
    sample(65, ticks: 65)
    fans.select(.manual)
    fans.systemSleep()
    now = ProcessInfo.processInfo.systemUptime // Rejoin the helper’s real connection clock.
    fans.systemWake(now: now)
    sample(65, ticks: 4)
    try await connect()
    precondition(fans.smartCycle && fans.standby && output == 0)
    fans.setSwitching(false)
    fans.systemSleep()
    now = ProcessInfo.processInfo.systemUptime // Rejoin the helper’s real connection clock.
    fans.systemWake(now: now)
    sample(75, ticks: 12)
    precondition(!fans.busy && !fans.smartSwitching)
    fans = Fans()
    sample(75, ticks: 12)
    precondition(!fans.busy && !fans.smartSwitching && !defaults.bool(forKey: "rememberSmart"))
    print("Smart override, test, restart, wake and explicit opt-out passed.")
  }
}
