import Foundation

// Stand-ins for the hardware bridge and signed service. No SMC writes.
private var peak = 55.0
private var output: Int32 = 0
func smc_open() -> Bool { true }
func read_key(_ key: String) -> Double {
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
    let defaults = UserDefaults.standard
    for key in ["autoResumeSmart", "rememberSmart"] { defaults.removeObject(forKey: key) }
    var now = ProcessInfo.processInfo.systemUptime + 5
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
    sample(95, ticks: 8)
    try await connect()
    precondition(fans.cooling && fans.countdown == nil && output == 0)
    precondition(fans.statusBarTitle == "95° Hold")
    sample(65)
    precondition(fans.menuTitle == "→ Rearm 15s")
    fans.select(.auto)
    fans.closeSession()
    fans = Fans()
    sample(75, ticks: 12)
    precondition(!fans.busy && output == 0)
    fans.select(.smart)
    precondition(defaults.bool(forKey: "rememberSmart"), "not persisted")
    fans.setSwitching(false)
    fans.systemSleep()
    fans.systemWake(now: now)
    sample(75, ticks: 12)
    precondition(!fans.busy && !fans.smartCycle)
    print("Smart launch, wake, countdown, protection and explicit opt-out passed.")
  }
}
