import AppKit
import SpoonUI

@main
struct SpoonApp {
  static func main() {
    let application = NSApplication.shared
    let delegate = SpoonAppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { application.run() }
  }
}
