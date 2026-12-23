import AppKit
import SpoonCore

extension RepositoryContext {
  func activate(_ entry: SidebarEntry, origin: RepositoryNavigationState.Location? = nil) {
    guard canMutate else { return }
    func visit(_ branch: Branch) -> Bool {
      guard !branch.isCurrent, let tree = model.worktree(for: branch) else { return false }
      if let origin { navigation.location = origin }
      openWorktree(tree.path)
      return true
    }
    switch entry {
    case .local(let branch):
      guard !visit(branch) else { return }
      navigation.focusHistory(on: branch)
      if !branch.isCurrent { Task { await model.switchBranch(branch.name) } }
    case .tracking(let selection):
      let local = model.branches.first { $0.name == selection.localName }
      if let local, visit(local) { return }
      navigation.focusHistory(on: selection.branch, remoteName: selection.remote.name)
      if let local {
        if !local.isCurrent { Task { await model.switchBranch(local.name) } }
      } else {
        Task { await model.switchToRemoteBranch(selection.fullName) }
      }
    case .submodule(let module) where module.state != .notInitialized:
      (NSApp.delegate as? SpoonAppDelegate)?.open(model.workingDirectory(of: module))
    default: break
    }
  }

  func deleteSelectedBranches() {
    guard !busy else { return }
    let selected = navigation.selectedBranchNames
    let branches = model.branches.filter { selected.contains($0.name) }
    guard let branch = branches.first else { return }
    if branches.count > 1 {
      navigation.present(.deleteBranches(branches))
    } else if !branch.isCurrent && model.worktree(for: branch) == nil {
      navigation.present(.deleteBranch(branch))
    }
  }

  func sidebarMenu(_ menu: NSMenu, entry: SidebarEntry) {
    switch entry {
    case .group(.workspace), .workspace:
      SidebarVisibility.shared.addOptions(to: menu)
    case .local(let branch):
      let names = navigation.selectedBranchNames
      if names.count > 1, names.contains(branch.name) {
        let branches = model.branches.filter { names.contains($0.name) }
        menu.command("Show Only These Branches in History") { [model, navigation] in
          navigation.select(.history)
          Task { await model.focusHistory(onReferences: branches.map { .localBranch($0.name) }) }
        }
        menu.command("Delete \(branches.count) Branches…", enabled: !busy, destructive: true) {
          [navigation] in
          navigation.present(.deleteBranches(branches))
        }
      } else {
        branchMenu(menu, branch: branch)
      }
    case .tracking(let selection): branchMenu(menu, branch: selection.branch, remote: selection)
    case .tag(let tag): tagMenu(menu, tag: tag)
    case .stash(let stash): stashMenu(menu, stash: stash)
    case .remote(let remote):
      let id = HistoryReferenceFilterID.remoteID(remote.name)
      menu.command(
        model.isHistoryReferenceHidden(id) ? "Show in History" : "Hide from History",
        symbol: "eye.slash"
      ) { [model] in Task { await model.toggleHistoryHidden(id) } }
      menu.separate()
      menu.command("Edit URLs…", enabled: !busy) { [self] in editRemote(remote) }
      menu.command("Add Remote…", enabled: !busy) { [navigation] in navigation.present(.addRemote) }
      menu.separate()
      menu.command("Push All Tags", enabled: !model.tags.isEmpty && canMutate) { [model] in
        Task { await model.pushAllTags(to: remote.name) }
      }
      menu.separate()
      menu.command("Remove “\(remote.name)”…", enabled: !busy, destructive: true) { [self] in
        window?.confirm(
          "Remove remote “\(remote.name)”?",
          "Its remote-tracking branches and settings will be deleted.",
          action: "Remove Remote"
        ) { [model] in Task { await model.removeRemote(name: remote.name) } }
      }
    case .submodule(let module): submoduleMenu(menu, module: module)
    case .group(.branches), .empty(.branches, _):
      menu.command("New Branch…", enabled: canMutate) { [navigation] in
        navigation.present(.newBranch(startPoint: nil))
      }
    case .group(.remotes), .empty(.remotes, _):
      menu.command("Add Remote…", enabled: !busy) { [navigation] in navigation.present(.addRemote) }
    case .group(.submodules), .empty(.submodules, _):
      menu.command("Add Submodule…", enabled: canMutate) { [navigation] in
        navigation.present(.addSubmodule)
      }
    default: break
    }
  }

  private func historyFilters(_ menu: NSMenu, _ reference: HistoryReferenceFilterID) {
    let id = reference.id
    menu.command(
      model.isHistoryReferenceFocused(id)
        ? "Stop Focusing on This Reference" : "Show Only This Reference",
      symbol: "eye"
    ) { [model] in Task { await model.toggleHistoryFocus(id) } }
    menu.command(
      model.isHistoryReferenceHidden(id) ? "Show in History" : "Hide from History",
      symbol: "eye.slash"
    ) { [model] in Task { await model.toggleHistoryHidden(id) } }
  }

  func branchMenu(_ menu: NSMenu, branch: Branch, remote: RemoteBranchSelection? = nil) {
    let local = remote == nil ? branch : model.branches.first { $0.name == remote?.localName }
    let tree = local.flatMap(model.worktree(for:))
    let entry = remote.map(SidebarEntry.tracking) ?? .local(branch)
    let head = model.currentBranch?.name ?? "HEAD"
    menu.command(
      tree == nil ? "Switch" : "Switch to Worktree", symbol: "arrow.trianglehead.branch",
      enabled: canMutate && local?.isCurrent != true && tree?.isPrunable != true
    ) { [self] in activate(entry) }
    if remote == nil {
      if let pr = model.prByBranch[branch.name], let url = URL(string: pr.url) {
        menu.command("Open Pull Request #\(pr.number)", symbol: "arrow.up.right.square") {
          NSWorkspace.shared.open(url)
        }
      } else if pullRequestURL(branch) != nil {
        menu.command("Create Pull Request…", symbol: "arrow.triangle.pull", enabled: canMutate) {
          [self] in
          Task {
            guard let published = await model.publishBranchForPullRequest(branch),
              let url = pullRequestURL(published)
            else { return }
            NSWorkspace.shared.open(url)
          }
        }
      }
      menu.command("Compare Versions…") { [navigation] in
        navigation.present(.compareBranchVersions(branch))
      }
    }
    if let reference = entry.reference {
      menu.group("History") { options in
        historyFilters(options, reference)
        options.command("Show Only Branches Forked from Here") { [navigation, model] in
          navigation.select(.history)
          Task { await model.focusHistoryOnBranches(forkedFrom: reference) }
        }
      }
    }
    menu.separate()
    menu.command("Merge into \(head)…", enabled: canMutate && !branch.isCurrent) { [navigation] in
      navigation.present(.mergeBranch(branch))
    }
    if remote == nil {
      if model.canReplayBranchOntoHead(branch) {
        menu.command("Rebase onto \(head)…", enabled: canMutate) { [navigation] in
          navigation.present(.replayBranch(branch))
        }
      }
      menu.command(
        "Reset Current Branch to \(branch.name)…",
        enabled: canMutate && ResetBranchTarget.isAvailable(for: branch)
      ) {
        [navigation] in navigation.present(ResetBranchTarget(branch: branch).resetSheet)
      }
    }
    menu.separate()
    if let tree {
      worktreeMenu(menu, tree)
    } else if let local, !local.isCurrent {
      menu.command("Create Worktree…", enabled: !busy) { [navigation] in
        navigation.present(.addWorktree(local))
      }
    } else if let remote, local == nil {
      menu.command("Create Worktree…", enabled: !busy) { [navigation] in
        navigation.present(.addRemoteWorktree(remote))
      }
    }
    menu.separate()
    menu.command("New Branch from Here…", enabled: canMutate) { [navigation] in
      navigation.present(.newBranch(startPoint: branch.name))
    }
    if let remote {
      menu.command("Rename Remote Branch…", enabled: !busy) { [navigation] in
        navigation.present(.renameRemoteBranch(remote))
      }
      menu.command("Delete Remote Branch…", enabled: !busy, destructive: true) { [self] in
        window?.confirm(
          "Delete remote branch “\(remote.fullName)”?",
          "This permanently deletes the remote branch. The local branch is kept.",
          action: "Delete from Remote"
        ) { [model] in
          Task { await model.deleteRemoteBranch(name: remote.localName, from: remote.remote.name) }
        }
      }
    } else {
      menu.command("Rename Branch…", enabled: !busy) { [navigation] in
        navigation.present(.renameBranch(branch))
      }
      menu.command(
        "Delete Branch…", enabled: !busy && !branch.isCurrent && tree == nil, destructive: true
      ) {
        [navigation] in navigation.present(.deleteBranch(branch))
      }
    }
  }

  private func pullRequestURL(_ branch: Branch) -> URL? {
    PullRequestURLBuilder.createURL(
      for: branch, remotes: model.remotes, fallbackRepoRef: model.gitHubRepoRef)
  }

  private func worktreeMenu(_ menu: NSMenu, _ tree: Worktree) {
    menu.command("Open in Finder", symbol: "folder") { NSWorkspace.shared.open(tree.path) }
    guard !tree.isMain, Repository(rootURL: tree.path).id != model.repository.id else { return }
    if tree.isLocked {
      menu.command("Unlock Worktree", enabled: !busy) { [model] in
        Task { await model.unlockWorktree(tree) }
      }
    } else {
      menu.command("Lock Worktree…", enabled: !busy) { [navigation] in
        navigation.present(.lockWorktree(tree))
      }
    }
    menu.command("Move Worktree…", enabled: !busy && !tree.isLocked && !tree.isPrunable) { [self] in
      guard let window else { return }
      let panel = NSSavePanel()
      panel.title = "Move Worktree"
      panel.prompt = "Move"
      panel.directoryURL = tree.path.deletingLastPathComponent()
      panel.nameFieldStringValue = tree.name
      panel.canCreateDirectories = true
      panel.beginSheetModal(for: window) { [model] result in
        guard result == .OK, let destination = panel.url else { return }
        Task { await model.moveWorktree(tree, to: destination) }
      }
    }
    menu.command("Delete Worktree…", enabled: !busy && !tree.isLocked, destructive: true) {
      [navigation] in
      navigation.present(.deleteWorktree(tree))
    }
  }

  func tagMenu(_ menu: NSMenu, tag: Tag) {
    historyFilters(menu, .tag(tag.name))
    menu.separate()
    let available = !model.remotes.isEmpty && !busy
    menu.group("Push to Remote", enabled: available) { submenu in
      for remote in model.remotes {
        submenu.command(remote.name) { [model] in
          Task { await model.pushTag(name: tag.name, to: remote.name) }
        }
      }
    }
    menu.group("Delete from Remote", enabled: available) { submenu in
      for remote in model.remotes {
        submenu.command(remote.name, destructive: true) { [self] in
          window?.confirm(
            "Delete tag “\(tag.name)” from \(remote.name)?", "The local tag will be kept.",
            action: "Delete from Remote"
          ) { [model] in
            Task { await model.deleteRemoteTag(name: tag.name, from: remote.name) }
          }
        }
      }
    }
    menu.command("Export Archive…", enabled: !busy) { [model] in
      exportArchive(model: model, revision: "refs/tags/\(tag.name)", label: tag.name)
    }
    menu.separate()
    menu.command("Delete Tag…", enabled: !busy, destructive: true) { [self] in
      window?.confirm(
        "Delete tag “\(tag.name)”?", "Remote copies will be kept.", action: "Delete Tag"
      ) { [model] in
        Task { await model.deleteTag(name: tag.name) }
      }
    }
  }

  func stashMenu(_ menu: NSMenu, stash: Stash) {
    menu.command("Apply", enabled: !busy) { [model] in
      Task { await model.applyStash(stash, pop: false) }
    }
    menu.command("Pop (Apply and Drop)", enabled: !busy) { [model] in
      Task { await model.applyStash(stash, pop: true) }
    }
    menu.command("New Branch from Stash…", enabled: canMutate) { [navigation] in
      navigation.present(.stashBranch(stash))
    }
    menu.separate()
    menu.command("Drop…", enabled: !busy, destructive: true) { [self] in confirmDrop(stash) }
  }

  func confirmDrop(_ stash: Stash) {
    window?.confirm(
      "Drop \(stash.reference)?",
      "\(stash.message)\n\nThe stashed changes will be permanently deleted.",
      action: "Drop Stash"
    ) { [model] in Task { await model.dropStash(stash) } }
  }

  private func submoduleMenu(_ menu: NSMenu, module: Submodule) {
    let initialized = module.state != .notInitialized
    if initialized {
      menu.command("Open in New Window") { [self] in activate(.submodule(module)) }
      menu.separate()
    }
    menu.command(initialized ? "Update" : "Initialize and Update", enabled: !busy) { [model] in
      Task { await model.updateSubmodules([module]) }
    }
    menu.command("Sync URL", enabled: !busy) { [model] in
      Task { await model.syncSubmodules([module]) }
    }
    menu.separate()
    menu.command("Reveal in Finder") { [model] in
      NSWorkspace.shared.activateFileViewerSelecting([model.workingDirectory(of: module)])
    }
    if let url = module.url { menu.command("Copy URL") { copyText(url) } }
    menu.separate()
    if initialized {
      menu.command("Deinitialize…", enabled: !busy, destructive: true) { [self] in
        confirmRemoval(module, remove: false)
      }
    }
    menu.command("Remove Submodule…", enabled: !busy, destructive: true) { [self] in
      confirmRemoval(module, remove: true)
    }
  }

  private func confirmRemoval(_ module: Submodule, remove: Bool) {
    let name = remove ? "Remove Submodule" : "Deinitialize"
    let message =
      remove
      ? "This removes the checkout and its .gitmodules entry and stages the removal. Commit to finish. Git keeps the cloned data in .git/modules."
      : "This empties the checkout and removes its local settings. Initialize and Update checks it out again."
    let sheet = FormSheet(
      "\(name) “\(module.path)”?", detail: message, action: name, destructive: true)
    let discard = sheet.toggle("Discard local changes")
    sheet.show(on: window) { [model] sheet in
      sheet.finish()
      Task {
        if remove {
          await model.removeSubmodule(module, discardingChanges: discard.checked)
        } else {
          await model.deinitializeSubmodule(module, discardingChanges: discard.checked)
        }
      }
    }
  }
}
