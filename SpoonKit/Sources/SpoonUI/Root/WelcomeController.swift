import AppKit
import SpoonCore

final class WelcomeController: NSViewController {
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
    let split = row([welcome, recent.sized(width: 304)], spacing: 0, alignment: .height)
    view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 470))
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
