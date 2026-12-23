import AppKit
import SpoonCore

extension RepositoryContext {
  func move(_ files: Set<FileSelection>) {
    let stage = files.filter { $0.area != .staged }.map(\.path).sorted()
    let unstage = files.filter { $0.area == .staged }.map(\.path).sorted()
    guard !busy, !files.isEmpty else { return }
    // A partially staged file occurs twice. Running add followed by reset
    // would silently remove its existing staged changes.
    if !stage.isEmpty && !unstage.isEmpty {
      guard let window else { return }
      let alert = NSAlert()
      alert.messageText = "Stage or unstage the selection?"
      alert.informativeText =
        "Your selection includes files on both sides of the index. Choose which group to move."
      alert.addButton(withTitle: "Cancel")
      alert.addButton(withTitle: "Stage (\(stage.count))")
      alert.addButton(withTitle: "Unstage (\(unstage.count))")
      alert.beginSheetModal(for: window) { [weak self] response in
        if response == .alertSecondButtonReturn { self?.move(stage, stage: true) }
        if response == .alertThirdButtonReturn { self?.move(unstage, stage: false) }
      }
    } else if !stage.isEmpty {
      move(stage, stage: true)
    } else {
      move(unstage, stage: false)
    }
  }

  func move(_ paths: [String], stage: Bool) {
    guard !busy, let status = model.status else { return }
    let valid = ChangeTransfer.eligible(paths, staging: stage, status: status)
    guard !valid.isEmpty else { return }
    Task { [model] in
      if !stage {
        await model.unstage(paths: valid)
        return
      }
      await model.stage(paths: valid)
    }
  }

  func discard(_ files: Set<FileSelection>) {
    let plan = RepositoryModel.DiscardPlan(files)
    guard !busy, !plan.isEmpty else { return }
    let detail =
      plan.untrackedPaths.isEmpty
      ? "Staged changes are kept. Unstaged changes will be permanently lost."
      : "Untracked files will be permanently deleted without moving them to the Trash. Unstaged changes will be lost. Staged changes are kept."
    let names = (plan.modifiedPaths + plan.untrackedPaths).prefix(6).joined(separator: "\n")
    window?.confirm(
      plan.question, "\(detail)\n\n\(names)",
      action: plan.modifiedPaths.isEmpty ? "Delete" : "Discard"
    ) {
      [model] in Task { await model.discard(plan) }
    }
  }

  func resolve(_ entry: FileStatusEntry, using side: FileStatusEntry.ConflictSide) {
    let name = side.displayName(during: model.sequencerState?.kind)
    let detail =
      entry.conflictSideHasFile(side)
      ? "This replaces the file, discards manual fixes and stages the chosen version."
      : "That side deleted the file. This removes the file and stages the deletion."
    window?.confirm("Resolve \(entry.path) using the \(name)?", detail, action: "Use \(name)") {
      [model] in
      Task { await model.resolveConflict(entry, using: side) }
    }
  }

  func fileActions(
    _ menu: NSMenu, entry: FileStatusEntry, area: ChangeArea, targets: Set<FileSelection>
  ) {
    let multiple = targets.count > 1
    let unstaged = targets.filter { $0.area != .staged }
    let staged = targets.filter { $0.area == .staged }
    if !unstaged.isEmpty {
      let title =
        multiple
        ? "Stage (\(unstaged.count))" : area == .conflicted ? "Mark Resolved (Stage)" : "Stage"
      menu.command(title, symbol: "plus.circle", enabled: !busy) { [self] in move(unstaged) }
    }
    if !staged.isEmpty {
      menu.command(
        multiple ? "Unstage (\(staged.count))" : "Unstage", symbol: "minus.circle", enabled: !busy
      ) {
        [self] in move(staged)
      }
    }
    if !multiple, area == .conflicted {
      for side in [FileStatusEntry.ConflictSide.ours, .theirs] {
        menu.command("Use \(side.displayName(during: model.sequencerState?.kind))…", enabled: !busy)
        { [self] in
          resolve(entry, using: side)
        }
      }
    }
    let plan = RepositoryModel.DiscardPlan(targets)
    if !plan.isEmpty {
      let title = plan.modifiedPaths.isEmpty ? "Delete File" : "Discard Changes"
      menu.command(
        multiple ? "Discard (\(plan.count))…" : "\(title)…", enabled: !busy, destructive: true
      ) {
        [self] in discard(targets)
      }
    }
    let stagedPaths = Set(model.status?.stagedEntries.map(\.path) ?? [])
    let skippable = plan.modifiedPaths.filter { !stagedPaths.contains($0) }
    if !skippable.isEmpty {
      menu.command("Stop Tracking Local Changes", enabled: !busy) { [model] in
        Task { await model.setSkipWorktree(paths: skippable, skip: true) }
      }.toolTip =
        "Keep local edits but hide them from Changes and commits until you track the file again."
    }
    let paths = Set(targets.filter { $0.area != .conflicted }.map(\.path)).sorted()
    if !paths.isEmpty {
      menu.separate()
      menu.command(
        paths.count == 1 ? "Stash File…" : "Stash \(paths.count) Files…", enabled: canMutate
      ) { [navigation] in
        navigation.present(.stashChanges(paths: paths))
      }
    }
    if !multiple { fileLinks(menu, path: entry.path, tracked: area != .untracked) }
  }

  func fileLinks(_ menu: NSMenu, path: String, tracked: Bool = true) {
    let url = model.repository.rootURL.appending(path: path)
    let exists = FileManager.default.fileExists(atPath: url.path)
    menu.separate()
    if tracked {
      menu.command("Show File History…", symbol: "clock") { [navigation] in
        navigation.present(.fileHistory(path: path))
      }
      if exists {
        menu.command("Blame…") { [navigation] in navigation.present(.blame(path: path)) }
      }
    }
    if exists {
      menu.command("Open", symbol: "doc") { NSWorkspace.shared.open(url) }
      menu.command("Reveal in Finder", symbol: "folder") {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      }
    }
    menu.command("Copy Path") { copyText(path) }
  }
}
