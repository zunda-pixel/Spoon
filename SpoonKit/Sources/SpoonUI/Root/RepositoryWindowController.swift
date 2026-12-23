import AppKit
import Observation
import OrderedCollections
import SpoonCore

/// One instance per window or tab. Worktree switches only replace the
/// displayed workspace after the next model has loaded successfully.
final class RepositoryWindowController: NSWindowController, NSWindowDelegate {
  private weak var appDelegate: SpoonAppDelegate?
  private(set) var requestedID: Repository.ID?
  private(set) var workspace: WorkspaceController?
  private var models: OrderedDictionary<Repository.ID, RepositoryModel> = [:]
  private let navigation = NavigationStateCache()
  private let expansion = SidebarExpansionState()
  private var loadTask: Task<Void, Never>?
  private var toolbar: RepositoryToolbar?

  init(appDelegate: SpoonAppDelegate) {
    self.appDelegate = appDelegate
    let welcome = WelcomeController(owner: appDelegate)
    let window = NSWindow(contentViewController: welcome)
    window.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
    window.tabbingIdentifier = "SpoonRepository"
    window.title = "Spoon"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.contentMinSize = NSSize(width: 640, height: 420)
    window.isReleasedWhenClosed = false
    window.center()
    super.init(window: window)
    window.delegate = self
  }

  required init?(coder: NSCoder) { fatalError() }

  override func newWindowForTab(_ sender: Any?) { appDelegate?.newWindow(tabOf: window) }

  func windowWillClose(_ notification: Notification) {
    loadTask?.cancel()
    for model in models.values { model.stopWatching() }
    appDelegate?.closed(self)
  }

  func switchWorktree(to url: URL) {
    let repo = Repository(rootURL: url)
    guard repo.id != requestedID else { return }
    guard FileManager.default.fileExists(atPath: url.appending(path: ".git").path) else {
      window?.message("Could Not Switch Worktree", "The worktree no longer exists at \(url.path).")
      return
    }
    load(repo)
  }

  func load(_ repository: Repository) {
    guard let appDelegate else { return }
    let app = appDelegate.model
    requestedID = repository.id
    loadTask?.cancel()
    let cached = models[repository.id]
    if workspace == nil {
      window?.title = repository.name
      window?.contentView = centered(spinner())
    } else {
      workspace?.context.isSwitching = true
    }
    loadTask = Task { [weak self] in
      do {
        let model: RepositoryModel
        if let cached {
          model = cached
        } else {
          model = try await app.makeRepositoryModel(for: repository)
        }
        await model.refreshGitState()
        guard !Task.isCancelled else { return }
        if let self, workspace != nil, let error = model.lastErrorMessage, model.status == nil {
          requestedID = workspace?.context.model.repository.id
          workspace?.context.isSwitching = false
          window?.message("Could Not Switch Worktree", error)
          return
        }
        self?.display(model, app: app)
        await model.syncPullRequests()
        if !Task.isCancelled, cached == nil { await model.fetchAutomatically() }
      } catch {
        guard !Task.isCancelled, let self else { return }
        requestedID = workspace?.context.model.repository.id
        workspace?.context.isSwitching = false
        if workspace == nil, let appDelegate = self.appDelegate {
          window?.contentViewController = WelcomeController(owner: appDelegate)
        }
        window?.message("Could Not Open Repository", error.localizedDescription)
      }
    }
  }

  private func display(_ model: RepositoryModel, app: AppModel) {
    guard let window else { return }
    workspace?.context.model.stopWatching()
    // A completion in an old worktree must not present a sheet in the new one.
    workspace?.context.controller = nil
    let id = model.repository.id
    models.removeValue(forKey: id)
    models[id] = model
    while models.count > 6 {
      let (evictedID, evicted) = models.removeFirst()
      evicted.stopWatching()
      navigation.remove(evictedID)
    }
    let context = RepositoryContext(
      model: model, navigation: navigation.state(for: id), controller: self)
    let next = WorkspaceController(context: context, expansion: expansion)
    let first = workspace == nil
    let widths = workspace?.columnWidths
    let collapsed = workspace?.splitViewItems.first?.isCollapsed == true
    workspace = next
    let oldFrame = window.frame
    window.contentViewController = next
    window.title = model.worktrees.first(where: \.isMain)?.name ?? model.repository.name
    window.subtitle = id
    window.representedURL = model.repository.rootURL
    window.titleVisibility = .visible
    window.titlebarAppearsTransparent = false
    window.toolbarStyle = .unified
    let bar = RepositoryToolbar(context: context, updater: app.updater) { [weak appDelegate] in
      appDelegate?.showUpdates()
    }
    toolbar = bar
    window.toolbar = bar.toolbar
    bar.start()
    window.contentMinSize = NSSize(width: 960, height: 520)
    if first, window.tabbedWindows?.count ?? 1 <= 1 {
      let visible =
        (window.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
      window.setContentSize(
        NSSize(width: min(1400, visible.width * 0.94), height: min(860, visible.height * 0.9)))
      window.center()
      window.setFrameAutosaveName("Repository-\(id)")
    } else {
      window.setFrame(oldFrame, display: true)
    }
    next.applyWidths(widths, collapsed: collapsed)
    model.startWatching()
    next.start()
  }
}

/// All commands and screens for one worktree refer to the same context.
/// The owning window stays weak so closing a tab releases the entire tree.
@MainActor
@Observable final class RepositoryContext {
  let model: RepositoryModel
  let navigation: RepositoryNavigationState
  weak var controller: RepositoryWindowController?
  var window: NSWindow? { controller?.window }
  var isSwitching = false {
    didSet { controller?.window?.toolbar?.validateVisibleItems() }
  }
  var busy: Bool { model.isBusy || isSwitching }
  var canMutate: Bool { !busy && !model.isSequencing }

  init(
    model: RepositoryModel, navigation: RepositoryNavigationState,
    controller: RepositoryWindowController?
  ) {
    self.model = model
    self.navigation = navigation
    self.controller = controller
    navigation.showSheet = { [weak self] in self?.present($0) }
  }

  func openWorktree(_ url: URL) { controller?.switchWorktree(to: url) }

  func confirmForcePush() {
    window?.confirm(
      "Force push \(model.currentBranch?.name ?? "the current branch")?",
      "This rewrites the remote branch history. The push will be refused if the remote changed since your last fetch.",
      action: "Force Push with Lease"
    ) { [model] in Task { await model.push(force: true) } }
  }

  func confirmAbort() {
    guard let state = model.sequencerState else { return }
    window?.confirm(
      "Abort \(state.kind.title)?",
      "All progress from this operation will be discarded and the branch restored.",
      action: "Abort \(state.kind.title)"
    ) { [model] in Task { await model.abortSequencer() } }
  }
}

extension SequencerState.Kind {
  var title: String {
    switch self {
    case .rebase: "Rebase"
    case .cherryPick: "Cherry-Pick"
    case .revert: "Revert"
    case .merge: "Merge"
    case .applyingPatches: "Patch Application"
    }
  }
}

class RepositoryController: NSViewController {
  let context: RepositoryContext
  var model: RepositoryModel { context.model }
  var navigation: RepositoryNavigationState { context.navigation }

  init(_ context: RepositoryContext) {
    self.context = context
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }
}
