import SwiftUI

struct CompactControls: View {
  let fans: Fans
  @Binding var sliding: Bool
  @Environment(\.accessibilityReduceMotion) private var reduce
  @Namespace private var indicator

  var body: some View {
    let motion: Animation? = reduce ? nil : .easeInOut(duration: 0.17)
    VStack(spacing: 5) {
      HStack(spacing: 3) {
        ForEach(Mode.allCases, id: \.self) { item in
          let selected = fans.selectedMode == item
          Button {
            fans.select(item)
          } label: {
            VStack(spacing: 2) {
              Image(systemName: item.symbol).font(.system(size: 13, weight: .medium))
              Text(item == .auto ? "macOS" : item.rawValue).font(.system(size: 10, weight: .medium))
            }.frame(maxWidth: .infinity, minHeight: 36)
              .foregroundStyle(selected ? .white : Color.primary)
              .background {
                if selected {
                  RoundedRectangle(cornerRadius: 9).fill(
                    Color(red: 0.01, green: 0.45, blue: 0.48).gradient
                  ).matchedGeometryEffect(id: "mode", in: indicator)
                } else {
                  RoundedRectangle(cornerRadius: 9).fill(.secondary.opacity(0.10))
                }
              }.contentShape(Rectangle())
          }.disabled(!fans.canSelect(item))
            .help("\(item.rawValue) · \(item.subtitle)")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }.animation(motion, value: fans.selectedMode)
      HStack(spacing: 6) {
        SpeedSlider(fans: fans, dragging: $sliding).controlSize(.small)
        Text(fans.mode == .auto ? "Auto" : "\(Int(fans.rpm)) RPM")
          .font(.caption.monospacedDigit()).frame(width: 74, alignment: .trailing)
      }
    }.buttonStyle(.plain)
  }
}

struct SmartReason: View {
  let fans: Fans
  @Environment(\.accessibilityReduceMotion) private var reduce

  var body: some View {
    let active = fans.mode == .smart
    HStack(spacing: 5) {
      if active {
        Image(systemName: fans.scenario.symbol).foregroundStyle(fans.thermalColor)
          .frame(width: 14).accessibilityHidden(true)
      }
      Text(active ? fans.scenario.reason : fans.hint)
    }
    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
    .contentTransition(.opacity)
    .animation(reduce ? nil : .easeInOut(duration: 0.18), value: active ? fans.scenario : nil)
    .help(active ? fans.readings.smartSummary(fans.source) + ". Target change, measured fan speeds may lag." : fans.hint)
  }
}

struct QuickPanel: View {
  @ObservedObject var app: Delegate
  let fans: Fans
  @ObservedObject var monitors: Monitors
  let openWindow: () -> Void
  @State private var explainPeak = false
  @State private var settings = false
  @State private var sliding = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  private var motion: Animation? { reduce ? nil : .easeInOut(duration: 0.18) }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 9) {
        Button(action: openWindow) {
          Label("Vanelet", systemImage: "macwindow").font(.headline)
        }.help("Open Vanelet")
        Spacer()
        Button(action: monitors.toggle) {
          Image(systemName: monitors.pinned ? "pin.fill" : "pin")
            .foregroundStyle(monitors.pinned ? Color.teal : .primary)
        }.help("Toggle floating monitors").accessibilityLabel("Floating monitors")
          .accessibilityValue(monitors.pinned ? "Shown" : "Hidden")
        Button { withAnimation(motion) { settings.toggle() } } label: {
          Image(systemName: settings ? "checkmark.circle.fill" : "gearshape")
            .foregroundStyle(settings ? Color.teal : .primary)
        }.help(settings ? "Back to controls" : "Settings")
          .accessibilityLabel(settings ? "Back to controls" : "Settings")
          .keyboardShortcut(",", modifiers: .command)
        QuitButton(quit: fans.quit)
      }.buttonStyle(.borderless).padding(.horizontal, 14).padding(.vertical, 9)
      Divider()
      if settings {
        SettingsContent(app: app, fans: fans)
      } else {
        controls
      }
    }.frame(width: 298).fixedSize(horizontal: false, vertical: true)
  }

  private var controls: some View {
    VStack(spacing: 10) {
      HStack(spacing: 6) {
        Image(systemName: fans.countdown != nil ? "timer" : "thermometer.medium")
        Text(fans.status).fontWeight(.semibold)
          .contentTransition(.opacity)
          .animation(motion, value: fans.status)
        Spacer(minLength: 2)
        Button {
          withAnimation(motion) { explainPeak.toggle() }
        } label: {
          HStack(spacing: 4) {
            PeakLabel(readings: fans.readings)
            Image(systemName: explainPeak ? "info.circle.fill" : "info.circle")
          }.font(.caption).foregroundStyle(Color.secondary)
        }.buttonStyle(.plain)
          .accessibilityLabel("Explain Peak, " + fans.readings.peakLabel)
          .accessibilityValue(explainPeak ? "Expanded" : "Collapsed")
      }.foregroundStyle(fans.thermalColor).lineLimit(1).minimumScaleFactor(0.85)
      if explainPeak {
        Text(fans.readings.peakHelp).font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .transition(.opacity)
      }
      ThermalValues(readings: fans.readings, selected: fans.source, select: fans.setSource, spread: true)
      HStack(spacing: 10) {
        ForEach(0..<2, id: \.self) { i in
          HStack(spacing: 4) {
            Rotor(rpm: fans.speeds[i]).frame(width: 24, height: 24).scaleEffect(0.65)
            Text(fans.speeds[i] >= 0 ? String(fans.speeds[i]) : "—")
              .font(.system(size: 17, weight: .semibold, design: .rounded))
            Text("RPM").font(.caption2).foregroundStyle(.secondary)
          }.frame(maxWidth: .infinity).padding(.vertical, 4)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .combine).accessibilityLabel("Fan \(i + 1)")
            .accessibilityValue(fans.speeds[i] < 0 ? "Unavailable" : "\(fans.speeds[i]) RPM")
            .help("Fan \(i + 1) · Target \(fans.targets[i]) RPM")
        }
      }
      CompactControls(fans: fans, sliding: $sliding)
      SmartReason(fans: fans)
        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
      Divider()
      HStack {
        Toggle(isOn: Binding(get: { fans.smartSwitching }, set: fans.setSwitching)) {
          Text("Smart switching").frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).tint(.teal).disabled(!fans.canToggleSwitching)
        if !fans.busy && !fans.serviceEnabled {
          Button("Enable") { fans.authorize() }
        } else if fans.selectedMode == .auto {
          Button("6s test") { fans.select(.boost, test: true) }
            .disabled(!fans.ready || fans.minimum > 7226)
        }
      }.controlSize(.small)
    }.padding(14).monospacedDigit()
  }
}
