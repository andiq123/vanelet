import Foundation
import ServiceManagement

enum FanService {
  static let daemon = SMAppService.daemon(plistName: "local.vanelet.controller.plist")
  static var enabled: Bool { daemon.status == .enabled }

  static func register() throws {
    switch daemon.status {
    case .notRegistered, .notFound:
      do { try daemon.register() } catch {
        // macOS may register the service but report EPERM pending user approval.
        guard daemon.status == .requiresApproval || enabled else { throw error }
      }
    default: break
    }
  }

  // This diagnostic never requests a fan override. Only a signed copy of
  // Vanelet can authenticate, so a separate unsigned test client won't work.
  static func check() -> Bool {
    guard enabled else {
      print("Fan service status: \(daemon.status.rawValue)")
      return false
    }
    let fd = connect_controller()
    guard fd >= 0 else {
      print("Controller unavailable or already in use.")
      return false
    }
    defer { close(fd) }
    for _ in 0..<50 {
      var event: CChar = 0
      guard serve_ui(fd, 0, &event) else { break }
      if event == 63 {
        print("Signed fan controller connected. Auto only.")
        return true
      }
      Thread.sleep(forTimeInterval: 0.1)
    }
    print("No heartbeat from the controller.")
    return false
  }
}
