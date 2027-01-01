// One sample every half second while both fans are confirmed in manual mode.
// Sensor checks and return to macOS bypass this filter.
struct SmartCurve {
  private var previous: Double
  private var older: Double
  private var filtered: Double
  private var coolTicks = 0

  static func initial(peak: Int, minimum: Int) -> Double {
    Double(min(7826, max(minimum + 300, peak >= 80 ? 5500 : peak >= 75 ? 4200 : 0)))
  }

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

    if stable >= 80 {
      coolTicks = 0
      return 7826
    }
    let base = min(7826, minimum + 300)
    let fraction = min(1, max(0, (filtered - 55) / 25))
    let target = (base + fraction * (7826 - base)).rounded()
    let delta = target - current
    if delta < -150 {
      coolTicks = min(8, coolTicks + 1)
      guard coolTicks == 8 else { return current }
      return max(target, current - 80)
    }
    coolTicks = 0
    guard delta >= 100 else { return current }
    return min(target, current + (stable >= 73 ? 500 : 300))
  }
}

// Monotonic seconds. A second thermal trip soon after resuming requires
// a longer stable interval. Explicit mode changes discard this history.
struct SmartRecovery {
  private var lastResume: Double?
  private var coolSince: Double?
  var counting: Bool { coolSince != nil }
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

struct SwitchTemperatures: Equatable {
  static let gap = 5
  static let hotRange = 55...85
  static let coolRange = 45...75
  let hot: Int
  let cool: Int

  init(hot: Int = 70, cool: Int = 60) {
    guard Self.hotRange.contains(hot), Self.coolRange.contains(cool),
          hot - cool >= Self.gap else {
      self = Self()
      return
    }
    self.hot = hot
    self.cool = cool
  }

  var smartRange: ClosedRange<Int> {
    max(Self.hotRange.lowerBound, cool + Self.gap)...Self.hotRange.upperBound
  }
  var autoRange: ClosedRange<Int> {
    Self.coolRange.lowerBound...min(Self.coolRange.upperBound, hot - Self.gap)
  }
}

struct SwitchDelays: Equatable {
  static let hotRange = 1...10
  static let coolRange = 5...60
  let hot: Int
  let cool: Int

  init(hot: Int = 2, cool: Int = 20) {
    self.hot = Self.hotRange.contains(hot) ? hot : 2
    self.cool = Self.coolRange.contains(cool) ? cool : 20
  }
}

// A gap between samples breaks the continuous hot or cool interval.
struct SmartSwitch {
  private(set) var remaining: Int?
  private var since: Double?
  private var previous: Double?

  mutating func shouldSwitch(at now: Double, peak: Int, running: Bool, eligible: Bool,
                           thresholds: SwitchTemperatures = SwitchTemperatures(),
                           delays: SwitchDelays = SwitchDelays()) -> Bool {
    guard eligible, (10..<90).contains(peak),
          running ? peak <= thresholds.cool : peak >= thresholds.hot else {
      self = SmartSwitch()
      return false
    }
    if let previous, now - previous > 1 { since = nil }
    previous = now
    let start = since ?? now
    since = start
    let left = Double(running ? delays.cool : delays.hot) - (now - start)
    if left > 0 {
      remaining = Int(left.rounded(.up))
      return false
    }
    self = SmartSwitch()
    return true
  }
}
