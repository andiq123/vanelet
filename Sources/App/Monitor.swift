import SwiftUI

private final class StripHost: NSHostingView<MonitorStrip> {
  private var hoverArea: NSTrackingArea?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if hoverArea == nil {
      let area = NSTrackingArea(
        rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self)
      addTrackingArea(area)
      hoverArea = area
    }
  }
  override func mouseEntered(with event: NSEvent) { rootView.position.hover(true) }
  override func mouseExited(with event: NSEvent) { rootView.position.hover(false) }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class StripPosition: ObservableObject {
  static let width: CGFloat = 346
  static let height: CGFloat = 34
  static let full: CGFloat = 146
  weak var panel: NSPanel?
  @Published var expanded = false
  @Published var above = false
  private let bounds: NSRect
  private let key: String
  private var anchor: NSPoint
  private var origin: NSPoint?
  private var pending: Task<Void, Never>?
  var editing = false
  init(bounds: NSRect, key: String) {
    self.bounds = bounds
    self.key = key
    let saved = UserDefaults.standard.array(forKey: key) as? [Double] ?? []
    let x = saved.count == 2 ? saved[0] : 0.5
    let y = saved.count == 2 ? saved[1] : 1
    anchor = NSPoint(
      x: bounds.minX + (bounds.width - Self.width) * min(1, max(0, x)),
      y: bounds.minY + (bounds.height - Self.height) * min(1, max(0, y)))
  }

  var frame: NSRect {
    let h = expanded ? Self.full : Self.height
    return NSRect(
      x: anchor.x.rounded(), y: (anchor.y - (above ? 0 : h - Self.height)).rounded(),
      width: Self.width, height: h)
  }

  func resize(_ show: Bool, animated: Bool = true) {
    guard expanded != show else { return }
    if show { above = anchor.y - bounds.minY < Self.full - Self.height }
    expanded = show
    if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = show ? 0.19 : 0.15
        ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        panel?.animator().setFrame(frame, display: true)
      }
    } else {
      panel?.setFrame(frame, display: true)
    }
  }

  func hover(_ inside: Bool) {
    pending?.cancel()
    guard origin == nil && !editing else { return }
    pending = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(inside ? 110 : 300))
      guard !Task.isCancelled, let self, self.origin == nil, !self.editing else {
        return
      }
      self.resize(inside)
    }
  }

  func move(_ delta: CGSize) {
    if origin == nil {
      pending?.cancel()
      origin = anchor
      resize(false, animated: false)
    }
    guard let origin else { return }
    anchor.x = min(bounds.maxX - Self.width, max(bounds.minX, origin.x + delta.width))
    anchor.y = min(bounds.maxY - Self.height, max(bounds.minY, origin.y - delta.height))
    panel?.setFrame(frame, display: true)
  }
  func finishMove() {
    guard origin != nil else { return }
    origin = nil
    if frame.contains(NSEvent.mouseLocation) { hover(true) }
    UserDefaults.standard.set(
      [
        (anchor.x - bounds.minX) / max(1, bounds.width - Self.width),
        (anchor.y - bounds.minY) / max(1, bounds.height - Self.height),
      ], forKey: key)
  }
}

struct MonitorStrip: View {
  @ObservedObject var fans: Fans
  @ObservedObject var position: StripPosition
  let toggleWindow: () -> Void
  let unpin: () -> Void
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var sliding = false
  @State private var dragStart: NSPoint?
  @State private var moved = false
  @Namespace private var indicator
  private var motion: Animation? { reduce ? nil : .easeInOut(duration: 0.17) }
  private var header: some View {
    HStack(spacing: 5) {
      windowHandle {
        if let countdown = fans.countdown {
          Image(systemName: "timer").foregroundStyle(.teal).frame(width: 14)
          VStack(spacing: 0) {
            Text("→ " + countdown.target).font(.system(size: 9, weight: .medium))
            Text("\(countdown.seconds)s").foregroundStyle(.teal)
              .contentTransition(reduce ? .identity : .numericText(countsDown: true))
          }.frame(width: 45)
        } else {
          Image(
            systemName: fans.systemActive
              ? (fans.cooling ? "hourglass" : fans.standby ? "arrow.triangle.2.circlepath" : Mode.auto.symbol) : fans.mode == .auto ? "exclamationmark.triangle" : (fans.smartCycle ? "arrow.triangle.2.circlepath" : fans.mode.symbol)
          )
          .foregroundStyle(.teal).frame(width: 14)
          Text(
            fans.systemActive
              ? "macOS" : fans.mode == .auto ? "Check" : fans.testing ? "Test" : fans.mode.rawValue
          )
          .frame(width: 45, alignment: .leading)
        }
      }.animation(motion, value: fans.countdown?.seconds)
      Divider().frame(height: 13)
      ThermalValues(
        readings: fans.readings, selected: fans.source, select: fans.setSource, compact: true)
      Divider().frame(height: 13)
      windowHandle {
        VStack(spacing: 0) {
          HStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { i in
              Text(fans.speeds[i] >= 0 ? String(fans.speeds[i]) : "—").fixedSize().frame(width: 35)
            }
          }
          HStack(spacing: 3) {
            Rotor(rpm: fans.speeds.max() ?? 0).frame(width: 24, height: 24).scaleEffect(0.39).frame(
              width: 10, height: 10)
            Text("RPM").font(.system(size: 8.5, weight: .medium)).foregroundStyle(.secondary)
              .fixedSize()
          }
        }
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(
          .secondary
        )
        .rotationEffect(.degrees(position.expanded != position.above ? 180 : 0))
        .animation(motion, value: position.expanded)
      }
    }.font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
      .lineLimit(1).frame(width: StripPosition.width, height: StripPosition.height)
  }

  private func windowHandle<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    HStack(spacing: 5, content: content).frame(height: StripPosition.height)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0).onChanged { _ in
          let now = NSEvent.mouseLocation
          if dragStart == nil { dragStart = now }
          guard let start = dragStart else { return }
          let delta = CGSize(width: now.x - start.x, height: start.y - now.y)
          if moved || hypot(delta.width, delta.height) > 3 {
            moved = true
            position.move(delta)
          }
        }.onEnded { _ in
          if moved { position.finishMove() } else { toggleWindow() }
          dragStart = nil
          moved = false
        }
      )
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        "Toggle Vanelet window, \(fans.status), fans \(fans.speeds[0]) and \(fans.speeds[1]) RPM"
      )
      .accessibilityAddTraits(.isButton).accessibilityAction { toggleWindow() }
  }

  private var controls: some View {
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
          }.disabled(item != .auto && !fans.ready && !(item == .smart && fans.canArm && fans.smartSwitching))
            .help("\(item.rawValue) · \(item.subtitle)")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }.animation(motion, value: fans.selectedMode)
      HStack(spacing: 6) {
        SpeedSlider(fans: fans, dragging: $sliding).controlSize(.small)
        Text(fans.mode == .auto ? "Auto" : "\(Int(fans.rpm)) RPM")
          .font(.caption.monospacedDigit()).frame(width: 74, alignment: .trailing)
      }
      HStack(spacing: 5) {
        VStack(alignment: .leading, spacing: 1) {
          Text(fans.standby || fans.countdown != nil ? fans.hint : fans.readings.smartSummary(fans.source))
            .font(.system(size: 11, weight: .medium)).monospacedDigit()
            .contentTransition(.opacity).animation(motion, value: fans.source)
            .help(fans.standby ? "Select macOS to stop switching." : "Smart uses at least Peak minus 8°C before smoothing.")
          Text("Peak = hottest sensor now · \(fans.readings.leader) (\(fans.readings.key))")
            .font(.system(size: 10)).foregroundStyle(.secondary)
            .contentTransition(.opacity).animation(motion, value: fans.readings.key)
        }.lineLimit(1).minimumScaleFactor(0.9)
        Spacer(minLength: 0)
        Button(action: unpin) { Image(systemName: "pin.slash").frame(width: 22, height: 20) }
          .help("Unpin from all displays").accessibilityLabel("Unpin monitors")
        Divider().frame(height: 14)
        QuitButton(quit: fans.quit)
      }.frame(height: 28)
    }.padding(.horizontal, 11).frame(height: StripPosition.full - StripPosition.height)
      .buttonStyle(.plain)
      .opacity(position.expanded ? 1 : 0).animation(motion, value: position.expanded)
      .allowsHitTesting(position.expanded).accessibilityHidden(!position.expanded)
      .onChange(of: sliding) {
        position.editing = sliding
        if !sliding { position.hover(position.frame.contains(NSEvent.mouseLocation)) }
      }
  }

  var body: some View {
    GeometryReader { geo in
      VStack(spacing: 0) {
        if position.above { controls }
        header
        if !position.above { controls }
      }.frame(
        width: geo.size.width, height: geo.size.height, alignment: position.above ? .bottom : .top
      )
      .clipped()
      .background {
        if opaque {
          RoundedRectangle(cornerRadius: 17).fill(Color(nsColor: .windowBackgroundColor))
        } else {
          RoundedRectangle(cornerRadius: 17).fill(.ultraThinMaterial)
        }
      }
      .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(0.14)))
      .contentShape(Rectangle())

    }
  }
}

@MainActor final class Monitors: ObservableObject {
  @Published var pinned = UserDefaults.standard.object(forKey: "pinMonitors") as? Bool ?? true
  private var panels: [NSPanel] = []
  private var controls: NSWindow?
  var makeWindow: (() -> NSWindow?)?
  private weak var fans: Fans?
  var raisedFromStrip = false

  func toggleWindow() {
    if let controls,
      (controls.isKeyWindow || raisedFromStrip) && !controls.isMiniaturized && controls.isVisible
    {
      raisedFromStrip = false
      controls.miniaturize(nil)
    } else {
      showControls()
    }
  }

  func showControls() {
    NSApp.activate()
    if controls == nil { controls = makeWindow?() }
    controls?.deminiaturize(nil)
    controls?.makeKeyAndOrderFront(nil)
    raisedFromStrip = controls != nil
  }

  func toggle() {
    pinned.toggle()
    UserDefaults.standard.set(pinned, forKey: "pinMonitors")
    if let fans { refresh(fans) }
  }

  func refresh(_ fans: Fans) {
    self.fans = fans
    for panel in panels {
      panel.orderOut(nil)
      panel.contentView = nil
    }
    panels.removeAll()
    guard pinned else { return }
    for screen in NSScreen.screens {
      let id =
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
        .uint32Value ?? 0
      let uuid = CGDisplayCreateUUIDFromDisplayID(id).takeRetainedValue()
      let key = "widget." + String(CFUUIDCreateString(nil, uuid))
      var visible = screen.visibleFrame.insetBy(dx: 6, dy: 6)
      visible.size.height =
        min(visible.maxY, screen.frame.maxY - screen.safeAreaInsets.top - 6) - visible.minY
      let position = StripPosition(bounds: visible, key: key)
      let strip = MonitorStrip(
        fans: fans, position: position, toggleWindow: { [weak self] in self?.toggleWindow() },
        unpin: { [weak self] in self?.toggle() })
      let host = StripHost(rootView: strip)
      host.sizingOptions = []
      let panel = NSPanel(
        contentRect: position.frame, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
      position.panel = panel
      panel.isReleasedWhenClosed = false
      panel.backgroundColor = .clear
      panel.isOpaque = false
      panel.hasShadow = true
      panel.hidesOnDeactivate = false
      panel.canHide = false
      panel.level = .statusBar
      panel.collectionBehavior = [
        .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
      ]
      panel.contentView = host
      panel.setFrame(position.frame, display: true)
      panel.orderFrontRegardless()
      panels.append(panel)
    }
  }
}
