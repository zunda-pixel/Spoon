import AppKit
import SpoonCore

/// The split view owns resizing and sidebar behavior. Only replace a column
/// when its destination changes, preserving first responder and scroll state.
final class WorkspaceController: NSViewController {
  let context: RepositoryContext
  let split = NSSplitViewController()
  var splitView: NSSplitView { split.splitView }
  var splitViewItems: [NSSplitViewItem] { split.splitViewItems }
  let sidebar: SidebarController
  private let content = ColumnController()
  private let detail = ColumnController()
  private let progress = NSProgressIndicator()
  private var showing: Section?
  private var selection: Detail?
  private var savedContentWidth: CGFloat?

  struct ColumnWidths {
    let sidebar: CGFloat
    let content: CGFloat
  }

  var columnWidths: ColumnWidths {
    ColumnWidths(
      sidebar: sidebar.view.frame.width, content: savedContentWidth ?? content.view.frame.width)
  }

  private enum Section: Equatable {
    case changes, history, reflog, pullRequests
    case remote(String)
    case stash(Stash)
  }

  private enum Detail: Equatable {
    case empty
    case files(Set<RepositoryModel.FileSelection>)
    case commit(ObjectID)
    case pull(PullRequest)
  }

  init(context: RepositoryContext, expansion: SidebarExpansionState) {
    self.context = context
    sidebar = SidebarController(context, expansion: expansion)
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func loadView() {
    view = NSView(frame: NSRect(x: 0, y: 0, width: 1320, height: 780))
    addChild(split)
    split.splitView.isVertical = true
    split.splitView.dividerStyle = .thin
    let source = NSSplitViewItem(sidebarWithViewController: sidebar)
    source.minimumThickness = 210
    source.maximumThickness = 420
    source.canCollapse = true
    source.preferredThicknessFraction = 0.2
    source.holdingPriority = .defaultLow + 10
    let center = NSSplitViewItem(viewController: content)
    center.minimumThickness = 320
    center.holdingPriority = .defaultLow + 1
    let inspector = NSSplitViewItem(viewController: detail)
    inspector.minimumThickness = 350
    split.splitViewItems = [source, center, inspector]
    split.view.pin(to: view)
    progress.style = .bar
    progress.controlSize = .mini
    progress.isIndeterminate = true
    progress.isDisplayedWhenStopped = false
    progress.setAccessibilityLabel("Repository operation in progress")
    view.addSubview(progress)
  }

  func applyWidths(_ widths: ColumnWidths?, collapsed: Bool) {
    view.layoutSubtreeIfNeeded()
    let width = splitView.bounds.width
    let first = widths?.sidebar ?? min(252, width * 0.22)
    let second = widths?.content ?? max(344, width * 0.34)
    // AppKit holds each column's thickness while the preceding divider
    // moves. Settle the sidebar before positioning the second divider.
    splitView.setPosition(first, ofDividerAt: 0)
    view.layoutSubtreeIfNeeded()
    let start = splitView.convert(content.view.bounds, from: content.view).minX
    splitView.setPosition(start + second, ofDividerAt: 1)
    splitViewItems.first?.isCollapsed = collapsed
  }

  // Remotes and stashes have a complete view of their own. Preserve the
  // user's column width when returning to a list with a separate detail.
  private func setDetailHidden(_ hidden: Bool) {
    guard let item = splitViewItems.last, item.isCollapsed != hidden else { return }
    if hidden { savedContentWidth = content.view.frame.width }
    item.isCollapsed = hidden
    if !hidden, let savedContentWidth {
      view.layoutSubtreeIfNeeded()
      let start = splitView.convert(content.view.bounds, from: content.view).minX
      splitView.setPosition(start + savedContentWidth, ofDividerAt: 1)
      self.savedContentWidth = nil
    }
  }

  override func viewDidLayout() {
    super.viewDidLayout()
    positionProgress()
  }

  private func positionProgress() {
    guard let window = view.hostWindow, !progress.isHidden else { return }
    let top = view.convert(NSPoint(x: 0, y: WindowChrome.contentTop(in: window)), from: nil).y
    let left = splitViewItems.first?.isCollapsed == true ? 0 : sidebar.view.frame.maxX
    let height = max(3, progress.intrinsicContentSize.height)
    progress.frame = NSRect(
      x: left, y: top - height, width: max(0, view.bounds.width - left), height: height)
  }

  func start() {
    trackUI { [weak self] in self?.route() }
    trackUI { [weak self] in self?.refreshBanners() }
    trackUI { [weak self] in self?.reportErrors() }
    trackUI { [weak self] in
      guard let self else { return }
      let model = self.context.model
      if self.context.busy || model.isRefreshing || model.isLoadingHistory {
        self.progress.startAnimation(nil)
        self.positionProgress()
      } else {
        self.progress.stopAnimation(nil)
      }
      self.context.window?.title =
        model.worktrees.first(where: \.isMain)?.name ?? model.repository.name
    }
  }

  private func route() {
    let navigation = context.navigation
    let model = context.model
    let section: Section
    var next: Detail = .empty
    switch navigation.sidebarSelection {
    case .changes, nil:
      section = .changes
      if !navigation.fileSelections.isEmpty { next = .files(navigation.fileSelections) }
    case .history, .branch, .remoteBranch, .tag:
      section = .history
      if let id = navigation.selectedCommitID, let oid = ObjectID(rawValue: id) {
        next = .commit(oid)
      }
    case .reflog:
      section = .reflog
      if let oid = navigation.selectedReflogOID { next = .commit(oid) }
    case .pullRequests:
      section = .pullRequests
      if let pr = model.openPullRequests.first(where: { $0.number == navigation.selectedPRNumber })
      {
        next = .pull(pr)
      }
    case .remote(let name):
      section = .remote(name)
    case .stash(let target):
      if let stash = model.stashes.first(where: { $0.target == target }) {
        section = .stash(stash)
      } else {
        navigation.select(.changes)
        section = .changes
      }
    }
    if section != showing {
      showing = section
      switch section {
      case .remote, .stash: setDetailHidden(true)
      default: setDetailHidden(false)
      }
      switch section {
      case .changes: content.display(ChangesController(context))
      case .history: content.display(HistoryController(context))
      case .reflog: content.display(ReflogController(context))
      case .pullRequests: content.display(PullRequestsController(context))
      case .remote(let name): content.display(RemoteController(context, name: name))
      case .stash(let stash): content.display(StashController(context, stash: stash))
      }
    }
    guard next != selection else { return }
    selection = next
    switch next {
    case .empty: detail.display(nil)
    case .files(let files): detail.display(ChangeDetailController(context, files: files))
    case .commit(let oid): detail.display(CommitController(context, oid: oid))
    case .pull(let pr): detail.display(PullRequestController(context, pullRequest: pr))
    }
  }

  private func refreshBanners() {
    let model = context.model
    var banners: [NSView] = []
    if let state = model.sequencerState { banners.append(context.sequencerBanner(state)) }
    if let state = model.bisectState { banners.append(context.bisectBanner(state)) }
    if model.status == nil, let error = model.lastErrorMessage {
      banners.append(
        column([note(error), ActionButton("Try Again") { Task { await model.refresh() } }]).inset(
          12))
    }
    content.banners.replace(with: banners)
    if let oid = model.bisectResult, !model.isBisecting {
      let subject = model.historyRows.first(where: { $0.commit.oid == oid })?.commit.subject ?? ""
      let alert = NSAlert()
      alert.messageText = "First Bad Commit Found"
      alert.informativeText =
        "\(oid.shortened) \(subject)\n\nThe original checkout has been restored."
      alert.addButton(withTitle: "Show in History")
      alert.addButton(withTitle: "OK")
      guard let window = context.window else { return }
      model.dismissBisectResult()
      alert.beginSheetModal(for: window) { [navigation = context.navigation] response in
        if response == .alertFirstButtonReturn {
          navigation.revealInHistory(oid)
        }
      }
    }
  }

  private func reportErrors() {
    let model = context.model
    if let message = model.aiErrorMessage {
      model.clearAIError()
      context.window?.message("AI Task Failed", message)
    }
    if let message = model.lastErrorMessage, model.status != nil {
      model.clearError()
      context.window?.message("Operation Failed", message)
    }
  }
}

private final class ColumnController: NSViewController {
  let banners = column(spacing: 0)
  private let host = ContentHost()

  override func loadView() {
    view = NSView()
    column([banners, host.flexible(.vertical)], spacing: 0).pin(to: view, safeArea: true)
  }

  func display(_ controller: NSViewController?) {
    let previous = children.first
    if let controller { addChild(controller) }
    host.content = controller?.view ?? placeholder()
    previous?.removeFromParent()
  }
}
