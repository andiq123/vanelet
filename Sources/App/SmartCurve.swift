// One sample every half second while both fans are confirmed in manual mode.
// Sensor checks and return to macOS bypass this filter.
struct SmartCurve {
  private var state: CurveState

  static func initial(peak: Int, minimum: Int) -> Double {
    Double(min(7826, max(minimum + 300, peak >= 80 ? 5500 : peak >= 75 ? 4200 : 0)))
  }

  init(temperature: Double) {
    state = CurveState(previous: temperature, older: temperature, filtered: temperature,
                       stable: temperature, rise: 0, cool_ticks: 0)
  }

  mutating func next(temperature: Double, minimum: Double, current: Double) -> Double {
    smart_curve_step(&state, temperature, minimum, current)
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
