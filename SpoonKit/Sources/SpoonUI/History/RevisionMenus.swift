import AppKit
import SpoonCore

extension RepositoryContext {
  func referenceButton(_ reference: HistoryReferenceLabel, focus: HistoryReferenceIdentity?)
    -> NSView
  {
    let button = ActionButton(reference.name, symbol: reference.symbolName) { [weak self] in
      self?.focus(reference)
    }
    button.controlSize = .mini
    button.isBordered = false
    button.lineBreakMode = .byTruncatingMiddle
    button.widthAnchor.constraint(lessThanOrEqualToConstant: 146).isActive = true
    // Without a bezel the title is small and dimmed; keep it as legible as
    // the commit subject beside it.
    button.contentTintColor = .white
    button.attributedTitle = NSAttributedString(
      string: reference.name,
      attributes: [
        .font: NSFont.systemFont(
          ofSize: NSFont.smallSystemFontSize, weight: reference.isCurrent ? .bold : .medium),
        .foregroundColor: NSColor.white,
      ])
    button.setAccessibilityLabel(reference.descriptionText)
    var parts: [NSView] = [button]
    if reference.syncedUpstream != nil {
      parts.append(icon("network", color: .white, style: .caption2))
    }
    let focused = reference.referenceIdentity != nil && reference.referenceIdentity == focus
    return ReferenceBadge(
      row(parts, spacing: 2), fill: focused ? .controlAccentColor : reference.badgeColor
    ).help(reference.descriptionText)
  }

  private func focus(_ reference: HistoryReferenceLabel) {
    switch reference.referenceIdentity {
    case .localBranch(let name):
      if let branch = model.branches.first(where: { $0.name == name }) {
        navigation.focusHistory(on: branch)
      }
    case .remoteBranch(let remote, let name):
      if let branch = model.remoteBranchesByRemote[remote]?.first(where: { $0.name == name }) {
        navigation.focusHistory(on: branch, remoteName: remote)
      }
    case .tag(let name):
      if let tag = model.tags.first(where: { $0.name == name }) { navigation.focusHistory(on: tag) }
    case nil:
      if reference.kind == .stash,
        let stash = model.stashes.first(where: { $0.reference == reference.name })
      {
        navigation.select(.stash(stash.target))
      }
    }
  }

  func referenceMenus(_ menu: NSMenu, labels: [HistoryReferenceLabel]) {
    for reference in labels {
      menu.group(reference.descriptionText) { items in
        if reference.referenceIdentity != nil {
          items.command("Select \(reference.name)") { [self] in focus(reference) }
          items.separate()
        }
        switch reference.referenceIdentity {
        case .localBranch(let name):
          if let branch = model.branches.first(where: { $0.name == name }) {
            branchMenu(items, branch: branch)
          }
        case .remoteBranch(let name, let branchName):
          if let branch = model.remoteBranchesByRemote[name]?.first(where: { $0.name == branchName }
          ),
            let remote = model.remotes.first(where: { $0.name == name })
          {
            branchMenu(items, branch: branch, remote: .init(remote: remote, branch: branch))
          }
        case .tag(let name):
          if let tag = model.tags.first(where: { $0.name == name }) { tagMenu(items, tag: tag) }
        case nil:
          items.command("Copy Name") { copyText(reference.name) }
        }
      }
    }
  }

  func revisionMenu(_ menu: NSMenu, oid: ObjectID, start: String, title: String) {
    menu.command("Copy Commit ID", symbol: "doc.on.doc") { copyText(oid.rawValue) }
    menu.command("Switch to Commit (Detached)", enabled: canMutate) { [model] in
      Task { await model.switchToRevision(oid) }
    }
    menu.command("New Branch from Here…", enabled: !busy) { [navigation] in
      navigation.present(.newBranch(startPoint: start))
    }
    menu.command("Reset Current Branch to Here…", enabled: canMutate) { [navigation] in
      navigation.present(.reset(target: oid, description: title))
    }
    menu.command("Export Archive…", enabled: !busy) { [model] in
      exportArchive(model: model, revision: oid.rawValue, label: oid.shortened)
    }
  }

  func commitMenu(_ menu: NSMenu, commits: [Commit], labels: [HistoryReferenceLabel]) {
    guard let first = commits.first else { return }
    if commits.count == 1 {
      referenceMenus(menu, labels: labels)
      if !labels.isEmpty { menu.separate() }
      revisionMenu(
        menu, oid: first.oid, start: first.id, title: "\(first.oid.shortened) — \(first.subject)")
      menu.separate()
      rewriteMenu(menu, commit: first)
      menu.separate()
    }
    let multiple = commits.count > 1
    let count = multiple ? "\(commits.count) Commits " : (first.isMerge ? "Merge " : "")
    let pick = menu.command(
      "Cherry-Pick \(count)onto \(model.currentBranch?.name ?? "HEAD")", enabled: canMutate
    ) {
      [model] in Task { await model.cherryPick(commits) }
    }
    let hasMerge = commits.contains(where: \.isMerge)
    if hasMerge { pick.toolTip = "A merge applies the changes it brought into its first parent." }
    menu.group("More Cherry-Pick Options", enabled: canMutate) { variants in
      variants.command("Cherry-Pick and Note the Source Commit") { [model] in
        Task { await model.cherryPick(commits, recordsOrigin: true) }
      }
      variants.command("Apply Changes Without Committing") { [model] in
        Task { await model.cherryPick(commits, commit: false) }
      }
    }
    let canRevert = commits.allSatisfy { model.canRevert($0.oid) }
    if multiple || canRevert {
      let title =
        multiple ? "Revert \(commits.count) Commits" : (hasMerge ? "Revert Merge" : "Revert Commit")
      for commit in [true, false] {
        let action = title + (commit ? "" : " Without Committing")
        menu.command(action + (hasMerge ? "…" : ""), enabled: canMutate && canRevert) { [self] in
          if hasMerge {
            window?.confirm(
              "\(action)?",
              "A merge is reverted relative to its first parent. Merging the same branch again won’t bring these changes back until the revert is itself reverted.",
              action: action
            ) { [model] in Task { await model.revert(commits, commit: commit) } }
          } else {
            Task { await model.revert(commits, commit: commit) }
          }
        }
      }
    }
    patchMenu(menu, commits: commits.filter { !$0.isMerge })
  }

  private func rewriteMenu(_ menu: NSMenu, commit: Commit) {
    menu.command("Tag Commit…", symbol: "tag", enabled: !busy) { [navigation] in
      navigation.present(.tag(commit))
    }
    let branches = model.branchesMovable(to: commit.oid)
    if !branches.isEmpty {
      menu.group("Move Branch Here", enabled: !busy) { targets in
        for branch in branches {
          targets.command("\(branch.name)…") { [navigation] in
            navigation.present(.moveBranch(branch, to: commit))
          }
        }
      }
    }
    menu.command("Interactive Rebase from Here…", enabled: canMutate && !commit.isMerge) {
      [navigation] in
      navigation.present(.rebase(commit))
    }
    if model.canRewordCommit(commit) {
      menu.command("Edit Commit Message…", enabled: canMutate) { [navigation] in
        navigation.present(.rewordCommit(commit))
      }
    }
    if model.canCommitFixup(for: commit) {
      menu.command("Commit Staged Changes as Fixup", enabled: !busy) { [model] in
        Task { await model.commitFixup(for: commit) }
      }
    }
    if ["fixup! ", "squash! ", "amend! "].contains(where: commit.subject.hasPrefix) {
      menu.command("Autosquash Fixup Commits…", enabled: canMutate) { [navigation] in
        navigation.present(.autosquash)
      }
    }
    if model.canFixupCommit(commit) {
      menu.command("Fixup Staged Changes into This Commit…", enabled: canMutate) { [navigation] in
        navigation.present(.fixupCommit(commit))
      }
    }
    if model.canDropCommit(commit) {
      menu.command("Drop Commit…", enabled: canMutate, destructive: true) { [navigation] in
        navigation.present(.dropCommit(commit))
      }
    }
    if model.isBisecting, model.bisectResult == nil {
      menu.command("Mark as Good for Bisect", enabled: !busy) { [model] in
        Task { await model.markBisect(.good, revision: commit.oid) }
      }
      menu.command("Mark as Bad for Bisect", enabled: !busy) { [model] in
        Task { await model.markBisect(.bad, revision: commit.oid) }
      }
    } else if model.canStartBisect(from: commit) {
      menu.command("Bisect from Here…", enabled: !busy) { [navigation] in
        navigation.present(.startBisect(commit))
      }
    }
  }

  private func patchMenu(_ menu: NSMenu, commits: [Commit]) {
    guard !commits.isEmpty else { return }
    menu.separate()
    let prefix = commits.count == 1 ? "" : " \(commits.count) Commits"
    menu.command("Export\(prefix) as Patch\(commits.count == 1 ? "" : "es")…", enabled: !busy) {
      [self] in
      window?.chooseFolder("Export Patches", create: true) { [model] directory in
        Task {
          if let urls = await model.exportPatches(commits, to: directory), !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
          }
        }
      }
    }
    menu.command("Copy\(prefix) as Patch") { [self] in
      Task {
        do { copyText(try await model.patchText(for: commits)) } catch {
          window?.message("Could Not Copy Patch", error.localizedDescription)
        }
      }
    }
  }
}

/// The rounded, opaque background of a reference label. Drawn rather than layer-backed,
/// so it shows wherever the label's row is drawn.
final class ReferenceBadge: NSView {
  private let fill: NSColor

  init(_ content: NSView, fill: NSColor) {
    self.fill = fill
    super.init(frame: .zero)
    content.translatesAutoresizingMaskIntoConstraints = false
    addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
      content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
      content.topAnchor.constraint(equalTo: topAnchor, constant: 1),
      content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
    ])
  }

  required init?(coder: NSCoder) { fatalError() }

  override func draw(_ dirtyRect: NSRect) {
    let shape = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
    fill.setFill()
    shape.fill()
    NSColor.white.withAlphaComponent(0.9).setStroke()
    shape.stroke()
  }
}

extension HistoryReferenceLabel {
  /// One color per kind of reference. Each is opaque, so the badge reads the
  /// same on a selected row, and dark enough for its white title.
  var badgeColor: NSColor {
    switch kind {
    case .localBranch where isCheckedOutInWorktree, .worktree:
      NSColor(srgbRed: 0.47, green: 0.31, blue: 0.75, alpha: 1)
    case .localBranch: NSColor(srgbRed: 0.11, green: 0.42, blue: 0.80, alpha: 1)
    case .remoteBranch: NSColor(srgbRed: 0.09, green: 0.49, blue: 0.49, alpha: 1)
    case .tag: NSColor(srgbRed: 0.61, green: 0.45, blue: 0, alpha: 1)
    case .stash: NSColor(srgbRed: 0.40, green: 0.40, blue: 0.43, alpha: 1)
    }
  }
}
