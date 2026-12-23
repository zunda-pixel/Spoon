public import AppKit
import SpoonCore

extension SpoonAppDelegate: NSMenuDelegate {
  func installMainMenu() {
    let main = NSMenu()
    let app = main.group("Spoon")
    app.standard("About Spoon", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
    app.command(
      "Check for Updates…",
      validate: { [weak self] _ in
        switch self?.model.updater.state {
        case .checking, .installing, .readyToRelaunch: false
        default: true
        }
      },
      action: { [weak self] in
        self?.showUpdates()
        Task { await self?.model.updater.checkForUpdates() }
      })
    app.separate()
    app.command("Settings…", key: ",") { [weak self] in
      guard let self else { return }
      SettingsWindowPresenter.shared.show(appModel: model) { [weak self] in self?.showUpdates() }
    }
    app.separate()
    NSApp.servicesMenu = app.group("Services")
    app.separate()
    app.standard("Hide Spoon", #selector(NSApplication.hide(_:)), "h")
    app.standard(
      "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
    app.standard("Show All", #selector(NSApplication.unhideAllApplications(_:)))
    app.separate()
    app.standard("Quit Spoon", #selector(NSApplication.terminate(_:)), "q")

    let file = main.group("File")
    file.command("New Window", key: "n") { [weak self] in self?.newWindow() }
    file.command("New Tab", key: "t") { [weak self] in self?.newWindow(tabOf: self?.current?.window)
    }
    file.separate()
    file.command("Open Repository…", key: "o") { [weak self] in self?.chooseRepository() }
    file.group("Open Recent").delegate = self
    file.command("Create Repository…", key: "n", modifiers: [.command, .option]) { [weak self] in
      self?.createRepository(clone: false)
    }
    file.command("Clone Repository…", key: "o", modifiers: [.command, .shift]) { [weak self] in
      self?.createRepository(clone: true)
    }
    file.separate()
    file.standard("Close", #selector(NSWindow.performClose(_:)), "w")

    let edit = main.group("Edit")
    edit.standard("Undo", Selector(("undo:")), "z")
    edit.standard("Redo", Selector(("redo:")), "z", [.command, .shift])
    edit.separate()
    edit.standard("Cut", #selector(NSText.cut(_:)), "x")
    edit.standard("Copy", #selector(NSText.copy(_:)), "c")
    edit.standard("Paste", #selector(NSText.paste(_:)), "v")
    edit.standard("Delete", #selector(NSText.delete(_:)))
    edit.standard("Select All", #selector(NSText.selectAll(_:)), "a")
    edit.separate()
    let find = edit.addItem(
      withTitle: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)),
      keyEquivalent: "f")
    find.tag = NSTextFinder.Action.showFindInterface.rawValue

    let view = main.group("View")
    view.repo("Toggle Sidebar", key: "s", modifiers: [.control, .command]) {
      $0.controller?.workspace?.split.toggleSidebar(nil)
    }
    view.standard("Show Tab Bar", #selector(NSWindow.toggleTabBar(_:)), "t", [.shift, .command])
    view.standard("Customize Toolbar…", #selector(NSWindow.runToolbarCustomizationPalette(_:)))
    view.separate()
    view.repo("Show Changes", key: "1") { $0.navigation.select(.changes) }
    view.repo("Show History", key: "2") { $0.navigation.select(.history) }
    view.repo(
      "Show Reflog", key: "3", enabled: { _ in SidebarVisibility.shared.reflog },
      perform: {
        $0.navigation.select(.reflog)
      })
    view.repo(
      "Show Pull Requests", key: "4",
      enabled: { SidebarVisibility.shared.pullRequests && $0.model.gitHubRepoRef != nil },
      perform: {
        $0.navigation.select(.pullRequests)
      })
    SidebarVisibility.shared.addOptions(to: view)
    view.separate()
    view.repo(
      "Ignore Whitespace in Diffs", key: "w", modifiers: [.command, .option, .shift],
      checked: { $0.model.diffIgnoresWhitespace },
      perform: { $0.model.diffIgnoresWhitespace.toggle() })
    view.repo(
      "Highlight Changed Words", checked: { $0.model.diffHighlightsWordChanges },
      perform: {
        $0.model.diffHighlightsWordChanges.toggle()
      })
    view.separate()
    view.standard(
      "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.control, .command])

    installRepositoryMenu(main.group("Repository"))
    let window = main.group("Window")
    window.standard("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
    window.standard("Zoom", #selector(NSWindow.performZoom(_:)))
    window.separate()
    window.standard(
      "Show Previous Tab", #selector(NSWindow.selectPreviousTab(_:)), "\t", [.control, .shift])
    window.standard("Show Next Tab", #selector(NSWindow.selectNextTab(_:)), "\t", [.control])
    window.standard("Move Tab to New Window", #selector(NSWindow.moveTabToNewWindow(_:)))
    window.standard("Merge All Windows", #selector(NSWindow.mergeAllWindows(_:)))
    window.separate()
    window.standard("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
    let help = main.group("Help")
    help.command("Spoon Help") {
      if let url = URL(string: "https://github.com/zunda-pixel/Spoon#readme") {
        NSWorkspace.shared.open(url)
      }
    }
    NSApp.mainMenu = main
    NSApp.windowsMenu = window
    NSApp.helpMenu = help
  }

  public func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    if menu.title == "Open Recent" {
      model.pruneMissingRecents()
      for repo in model.recentRepositories {
        menu.command(repo.name) { [weak self] in self?.open(repo.rootURL) }.toolTip = repo.id
      }
      if menu.items.isEmpty { menu.command("No Recent Repositories", enabled: false) {} }
    } else if let repository, repository.canMutate {
      menu.addPullOptions(repository.model)
    }
  }

  private func installRepositoryMenu(_ menu: NSMenu) {
    let shift: NSEvent.ModifierFlags = [.command, .shift]
    let option: NSEvent.ModifierFlags = [.command, .option]
    let all: NSEvent.ModifierFlags = [.command, .shift, .option]
    let mutable: (RepositoryContext) -> Bool = { $0.canMutate }
    let stashable: (RepositoryContext) -> Bool = {
      $0.canMutate && $0.model.status?.isClean == false
    }
    menu.repo(
      "Fetch", key: "f", modifiers: shift, enabled: { !$0.busy },
      perform: { context in
        Task { await context.model.fetch() }
      })
    menu.repo("Pull", key: "l", modifiers: shift, enabled: mutable) { context in
      Task { await context.model.pull() }
    }
    menu.group("Pull Using").delegate = self
    menu.repo(
      "Fetch More History…", enabled: { $0.canMutate && $0.model.isShallow },
      perform: { $0.navigation.present(.fetchHistory) })
    menu.repo(
      "Backfill Missing Objects…",
      enabled: { $0.canMutate && $0.model.gitCapabilities.supportsBackfill },
      perform: {
        $0.navigation.present(.backfill)
      })
    menu.repo(
      "Remove Large Downloaded Blobs…", enabled: { $0.canMutate && $0.model.canDropLargeBlobs },
      perform: {
        $0.navigation.present(.dropLargeBlobs)
      })
    menu.repo("Push", key: "u", modifiers: shift, enabled: mutable) { context in
      Task { await context.model.push() }
    }
    menu.repo("Force Push with Lease…", key: "u", modifiers: all, enabled: mutable) {
      $0.confirmForcePush()
    }
    menu.separate()
    menu.command(
      "New Branch…", key: "n", modifiers: shift,
      validate: { [weak self] item in
        item.title = self?.repository == nil ? "Create Repository…" : "New Branch…"
        return self?.repository?.canMutate ?? (self?.current != nil)
      },
      action: { [weak self] in
        if let repository = self?.repository {
          repository.navigation.present(.newBranch(startPoint: nil))
        } else {
          self?.createRepository(clone: false)
        }
      })
    menu.repo(
      "Delete Merged Branches…",
      enabled: { $0.canMutate && $0.model.gitCapabilities.supportsDeleteMergedBranches },
      perform: {
        $0.navigation.present(.deleteMergedBranches)
      })
    menu.repo("Search Code…", key: "f", modifiers: option) { $0.navigation.present(.codeSearch) }
    menu.repo("Ignored Files…") { $0.navigation.present(.ignoredFiles) }
    menu.repo("Contributors…") { $0.navigation.present(.contributors) }
    menu.repo("Apply Patches…", enabled: mutable) { $0.choosePatches() }
    menu.repo("Show File History…") { $0.chooseFile(blame: false) }
    menu.repo("Blame File…", key: "b", modifiers: option) { $0.chooseFile(blame: true) }
    menu.repo(
      "Autosquash Fixup Commits…", enabled: { $0.canMutate && $0.model.currentBranch != nil },
      perform: {
        $0.navigation.present(.autosquash)
      })
    menu.repo(
      "Prune Missing Worktrees", enabled: { $0.canMutate && !$0.model.prunableWorktrees.isEmpty },
      perform: { context in
        Task { await context.model.pruneWorktrees() }
      })
    menu.group("Submodules") { submenu in
      submenu.repo("Add Submodule…", enabled: mutable) { $0.navigation.present(.addSubmodule) }
      let available: (RepositoryContext) -> Bool = { $0.canMutate && !$0.model.submodules.isEmpty }
      submenu.repo("Update All Submodules", enabled: available) { context in
        Task { await context.model.updateSubmodules() }
      }
      submenu.repo("Sync All Submodule URLs", enabled: available) { context in
        Task { await context.model.syncSubmodules() }
      }
    }
    menu.repo("Sparse Checkout…", key: "k", modifiers: option, enabled: mutable) {
      $0.navigation.present(.sparseCheckout)
    }
    menu.repo("Stash Changes", key: "s", modifiers: option, enabled: stashable) { context in
      Task { await context.model.saveStash(message: nil, includeUntracked: true) }
    }
    menu.repo("Stash with Options…", key: "s", modifiers: all, enabled: stashable) {
      $0.navigation.present(.stashChanges(paths: []))
    }
    menu.separate()
    menu.repo(
      "Continue", key: "\r", modifiers: shift,
      enabled: {
        !$0.busy && $0.model.isSequencing && $0.model.status?.conflictedEntries.isEmpty != false
      }, perform: { context in Task { await context.model.continueSequencer() } })
    menu.repo(
      "Skip Current Commit", key: "\r", modifiers: option,
      enabled: {
        !$0.busy && $0.model.isSequencing && $0.model.sequencerState?.kind != .merge
      }, perform: { context in Task { await context.model.skipSequencer() } })
    menu.repo(
      "Abort…", enabled: { !$0.busy && $0.model.isSequencing }, perform: { $0.confirmAbort() })
    menu.separate()
    menu.repo("Maintenance…") { $0.navigation.present(.maintenance) }
    menu.repo("Repository Settings…", key: ",", modifiers: option) {
      $0.navigation.present(.repositorySettings)
    }
    menu.repo("Open Directory", key: "o", modifiers: option) {
      NSWorkspace.shared.open($0.model.repository.rootURL)
    }
    menu.repo("Refresh", key: "r") { context in Task { await context.model.refresh() } }
  }
}

@MainActor
extension NSMenu {
  fileprivate func standard(
    _ name: String, _ selector: Selector, _ key: String = "",
    _ flags: NSEvent.ModifierFlags = .command
  ) {
    addItem(withTitle: name, action: selector, keyEquivalent: key).keyEquivalentModifierMask = flags
  }

  /// Resolve at validation AND invocation. A menu survives focus changes
  /// between repository tabs, sheets, the welcome window and Settings.
  fileprivate func repo(
    _ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
    enabled: @escaping (RepositoryContext) -> Bool = { _ in true },
    checked: ((RepositoryContext) -> Bool)? = nil,
    perform: @escaping (RepositoryContext) -> Void
  ) {
    command(
      title, key: key, modifiers: modifiers,
      validate: { item in
        let active = (NSApp.delegate as? SpoonAppDelegate)?.repository
        if let checked { item.state = active.map(checked) == true ? .on : .off }
        guard let active, !active.isSwitching else { return false }
        return enabled(active)
      },
      action: {
        guard let active = (NSApp.delegate as? SpoonAppDelegate)?.repository, !active.isSwitching,
          enabled(active)
        else { return }
        perform(active)
      })
  }
}

extension RepositoryContext {
  fileprivate func choosePatches() {
    guard let window else { return }
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.prompt = "Apply"
    panel.message =
      "Choose patch files to apply as commits onto \(model.currentBranch?.name ?? "HEAD")."
    panel.beginSheetModal(for: window) { [model] result in
      guard result == .OK, !panel.urls.isEmpty else { return }
      let files = panel.urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
      Task { await model.applyPatches(files) }
    }
  }

  fileprivate func chooseFile(blame: Bool) {
    guard let window else { return }
    let root = model.repository.rootURL.standardizedFileURL.resolvingSymlinksInPath()
    let panel = NSOpenPanel()
    panel.directoryURL = root
    panel.prompt = blame ? "Blame" : "Show History"
    panel.message = "Choose a file in \(model.repository.name)."
    panel.beginSheetModal(for: window) { [navigation] response in
      guard response == .OK, let url = panel.url else { return }
      let path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
      let rootPath = root.path(percentEncoded: false)
      let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
      guard path.hasPrefix(prefix) else {
        window.message("File Outside Repository", panel.message ?? "")
        return
      }
      let relative = String(path.dropFirst(prefix.count))
      navigation.present(blame ? .blame(path: relative) : .fileHistory(path: relative))
    }
  }
}
