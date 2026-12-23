import AppKit
import Observation

@MainActor
@Observable
final class SidebarVisibility {
  static let shared = SidebarVisibility()
  private static let reflogKey = "sidebar.showsReflog"
  private static let pullKey = "sidebar.showsPullRequests"
  var reflog = UserDefaults.standard.object(forKey: reflogKey) as? Bool ?? true {
    didSet { UserDefaults.standard.set(reflog, forKey: Self.reflogKey) }
  }
  var pullRequests = UserDefaults.standard.object(forKey: pullKey) as? Bool ?? true {
    didSet { UserDefaults.standard.set(pullRequests, forKey: Self.pullKey) }
  }

  func addOptions(to menu: NSMenu) {
    menu.group("Show in Sidebar") { menu in
      menu.command(
        "Reflog", checked: reflog,
        validate: { [self] item in
          item.state = reflog ? .on : .off
          return true
        }
      ) { [self] in reflog.toggle() }
      menu.command(
        "Pull Requests", checked: pullRequests,
        validate: { [self] item in
          item.state = pullRequests ? .on : .off
          return true
        }
      ) { [self] in pullRequests.toggle() }
    }
  }
}
