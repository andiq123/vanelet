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

struct Readings: Equatable {
  var cpu = -1
  var gpu = -1
  var peak = -1
  var available = true
  var missingKey: String?
  var valid: Bool { available && (10..<90).contains(peak) }
  var leader = "—"
  var key = "—"

  var peakName: String {
    switch key {
    case "TCMz": "CPU die max*"
    case "TCMb": "CPU die avg*"
    default: leader
    }
  }

  var peakLabel: String { available && peak >= 0 ? "\(peakName) · \(key)" : "—" }

  var peakHelp: String {
    guard available, peak >= 0 else { return "Peak unavailable" }
    let detail = switch key {
    case "TCMz": "* TCMz likely reports the hottest point on the CPU die."
    case "TCMb": "* TCMb likely reports the CPU die average."
    case _ where leader == "CPU E": "\(key) is an efficiency core reading."
    case _ where leader == "CPU P": "\(key) is a performance core reading."
    default: "\(key) is a \(leader) reading."
    }
    return "Peak is the highest current reading across up to 16 sensors. " + detail
      + (leader == "Chip" ? " Apple hasn’t confirmed this mapping." : "")
      + " CPU cores and GPU each show the highest reading in their own group."
  }

  init() {}

  init(_ data: Telemetry) {
    cpu = Int(data.cpu)
    gpu = Int(data.gpu)
    peak = Int(data.peak)
    available = data.missing == nil
    missingKey = data.missing.map { String(cString: $0) }
    leader = String(cString: data.leader)
    key = String(cString: data.key)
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
    // Gradually prioritize the hottest sensor from 72°C through 80°C.
    let gap = min(8, max(0, 80 - peak))
    return Double(max(self[source], peak - gap))
  }
}

struct SensorMenu: View {
  let fans: Fans
  var body: some View {
    Menu {
      ForEach(Source.allCases, id: \.self) { source in
        let temperature = fans.readings[source]
        Button {
          fans.setSource(source)
        } label: {
          Label(
            (source == .cpu ? "CPU cores" : source.rawValue) + (temperature < 0 ? "   —" : "   \(temperature)°C"),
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
    Text(readings.peakLabel)
      .font(.system(size: 10, weight: .medium, design: .rounded))
      .foregroundStyle(.secondary)
      .lineLimit(1).minimumScaleFactor(0.9)
      .contentTransition(.opacity)
      .animation(reduce ? nil : .easeInOut(duration: 0.18), value: readings.key)
      .help(readings.peakHelp)
  }
}

struct ThermalValues: View {
  let readings: Readings
  let selected: Source
  let select: (Source) -> Void
  var compact = false
  var spread = false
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
        let label = switch source {
        case .peak where compact: readings.leader == "Chip" ? "Peak · CPU*" : "Peak · \(readings.leader)"
        case .cpu: compact ? "Cores" : "CPU cores"
        default: source.rawValue
        }
        let layout =
          compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        Button {
          select(source)
        } label: {
          layout {
            Text(value < 0 ? "—" : "\(value)°")
              .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
              .foregroundStyle(active || value >= 80 ? tint : .primary)
            Text(label)
              .font(.system(size: compact ? 8.5 : 10, weight: .medium))
              .foregroundStyle(active ? tint : .secondary)
              .contentTransition(.opacity)
              .animation(reduce ? nil : .easeInOut(duration: 0.16), value: label)
          }
          .lineLimit(1).minimumScaleFactor(0.85)
          .frame(width: compact ? (source == .peak ? 63 : 37) : (spread ? 86 : source == .cpu ? 78 : 63), height: compact || spread ? 28 : 21)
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
        .accessibilityHint(source == .peak ? readings.peakHelp + " Choose Peak for Smart." : "Choose this temperature for Smart")
        .accessibilityLabel(spokenLabel(label, value: value, active: active))
        .help(
          source == .peak
            ? readings.peakHelp + " Click to follow Peak."
            : "Click to have Smart follow the hottest \(source.rawValue) reading. Peak takes priority at 80°C."
        )
      }
    }.animation(reduce ? nil : .smooth(duration: 0.22), value: selected)
  }
}
