import SwiftUI

enum Source: String, CaseIterable {
  case peak = "Peak"
  case cpu = "CPU"
  case gpu = "GPU"
  var symbol: String {
    switch self {
    case .peak: "thermometer.medium"
    case .cpu: "cpu"
    case .gpu: "square.stack.3d.up"
    }
  }
}

struct Readings {
  var cpu = -1
  var gpu = -1
  var peak = -1
  var available = true
  var missingKey: String?
  var valid: Bool { available && (10..<90).contains(peak) }
  var leader = "—"
  var key = "—"

  static func sample(_ read: (String) -> Double) -> Self {
    var result = Self()
    var best = -Double.infinity
    func group(_ name: String, _ keys: [String], idle: Bool = false) -> Int {
      var high = -1
      for key in keys {
        let t = read(key)
        if idle && (t == 40 || t < 10 || t.isNaN) { continue }
        guard (10...150).contains(t) else {
          result.available = false
          result.missingKey = result.missingKey ?? key
          continue
        }
        high = max(high, Int(ceil(t)))
        if t > best || (t == best && key < result.key) {
          best = t
          result.leader = name
          result.key = key
          result.peak = Int(ceil(t))
        }
      }
      return high
    }
    _ = group("Chip", ["TCMb", "TCMz"])
    let efficiency = group("CPU E", ["Te05", "Te0S"])
    // Idle clusters can report a fixed 40 or near-zero values.
    let performance = group("CPU P", ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0b", "Tp0e"], idle: true)
    result.cpu = max(efficiency, performance)
    result.gpu = group("GPU", ["Tg05", "Tg0S", "Tg0L", "Tg0e", "Tg1U", "Tg1k"])
    return result
  }
  subscript(_ source: Source) -> Int {
    switch source {
    case .peak: peak
    case .cpu: cpu
    case .gpu: gpu
    }
  }
  func smartSummary(_ source: Source) -> String {
    guard available, self[source] >= 0 else { return "Smart · \(source.rawValue) unavailable" }
    let input = Int(input(source))
    return input > self[source]
      ? "Smart · \(source.rawValue) \(self[source])° · Safety floor \(input)°"
      : "Smart · \(source.rawValue) \(self[source])°"
  }
  func input(_ source: Source) -> Double {
    // Limit how much a cooler selected group can lower cooling demand.
    Double(peak >= 80 ? peak : max(self[source], peak - 8))
  }
}

struct SensorMenu: View {
  @ObservedObject var fans: Fans
  var body: some View {
    Menu {
      ForEach(Source.allCases, id: \.self) { source in
        let temperature = fans.readings[source]
        Button {
          fans.setSource(source)
        } label: {
          Label(
            source.rawValue + (temperature < 0 ? "   —" : "   \(temperature)°C"),
            systemImage: source == fans.source ? "checkmark" : source.symbol)
        }.disabled(temperature < 0)
      }
      Divider()
      Text("Peak ≥80°C takes priority.")
    } label: {
      Label("Smart · \(fans.source.rawValue)", systemImage: fans.source.symbol)
        .font(.caption.weight(.medium)).fixedSize()
    }.menuStyle(.borderlessButton).fixedSize()
      .help("Choose Smart’s temperature source. The chart always shows the hottest sensor.")
  }
}

struct PeakLabel: View {
  let readings: Readings
  @Environment(\.accessibilityReduceMotion) var reduce
  var body: some View {
    Text("\(readings.leader) · \(readings.key)")
      .font(.system(size: 10, weight: .medium, design: .rounded))
      .foregroundStyle(.secondary)
      .lineLimit(1).minimumScaleFactor(0.9)
      .contentTransition(.opacity)
      .animation(reduce ? nil : .easeInOut(duration: 0.18), value: readings.key)
      .help("Hottest sensor now · E = efficiency, P = performance")
  }
}

struct ThermalValues: View {
  let readings: Readings
  let selected: Source
  let select: (Source) -> Void
  var compact = false
  @State private var hovered: Source?
  @Environment(\.accessibilityReduceMotion) private var reduce
  @Namespace private var highlight

  private func spokenLabel(_ label: String, value: Int, active: Bool) -> String {
    let temperature = value < 0 ? "unavailable" : "\(value) degrees Celsius"
    let selection = active ? ", selected for Smart" : ""
    return "\(label), \(temperature)\(selection)"
  }

  var body: some View {
    HStack(spacing: compact ? 2 : 5) {
      ForEach(Source.allCases, id: \.self) { source in
        let value = readings[source]
        let active = source == selected
        let tint: Color = value >= 90 ? .red : value >= 80 ? .orange : .teal
        let label = compact && source == .peak ? "Peak · \(readings.leader)" : source.rawValue
        let layout =
          compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        Button {
          select(source)
        } label: {
          layout {
            Text(value < 0 ? "—" : "\(value)°")
              .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
              .foregroundStyle(active || value >= 80 ? tint : .primary)
              .contentTransition(.numericText(value: Double(value)))
              .animation(reduce ? nil : .easeOut(duration: 0.16), value: value)
            Text(label)
              .font(.system(size: compact ? 8.5 : 10, weight: .medium))
              .foregroundStyle(active ? tint : .secondary)
              .contentTransition(.opacity)
              .animation(reduce ? nil : .easeInOut(duration: 0.16), value: label)
          }
          .lineLimit(1).minimumScaleFactor(0.85)
          .frame(width: compact ? (source == .peak ? 63 : 37) : 68, height: compact ? 28 : 21)
          .background {
            if hovered == source && !active {
              RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.09))
            }
            if active {
              RoundedRectangle(cornerRadius: 8)
                .fill(tint.opacity(0.16))
                .overlay(
                  RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.4), lineWidth: 0.7)
                )
                .matchedGeometryEffect(id: "source", in: highlight)
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(value < 0)
        .onHover { inside in
          withAnimation(reduce ? nil : .easeInOut(duration: 0.12)) {
            if inside { hovered = source } else if hovered == source { hovered = nil }
          }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityHint("Choose this temperature for Smart")
        .accessibilityLabel(spokenLabel(label, value: value, active: active))
        .help(
          source == .peak
            ? "Peak is the hottest chip, CPU or GPU sensor right now. \(readings.leader) · \(readings.key). Click to follow Peak."
            : "Click to have Smart follow the hottest \(source.rawValue) reading. Peak takes priority at 80°C."
        )
      }
    }.animation(reduce ? nil : .smooth(duration: 0.22), value: selected)
  }
}
