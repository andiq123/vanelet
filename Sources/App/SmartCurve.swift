// One sample every half second while both fans are confirmed in manual mode.
// The independent thermal cutoff and return to macOS bypass this filter.
struct SmartCurve {
  private var previous: Double
  private var older: Double
  private var filtered: Double
  private var coolTicks = 0

  init(temperature: Double) {
    previous = temperature
    older = temperature
    filtered = temperature
  }

  mutating func next(temperature: Double, minimum: Double, current: Double) -> Double {
    // Median of three rejects one hot or cold sample without hiding sustained heat.
    let stable = max(min(older, previous), min(max(older, previous), temperature))
    older = previous
    previous = temperature
    filtered += (stable - filtered) * (stable > filtered ? 0.32 : 0.12)

    let base = min(7826, minimum + 300)
    let fraction = min(1, max(0, (filtered - 55) / 33))
    let target = (base + fraction * (7826 - base)).rounded()
    let delta = target - current
    if delta < -150 {
      coolTicks = min(8, coolTicks + 1)
      guard coolTicks == 8 else { return current }
      return max(target, current - 80)
    }
    coolTicks = 0
    guard delta >= 100 else { return current }
    return min(target, current + (stable >= 82 ? 400 : 200))
  }
}

// Monotonic seconds. A second thermal trip soon after resuming requires
// a longer stable interval. Explicit mode changes discard this history.
struct SmartRecovery {
  private var lastResume: Double?
  private var coolSince: Double?
  private var previousSample: Double?
  private var duration = 15
  private(set) var remaining: Int?

  mutating func pause(at now: Double) {
    guard remaining == nil else { return }
    duration = lastResume.map { now - $0 < 120 } == true ? 45 : 15
    remaining = duration
  }

  mutating func update(at now: Double, peak: Int, eligible: Bool) -> Bool {
    guard remaining != nil else { return false }
    if let previousSample, now - previousSample > 1 { coolSince = nil }
    previousSample = now
    guard eligible, (10...78).contains(peak) else {
      coolSince = nil
      remaining = duration
      return false
    }
    let start = coolSince ?? now
    coolSince = start
    let seconds = Double(duration) - (now - start)
    if seconds > 0 {
      remaining = Int(seconds.rounded(.up))
      return false
    }
    self = SmartRecovery()
    lastResume = now
    return true
  }
}

// A gap between samples breaks the continuous hot or cool interval.
struct SmartSwitch {
  static let hot = 70
  static let cool = 60
  static let hotSeconds = 2
  static let coolSeconds = 20
  private var since: Double?
  private var previous: Double?

  mutating func shouldSwitch(at now: Double, peak: Int, running: Bool, eligible: Bool) -> Bool {
    guard eligible, (10..<90).contains(peak),
          running ? peak <= Self.cool : peak >= Self.hot else {
      self = SmartSwitch()
      return false
    }
    if let previous, now - previous > 1 { since = nil }
    previous = now
    let start = since ?? now
    since = start
    guard now - start >= Double(running ? Self.coolSeconds : Self.hotSeconds) else {
      return false
    }
    self = SmartSwitch()
    return true
  }
}
