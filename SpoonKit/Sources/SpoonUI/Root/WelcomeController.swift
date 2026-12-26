import AppKit
import SpoonCore

final class WelcomeController: NSViewController, NSSplitViewDelegate {
  static let recentWidthKey = "welcome.recentWidth"
  let split = NSSplitView()
  private var recentWidth =
    UserDefaults.standard.object(forKey: recentWidthKey) as? Double ?? 304
  private var laidOutWidth: CGFloat?
  private var shownRecentWidth: CGFloat?
  private let list = ListPane("Recent repositories", height: 46)
  private var recents: [Repository] = []
  private weak var owner: SpoonAppDelegate?

  init(owner: SpoonAppDelegate) {
    self.owner = owner
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewWillAppear() {
    super.viewWillAppear()
    owner?.model.pruneMissingRecents()
  }

  // The first layout discards earlier divider positions, and a new tab only
  // takes its window's size later. Restore the chosen width on each resize.
  override func viewDidLayout() {
    super.viewDidLayout()
    let width = view.bounds.width
    guard width != laidOutWidth else { return }
    laidOutWidth = nil
    split.layoutSubtreeIfNeeded()
    split.setPosition(width - recentWidth - split.dividerThickness, ofDividerAt: 0)
    split.layoutSubtreeIfNeeded()
    shownRecentWidth = split.arrangedSubviews.last?.frame.width
    laidOutWidth = width
  }

  // Columns that change while the window keeps its size follow the divider.
  // AppKit also repeats this without a change, when the sidebar may be
  // narrower than the chosen width because the window can't fit it.
  func splitViewDidResizeSubviews(_ notification: Notification) {
    guard laidOutWidth == view.bounds.width, let recent = split.arrangedSubviews.last,
      recent.frame.width != shownRecentWidth
    else { return }
    recentWidth = recent.frame.width
    shownRecentWidth = recentWidth
    UserDefaults.standard.set(recentWidth, forKey: Self.recentWidthKey)
  }

  override func loadView() {
    let logo = NSImageView(image: NSApp.applicationIconImage)
    logo.imageScaling = .scaleProportionallyUpOrDown
    logo.sized(width: 100, height: 100)
    logo.setAccessibilityElement(false)
    let buttons = [
      ActionButton("Open Repository…", symbol: "folder") { [weak owner] in owner?.chooseRepository()
      },
      ActionButton("Create Repository…", symbol: "plus.rectangle.on.folder") { [weak owner] in
        owner?.createRepository(clone: false)
      },
      ActionButton("Clone Repository…", symbol: "square.and.arrow.down.on.square") { [weak owner] in
        owner?.createRepository(clone: true)
      },
    ]
    for button in buttons { button.controlSize = .large }
    let heading = column(
      [
        logo, label("Spoon", .largeTitle),
        label("An AI-first Git client", color: .secondaryLabelColor),
      ],
      spacing: 4, alignment: .centerX)
    let welcome = centered(
      column([heading, column(buttons).sized(width: 240)], spacing: 24, alignment: .centerX))
    let recent = NSVisualEffectView()
    recent.material = .sidebar
    recent.blendingMode = .behindWindow
    list.drawsBackground = false
    list.table.backgroundColor = .clear
    let caption = label("Recent", .headline, color: .secondaryLabelColor)
    column([caption.inset(12), list], spacing: 0).pin(to: recent, inset: 8, safeArea: true)
    view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 470))
    split.frame = view.bounds
    split.isVertical = true
    split.dividerStyle = .thin
    split.addArrangedSubview(welcome)
    split.addArrangedSubview(recent)
    welcome.widthAnchor.constraint(greaterThanOrEqualToConstant: 320).isActive = true
    recent.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
    split.setHoldingPriority(.defaultLow + 10, forSubviewAt: 1)
    split.delegate = self
    split.pin(to: view)
    list.cell = { [weak self] index in
      guard let item = self?.recents[index] else { return NSView() }
      return listCell(item.name, item.id, symbol: "folder", color: .controlAccentColor)
    }
    list.activate = { [weak self] index in
      guard let self else { return }
      owner?.open(recents[index].rootURL)
    }
    list.context = { [weak self] index, menu in
      guard let self else { return }
      let repo = recents[index]
      menu.command("Open Repository") { [weak owner] in owner?.open(repo.rootURL) }
      menu.command("Show in Finder") {
        NSWorkspace.shared.activateFileViewerSelecting([repo.rootURL])
      }
      menu.separate()
      menu.command("Remove from Recents") { [weak owner] in owner?.model.removeRecent(repo) }
    }
    list.table.onDelete = { [weak self] in
      guard let self, let index = list.table.selectedRowIndexes.first else { return }
      owner?.model.removeRecent(recents[index])
    }
    trackUI { [weak self] in
      guard let self, let owner = self.owner else { return }
      let selection = self.list.table.selectedRowIndexes.first.map { self.recents[$0] }
      self.recents = owner.model.recentRepositories
      let index = selection.flatMap { self.recents.firstIndex(of: $0) }
      self.list.reload(
        self.recents.count, selection: index.map { [$0] } ?? [], empty: "No recent repositories")
    }
  }
}
