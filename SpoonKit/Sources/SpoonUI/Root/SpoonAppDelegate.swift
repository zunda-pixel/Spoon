public import AppKit
import SpoonCore

/// Owns the windows and the single AppModel shared with App Intents.
@MainActor
public final class SpoonAppDelegate: NSObject, NSApplicationDelegate {
  let model = AppModel()
  private var windows: [RepositoryWindowController] = []
  private lazy var updates = SoftwareUpdateWindow(updater: model.updater)
  private var launchURLs: [URL] = []
  private var launched = false

  public override init() { super.init() }

  var current: RepositoryWindowController? {
    NSApp.keyWindow?.windowController as? RepositoryWindowController
  }

  var repository: RepositoryContext? { current?.workspace?.context }

  public func applicationWillFinishLaunching(_ notification: Notification) {
    installMainMenu()
  }

  public func applicationDidFinishLaunching(_ notification: Notification) {
    launched = true
    // Never interpret arguments passed to AppKit by Xcode or Launch Services
    // (such as "-NS… YES") as repository paths.
    if let path = CommandLine.arguments.dropFirst().first, !path.hasPrefix("-") {
      launchURLs.append(URL(filePath: path, directoryHint: .isDirectory))
    }
    if launchURLs.isEmpty && windows.isEmpty { newWindow() }
    for url in launchURLs { open(url) }
    launchURLs.removeAll()

    trackUI { [weak self] in
      guard let self, let url = self.model.takeExternalOpenRequest() else { return }
      self.open(url)
    }
    trackUI { [weak self] in
      guard let self, self.model.updater.availableRelease != nil else { return }
      self.showUpdates()
    }
    Task { await model.updater.checkAtLaunchIfNeeded() }
  }

  public func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls where url.isFileURL {
      if launched { open(url) } else { launchURLs.append(url) }
    }
  }

  public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
    -> Bool
  {
    if windows.isEmpty { newWindow() }
    return true
  }

  public func applicationDidBecomeActive(_ notification: Notification) {
    for controller in windows {
      if let model = controller.workspace?.context.model {
        Task { await model.fetchAutomatically() }
      }
    }
  }

  @discardableResult
  func newWindow(tabOf parent: NSWindow? = nil) -> RepositoryWindowController {
    let controller = RepositoryWindowController(appDelegate: self)
    windows.append(controller)
    if let parent, let tab = controller.window {
      parent.addTabbedWindow(tab, ordered: .above)
    }
    controller.showWindow(nil)
    return controller
  }

  func closed(_ controller: RepositoryWindowController) {
    windows.removeAll { $0 === controller }
  }

  func open(_ url: URL) {
    let preferred = current
    Task { [weak preferred] in
      do {
        let repo = try await model.openRepository(at: url)
        show(repo, in: preferred)
      } catch {
        let host = preferred ?? current ?? newWindow()
        host.window?.message("Could Not Open Repository", error.localizedDescription)
      }
    }
  }

  func show(_ repo: Repository, in preferred: RepositoryWindowController? = nil) {
    if let existing = windows.first(where: { $0.requestedID == repo.id }) {
      existing.showWindow(nil)
      return
    }
    let controller = preferred ?? current
    let destination = controller?.requestedID == nil ? controller ?? newWindow() : newWindow()
    destination.load(repo)
  }

  func showUpdates() {
    updates.showWindow(nil)
    updates.window?.makeKeyAndOrderFront(nil)
  }

  func chooseRepository() {
    let host = current ?? newWindow()
    host.window?.chooseFolder("Open Repository") { [weak self] url in self?.open(url) }
  }

  func createRepository(clone: Bool) {
    let host = current ?? newWindow()
    RepositoryCreation.show(clone: clone, app: model, on: host.window) {
      [weak self, weak host] repo in
      self?.show(repo, in: host)
    }
  }
}
