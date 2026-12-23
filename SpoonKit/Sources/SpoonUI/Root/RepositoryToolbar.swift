import AppKit
import SpoonCore

@MainActor final class RepositoryToolbar: NSObject, NSToolbarDelegate {
  private typealias ID = NSToolbarItem.Identifier
  private static let sidebar = ID("SpoonSidebar")
  private static let fetch = ID("Fetch")
  private static let pull = ID("Pull")
  private static let push = ID("Push")
  private static let directory = ID("Directory")
  private static let update = ID("Update")
  private let context: RepositoryContext
  private let updater: AppUpdater
  private let showUpdates: () -> Void
  let toolbar = NSToolbar(identifier: "SpoonRepository")

  init(context: RepositoryContext, updater: AppUpdater, showUpdates: @escaping () -> Void) {
    self.context = context
    self.updater = updater
    self.showUpdates = showUpdates
    super.init()
    toolbar.delegate = self
    toolbar.displayMode = .iconOnly
    toolbar.allowsUserCustomization = true
    toolbar.autosavesConfiguration = true
  }

  func start() {
    trackUI { [weak self] in self?.refresh() }
  }

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [
      Self.sidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.fetch, Self.pull, Self.push,
      Self.directory,
    ]
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar) + [Self.update, .space]
  }

  func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    let info: (String, String, String)
    switch id {
    case Self.sidebar: info = ("Toggle Sidebar", "sidebar.left", "Show or hide the sidebar (⌃⌘S)")
    case Self.fetch: info = ("Fetch", "arrow.down.circle", "Fetch all remotes (⇧⌘F)")
    case Self.pull:
      info = ("Pull", "arrow.down.to.line", "Pull from upstream (⇧⌘L) or choose a strategy")
    case Self.push: info = ("Push", "arrow.up.to.line", "Push (⇧⌘U) or force push with lease")
    case Self.directory: info = ("Open Directory", "folder", "Open the repository in Finder")
    case Self.update: info = ("Software Update", "arrow.down.app.fill", "Show the available update")
    default: return nil
    }
    let item =
      (id == Self.pull || id == Self.push)
      ? NSMenuToolbarItem(itemIdentifier: id)
      : NSToolbarItem(itemIdentifier: id)
    item.label = info.0
    item.paletteLabel = info.0
    item.image = symbol(info.1, info.0)
    item.toolTip = info.2
    item.target = self
    item.action = #selector(performItem(_:))
    item.autovalidates = false
    configure(item)
    return item
  }

  private func refresh() {
    // Read even before AppKit has requested the first toolbar item.
    _ = context.busy
    _ = context.model.sequencerState
    _ = context.model.pullAutostash
    _ = context.model.currentBranch
    let updateIndex = toolbar.items.firstIndex { $0.itemIdentifier == Self.update }
    if updater.availableRelease != nil, updateIndex == nil, !toolbar.items.isEmpty {
      toolbar.insertItem(withItemIdentifier: Self.update, at: max(0, toolbar.items.count - 4))
    } else if updater.availableRelease == nil, let updateIndex {
      toolbar.removeItem(at: updateIndex)
    }
    for item in toolbar.items { configure(item) }
  }

  private func configure(_ item: NSToolbarItem) {
    let model = context.model
    switch item.itemIdentifier {
    case Self.fetch:
      item.isEnabled = !context.busy
    case Self.pull, Self.push:
      item.isEnabled = context.canMutate
      let pull = item.itemIdentifier == Self.pull
      let count = (pull ? model.currentBranch?.behind : model.currentBranch?.ahead) ?? 0
      item.badge = count > 0 ? .count(count) : nil
      let menu = NSMenu()
      menu.autoenablesItems = false
      if pull {
        menu.addPullOptions(model)
      } else {
        menu.command("Push") { Task { await model.push() } }
        menu.separate()
        menu.command("Force Push with Lease…", destructive: true) { [weak context] in
          context?.confirmForcePush()
        }
      }
      (item as? NSMenuToolbarItem)?.menu = menu
    case Self.update:
      item.isEnabled = updater.availableRelease != nil
      if let release = updater.availableRelease {
        item.toolTip = "Spoon \(release.version) is available"
      }
    default: break
    }
  }

  @objc private func performItem(_ item: NSToolbarItem) {
    let model = context.model
    switch item.itemIdentifier {
    case Self.sidebar: context.controller?.workspace?.split.toggleSidebar(item)
    case Self.fetch where !context.busy: Task { await model.fetch() }
    case Self.pull where context.canMutate: Task { await model.pull() }
    case Self.push where context.canMutate: Task { await model.push() }
    case Self.directory: NSWorkspace.shared.open(model.repository.rootURL)
    case Self.update: showUpdates()
    default: break
    }
  }
}

@MainActor
extension NSMenu {
  func addPullOptions(_ model: RepositoryModel) {
    command("Pull with Rebase") { Task { await model.pull(.rebase) } }
    command("Pull with Merge") { Task { await model.pull(.merge) } }
    command("Pull Fast-Forward Only") { Task { await model.pull(.fastForwardOnly) } }
    separate()
    command("Stash Local Changes Automatically", checked: model.pullAutostash) {
      model.pullAutostash.toggle()
    }
  }
}
