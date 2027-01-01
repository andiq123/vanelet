@main
struct SmartCurveTests {
  static func main() {
    var curve = SmartCurve(temperature: 55)
    var rpm = 2800.0
    for t in [55.0, 55, 85, 55, 55] {
      rpm = curve.next(temperature: t, minimum: 2500, current: rpm)
      precondition(rpm == 2800, "A single spike should not change target RPM")
    }
    for _ in 0..<32 {
      let next = curve.next(temperature: 86, minimum: 2500, current: rpm)
      precondition(next >= rpm && next - rpm <= 400 && next <= 7826)
      rpm = next
    }
    precondition(rpm > 7300)
    for _ in 0..<8 {
      precondition(curve.next(temperature: 50, minimum: 2500, current: rpm) == rpm)
    }
    for _ in 0..<80 {
      let next = curve.next(temperature: 50, minimum: 2500, current: rpm)
      precondition(next <= rpm && rpm - next <= 80 && next >= 2800)
      rpm = next
    }
    precondition(rpm <= 2950)
    var high = SmartCurve(temperature: 88)
    precondition(high.next(temperature: 88, minimum: 7800, current: 7826) == 7826)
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
