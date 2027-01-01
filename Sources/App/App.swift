import Combine
import ServiceManagement
import SwiftUI

struct Rotor: NSViewRepresentable {
  let rpm: Int
  @Environment(\.accessibilityReduceMotion) var reduce
  func makeNSView(context: Context) -> NSView {
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
    host.wantsLayer = true
    let blade = CALayer()
    blade.frame = host.bounds
    let icon = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)?
      .withSymbolConfiguration(
        .init(pointSize: 36, weight: .medium).applying(.init(paletteColors: [.systemTeal])))
    blade.contents = icon?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    blade.contentsGravity = .resizeAspect
    host.layer?.addSublayer(blade)
    return host
  }
  func updateNSView(_ v: NSView, context: Context) {
    guard let layer = v.layer?.sublayers?.first else { return }
    if reduce || rpm <= 0 {
      layer.removeAnimation(forKey: "spin")
      return
    }
    let speed = Double(rpm) / 1800
    if let current = layer.animation(forKey: "spin"), abs(current.duration - 4 / speed) < 0.20 {
      return
    }
    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
    let start = (layer.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double) ?? 0
    spin.fromValue = start
    spin.toValue = start - 2 * Double.pi
    spin.duration = 4 / speed
    spin.repeatCount = .infinity
    layer.add(spin, forKey: "spin")
  }
}

struct History: View {
  let values: [Int]
  var body: some View {
    Canvas { context, size in
      let w = size.width / 60
      for (i, t) in values.enumerated() where t > 0 {
        let f = min(1, max(0.06, Double(t - 35) / 75))
        let height = size.height * f
        let box = CGRect(
          x: Double(60 - values.count + i) * w, y: size.height - height,
          width: w * 0.68, height: height)
        let color = t >= 90 ? Color.red : t >= 80 ? .orange : .teal
        context.fill(
          Path(roundedRect: box, cornerRadius: 1.6),
          with: .color(color.opacity(0.45 + 0.55 * Double(i + 1) / Double(values.count))))
      }
    }.frame(height: 38).accessibilityLabel("Peak temperature, last 30 seconds")
  }
}

struct SpeedSlider: View {
  @ObservedObject var fans: Fans
  @Binding var dragging: Bool
  @Environment(\.accessibilityReduceMotion) var reduce
  var body: some View {
    Slider(
      value: Binding(
        get: { min(7826, max(Double(fans.minimum), fans.rpm)) },
        set: { value in
          if fans.mode != .manual { fans.select(.manual) }
          if fans.mode == .manual { fans.rpm = value.rounded() }
        }), in: Double(min(7825, fans.minimum))...7826,
      onEditingChanged: { dragging = $0 }
    )
    .disabled(!fans.ready || fans.minimum >= 7826).tint(.teal)
    .accessibilityLabel("Set both fans in RPM")
    .animation(dragging || reduce ? nil : .easeInOut(duration: 0.22), value: fans.rpm)

  }
}

struct QuitButton: View {
  let quit: () -> Void
  @State private var hovering = false
  var body: some View {
    Button(action: quit) {
      Image(systemName: "power").font(.system(size: 12, weight: .semibold))
        .frame(width: 22, height: 22)
        .foregroundStyle(hovering ? Color.red : Color.secondary)
        .background(hovering ? Color.red.opacity(0.13) : Color.clear, in: Circle())
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .onHover { hovering = $0 }
      .help("Quit Vanelet and restore macOS control (⌘Q)")
      .accessibilityLabel("Quit Vanelet")
  }
}

struct Panel: View {
  @StateObject private var fans = Fans()
  @StateObject private var monitors = Monitors()
  @Namespace private var selection
  @State private var hovered: Mode?
  @State private var dragging = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  private let timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
  private var thermal: Color { fans.thermalColor }
  private var motion: Animation? { reduce ? nil : .easeInOut(duration: 0.22) }
  var body: some View {
    VStack(spacing: 14) {
      HStack {
        if let icon = NSImage(named: "Vanelet") {
          Image(nsImage: icon).resizable().frame(width: 34, height: 34).accessibilityHidden(true)
        }
        Text("Vanelet").font(.title2.bold())
        Spacer()
        Label(fans.status, systemImage: fans.authorized ? "lock.open.fill" : "circle.fill")
          .font(.callout.weight(.medium)).foregroundStyle(
            fans.temperature >= 90 ? Color.orange : .teal)
        Button {
          monitors.toggle()
        } label: {
          Image(systemName: monitors.pinned ? "pin.fill" : "pin").foregroundStyle(
            monitors.pinned ? Color.teal : .primary)
        }
        .buttonStyle(.borderless)
        .help(
          monitors.pinned
            ? "Unpin from all displays" : "Pin live readings to the top of every display"
        )
        .accessibilityLabel(monitors.pinned ? "Unpin monitors" : "Pin monitors")
        .keyboardShortcut("p", modifiers: [.command, .shift])
        QuitButton(quit: fans.quit)
      }
      HStack(spacing: 16) {
        VStack(alignment: .leading, spacing: 4) {
          Label("Peak", systemImage: "thermometer.medium").foregroundStyle(.secondary).font(
            .caption)
          Text(fans.temperature > 0 ? "\(fans.temperature)°C" : "—")
            .font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(thermal)
            .monospacedDigit().contentTransition(.numericText(value: Double(fans.temperature)))
            .animation(motion, value: fans.temperature)
          PeakLabel(readings: fans.readings)
        }.frame(width: 91, alignment: .leading)
        VStack(alignment: .leading, spacing: 3) {
          ThermalValues(readings: fans.readings, selected: fans.source, select: fans.setSource)
          History(values: fans.history)
          HStack {
            SensorMenu(fans: fans)
            Spacer()
            Text("30s")
          }.font(.caption2).foregroundStyle(.secondary)
        }
      }.padding(12).background(thermal.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        .animation(motion, value: thermal)
        .help("Peak across chip, CPU and GPU readings. All overrides end at 90°C.")
      HStack(spacing: 10) {
        ForEach(0..<2, id: \.self) { i in
          VStack(alignment: .leading, spacing: 7) {
            HStack {
              Rotor(rpm: fans.speeds[i]).frame(width: 24, height: 24).accessibilityHidden(true)
              Text("Fan \(i+1)").font(.headline)
              Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
              Text(fans.speeds[i] >= 0 ? "\(fans.speeds[i])" : "—")
                .font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
              Text("RPM").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(max(0, min(7826, fans.speeds[i]))), total: 7826)
              .tint(.teal).animation(motion, value: fans.speeds[i] / 100)
            Text(fans.targets[i] >= 0 ? "Target  \(fans.targets[i]) RPM" : "Target unavailable")
              .monospacedDigit().font(.caption).foregroundStyle(.secondary)
          }.padding(12).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        }
      }
      HStack(spacing: 5) {
        ForEach(Mode.allCases, id: \.self) { option in
          let selected = fans.mode == option
          Button {
            withAnimation(motion) { fans.select(option) }
          } label: {
            VStack(spacing: 3) {
              Image(systemName: option.symbol).font(.system(size: 17, weight: .medium))
              Text(option.rawValue).font(.callout.weight(.medium))
              Text(option.subtitle).font(.caption).foregroundStyle(
                selected ? .white.opacity(0.94) : .secondary)
            }.frame(maxWidth: .infinity, minHeight: 66)
              .foregroundStyle(selected ? Color.white : Color.primary)
              .background {
                RoundedRectangle(cornerRadius: 11).fill(
                  Color.secondary.opacity(hovered == option ? 0.2 : 0.1))
                if selected {
                  RoundedRectangle(cornerRadius: 11)
                    .fill(Color(red: 0.01, green: 0.46, blue: 0.49).gradient)
                    .matchedGeometryEffect(id: "selection", in: selection)
                }
              }
              .onHover { inside in
                withAnimation(motion) { hovered = inside ? option : nil }
              }
              .contentShape(Rectangle())
          }.buttonStyle(.plain).disabled(option != .auto && !fans.ready)
            .accessibilityLabel("\(option.rawValue), \(option.subtitle)")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }.animation(motion, value: fans.mode)
      HStack {
        Text("Both fans").font(.callout)
        SpeedSlider(fans: fans, dragging: $dragging)
        Text(fans.mode == .auto ? "Auto" : "\(Int(fans.rpm)) RPM").monospacedDigit().font(
          .callout.weight(.medium)
        ).frame(width: 82, alignment: .trailing)
          .contentTransition(.numericText())
          .animation(dragging ? nil : motion, value: fans.rpm)
      }
      HStack {
        Text(fans.hint).font(.caption).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
        Spacer()
        if !fans.busy && !fans.serviceEnabled {
          Button {
            fans.authorize()
          } label: {
            Label("Enable", systemImage: "lock.open")
          }
        } else {
          Button {
            fans.select(.boost, test: true)
          } label: {
            Label("6s test", systemImage: "timer")
          }
          .disabled(!fans.ready || fans.mode != .auto || fans.minimum > 7226)
          .help("Increase both fans 600 RPM above the faster starting speed for six seconds.")
        }
      }.frame(minHeight: 32).animation(motion, value: fans.hint)
    }.padding(18).frame(width: 420)
      .onReceive(timer) { _ in fans.tick() }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
      ) { _ in fans.systemSleep() }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
      ) { _ in fans.systemSleep() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification))
    { _ in fans.closeSession() }
      .onReceive(
        NotificationCenter.default.publisher(
          for: NSApplication.didChangeScreenParametersNotification)
      ) { _ in monitors.refresh(fans) }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) {
        event in
        if let window = event.object as? NSWindow, !(window is NSPanel) {
          monitors.controls = window
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
      ) { _ in monitors.raisedFromStrip = false }
      .onChange(of: monitors.pinned) { monitors.refresh(fans) }
      .onAppear {
        fans.tick()
        monitors.controls = NSApp.windows.first { $0.title == "Vanelet" && !($0 is NSPanel) }
        monitors.refresh(fans)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) {
        event in
        guard let window = event.object as? NSWindow, window === monitors.controls else { return }
        fans.quit()
      }
  }
}
final class Delegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    if let icon = NSImage(named: "Vanelet") { NSApp.applicationIconImage = icon }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
@main enum Entry {
  @MainActor static func main() {
    switch CommandLine.arguments.dropFirst().first {
    case "--check-helper": exit(FanService.check() ? 0 : 1)
    case "--remove-helper":
      do {
        try FanService.daemon.unregister()
      } catch {
        print(error)
        exit(1)
      }
    case "--setup-helper":
      do {
        try FanService.register()
        print("Fan service status: \(FanService.daemon.status.rawValue)")
        if !FanService.enabled { SMAppService.openSystemSettingsLoginItems() }
      } catch {
        print(error)
        exit(1)
      }
    default: Vanelet.main()
    }
  }
}

struct Vanelet: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  var body: some Scene {
    Window("Vanelet", id: "fans") { Panel() }
      .windowResizability(.contentSize)
  }
}
