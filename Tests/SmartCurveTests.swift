@main
struct SmartCurveTests {
  static func main() {
    var curve = SmartCurve(temperature: 55)
    var rpm = 2800.0
    for t in [55.0, 55, 85, 55, 55] {
      rpm = curve.next(temperature: t, minimum: 2500, current: rpm)
      precondition(curve.scenario == .steady)
      precondition(rpm == 2800, "A single spike should not change target RPM")
    }
    precondition(SmartCurve.initial(peak: 75, minimum: 2500) == 4200)
    precondition(SmartCurve.initial(peak: 80, minimum: 2500) == 5500)
    precondition(SmartCurve.initial(peak: 83, minimum: 7800) == 7826)
    for step in 0..<32 {
      let next = curve.next(temperature: 86, minimum: 2500, current: rpm)
      precondition(next >= rpm && next <= 7826)
      if step == 1 { precondition(next == 7826) }
      rpm = next
    }
    precondition(rpm == 7826 && curve.scenario == .maximum)
    for _ in 0..<8 {
      precondition(curve.next(temperature: 50, minimum: 2500, current: rpm) == rpm)
    }
    precondition(curve.scenario == .checking)
    for _ in 0..<80 {
      let next = curve.next(temperature: 50, minimum: 2500, current: rpm)
      if next < rpm { precondition(curve.scenario == .easing) }
      precondition(next <= rpm && rpm - next <= 80 && next >= 2800)
      rpm = next
    }
    precondition(rpm <= 2950)
    // A briefly idle sensor bank can drop the reported die maximum by 20°C.
    var dip = SmartCurve(temperature: 77)
    var target = 4200.0
    for _ in 0..<12 { target = dip.next(temperature: 77, minimum: 2500, current: target) }
    for tick in 0..<16 {
      let t = tick < 4 ? 57.0 : 77.0
      precondition(dip.next(temperature: t, minimum: 2500, current: target) == target)
    }
    var high = SmartCurve(temperature: 88)
    precondition(high.next(temperature: 88, minimum: 7800, current: 7826) == 7826)
    // A short compile burst, rising sustained load, plateau and rebound.
    var load = SmartCurve(temperature: 60)
    var demand = 3800.0
    for t in [60.0, 62, 65, 68, 71, 74, 77] {
      let next = load.next(temperature: t, minimum: 2500, current: demand)
      precondition(next >= demand && next <= demand + 500)
      demand = next
    }
    precondition(load.scenario == .rising)
    precondition(demand >= 5700, "Rising load should lead the old curve")
    for _ in 0..<90 {
      demand = load.next(temperature: 70, minimum: 2500, current: demand)
    }
    let plateau = demand
    for t in [70.0, 71, 69, 70, 70, 70, 69, 71] {
      demand = load.next(temperature: t, minimum: 2500, current: demand)
      precondition(abs(demand - plateau) <= 100)
    }
    for _ in 0..<15 {
      demand = load.next(temperature: 60, minimum: 2500, current: demand)
    }
    let beforeRebound = demand
    for _ in 0..<3 {
      demand = load.next(temperature: 76, minimum: 2500, current: demand)
    }
    precondition(demand > beforeRebound)
    var noisy = SmartCurve(temperature: 82)
    var cooling = 7826.0
    for i in 0..<90 {
      let next = noisy.next(temperature: i % 2 == 0 ? 69 : 71, minimum: 2500, current: cooling)
      precondition(next >= cooling - 80 && next <= 7826)
      cooling = next
    }
    precondition(cooling < 6500, "Small fluctuations should not trap the fans at maximum")
    print("Adaptive curve passed rising load, steady load, noisy cooldown and rebound scenarios.")
    var cycle = SmartSwitch()
    func change(_ t: Int, _ peak: Int, running: Bool = false, eligible: Bool = true) -> Bool {
      cycle.shouldSwitch(at: Double(t), peak: peak, running: running, eligible: eligible)
    }
    for t in 0...30 { precondition(!change(t, 59)) }
    precondition(!change(31, 82) && !change(32, 69))
    precondition(!change(33, 70) && !change(34, 70) && change(35, 70))
    for t in 36...55 { precondition(!change(t, 60, running: true)) }
    precondition(!change(56, 61, running: true))
    for t in 57...76 { precondition(!change(t, 60, running: true)) }
    precondition(change(77, 60, running: true))
    precondition(!change(78, 70) && !change(81, 75))
    precondition(!change(82, 77, eligible: false))
    precondition(!change(83, 80) && !change(84, 80) && !change(85, 90))
    print("Smart switching passed hot, cool, interruption, gap and cutoff checks.")
    let defaults = SwitchTemperatures()
    precondition(defaults.hot == 70 && defaults.cool == 60)
    precondition(defaults.smartRange == 65...85 && defaults.autoRange == 45...65)
    precondition(SwitchTemperatures(hot: 70, cool: 66) == defaults)
    precondition(SwitchTemperatures(hot: 90, cool: 60) == defaults)
    precondition(SwitchTemperatures(hot: 55, cool: 45).autoRange == 45...50)
    precondition(SwitchTemperatures(hot: 85, cool: 75).smartRange == 80...85)
    let custom = SwitchTemperatures(hot: 79, cool: 65)
    for t in 0...10 {
      precondition(!cycle.shouldSwitch(at: Double(t), peak: 78, running: false,
                                       eligible: true, thresholds: custom))
    }
    for t in 11...13 {
      let switched = cycle.shouldSwitch(at: Double(t), peak: 79, running: false,
                                        eligible: true, thresholds: custom)
      precondition(switched == (t == 13))
    }
    for t in 14...34 {
      let switched = cycle.shouldSwitch(at: Double(t), peak: 65, running: true,
                                        eligible: true, thresholds: custom)
      precondition(switched == (t == 34))
    }
    print("Custom thresholds passed range, separation, defaults and handoff checks.")
    precondition(SwitchDelays(hot: 0, cool: 0) == SwitchDelays())
    precondition(SwitchDelays(hot: 11, cool: 61) == SwitchDelays())
    for delays in [SwitchDelays(), SwitchDelays(hot: 1, cool: 5), SwitchDelays(hot: 10, cool: 60)] {
      for running in [false, true] {
        let duration = running ? delays.cool : delays.hot
        for tick in 0...(duration * 4) {
          let elapsed = Double(tick) / 4
          let switched = cycle.shouldSwitch(
            at: elapsed, peak: running ? 60 : (tick == 0 ? 70 : 81),
            running: running, eligible: true, delays: delays)
          precondition(switched == (tick == duration * 4))
          if !switched { precondition(cycle.remaining == duration - tick / 4) }
        }
        precondition(cycle.remaining == nil)
      }
    }
    print("Default and custom delays passed countdown and boundary checks.")
    var recovery = SmartRecovery()
    func sample(_ time: Int, _ peak: Int = 78, eligible: Bool = true) -> Bool {
      recovery.update(at: Double(time), peak: peak, eligible: eligible)
    }
    precondition(!sample(0))
    recovery.pause(at: 1)
    for t in 1...14 { precondition(!sample(t)) }
    precondition(!sample(15, 79))
    for t in 16...30 { precondition(!sample(t)) }
    precondition(!sample(31, eligible: false))
    for t in 32...46 { precondition(!sample(t)) }
    // A gap in sampling can't count towards a continuous cooldown.
    for t in 50...64 { precondition(!sample(t)) }
    precondition(sample(65))
    precondition(!sample(66))
    recovery.pause(at: 70)
    for t in 70...114 { precondition(!sample(t)) }
    precondition(sample(115))
    recovery.pause(at: 240)
    precondition(recovery.remaining == 15)
    recovery = SmartRecovery()
    for t in 241...300 { precondition(!sample(t)) }
    print("Smart recovery passed cooldown, interruption, repeat trip and reset checks.")
    print("Smart curve passed spike, load, cooldown and upper limit checks.")
  }
}
