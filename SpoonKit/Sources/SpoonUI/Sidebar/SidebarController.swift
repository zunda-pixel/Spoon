import AppKit
import SpoonCore

enum SidebarEntry {
  enum Section: String {
    case workspace = "Workspace"
    case branches = "Branches"
    case remotes = "Remotes"
    case stashes = "Stashes"
    case submodules = "Submodules"
    case tags = "Tags"
  }

  case group(Section)
  case empty(Section, String)
  case workspace(SidebarItem)
  case folder(name: String, path: String, remote: String?)
  case local(Branch)
  case remote(Remote)
  case tracking(RemoteBranchSelection)
  case stash(Stash)
  case tag(Tag)
  case submodule(Submodule)

  var item: SidebarItem? {
    switch self {
    case .workspace(let item): item
    case .local(let branch): .branch(branch.name)
    case .remote(let remote): .remote(remote.name)
    case .tracking(let selection):
      .remoteBranch(remote: selection.remote.name, branch: selection.fullName)
    case .stash(let stash): .stash(stash.target)
    case .tag(let tag): .tag(tag.name)
    default: nil
    }
  }

  var reference: HistoryReferenceFilterID? {
    switch self {
    case .local(let branch): .localBranch(branch.name)
    case .tracking(let selection):
      .remoteBranch(remote: selection.remote.name, name: selection.fullName)
    case .tag(let tag): .tag(tag.name)
    default: nil
    }
  }
}

final class SidebarController: RepositoryController {
  private typealias Node = OutlineNode<SidebarEntry>
  private let tree = OutlinePane<SidebarEntry>("Repository sidebar", sidebar: true)
  private let search = SearchField("Search branches, remotes, stashes, and tags")
  private let expansion: SidebarExpansionState
  private var previousBranch: String?
  private var clickOrigin: (item: SidebarItem, location: RepositoryNavigationState.Location)?
  private var selection: Set<SidebarItem> = []
  private var query: String { search.stringValue }

  init(_ context: RepositoryContext, expansion: SidebarExpansionState) {
    self.expansion = expansion
    super.init(context)
  }

  override func loadView() {
    view = NSView()
    column([tree, search.inset(10)], spacing: 0).pin(to: view, safeArea: true)
    search.placeholderString = "Filter sidebar"
    search.changed = { [weak self] _ in self?.reload() }
    tree.cell = { [weak self] entry in self?.cell(entry) ?? NSView() }
    tree.expanded = { [weak self] entry in
      guard let self else { return false }
      return query.hasSidebarSearchQuery || self.expansion.isExpanded(entry)
    }
    tree.expansionChanged = { [weak self] entry, expanded in
      guard let self, !query.hasSidebarSearchQuery else { return }
      expansion.setExpanded(expanded, for: entry)
    }
    tree.selected = { [weak self] entries in
      guard let self else { return }
      let selected = Set(entries.compactMap(\.item))
      if !selected.isEmpty { navigation.sidebarSelections = selected }
    }
    tree.outline.onFirstMouseDown = { [weak self] index in
      guard let self else { return }
      clickOrigin = tree.value(at: index)?.item.map { ($0, navigation.location) }
    }
    tree.activate = { [weak self] entry in
      guard let self else { return }
      let location = clickOrigin?.item == entry.item ? clickOrigin?.location : nil
      clickOrigin = nil
      context.activate(entry, origin: location)
    }
    tree.outline.onReturn = { [weak self] in
      guard let self, let entry = tree.selection.first else { return }
      context.activate(entry)
    }
    tree.context = { [weak self] entry, menu in self?.context.sidebarMenu(menu, entry: entry) }
    tree.outline.onDelete = { [weak self] in self?.context.deleteSelectedBranches() }

    trackUI { [weak self] in self?.validateSelection() }
    trackUI { [weak self] in self?.reload() }
    trackUI { [weak self] in
      guard let self else { return }
      self.selection = self.navigation.sidebarSelections
      self.tree.select { $0.item.map(self.selection.contains) == true }
    }
  }

  private func validateSelection() {
    let visibility = SidebarVisibility.shared
    let valid = navigation.sidebarSelections.filter { item in
      switch item {
      case .reflog: visibility.reflog
      case .pullRequests: visibility.pullRequests && model.gitHubRepoRef != nil
      case .branch(let name): model.branches.contains { $0.name == name }
      case .remoteBranch(let remote, let name):
        model.remoteBranchesByRemote[remote]?.contains { $0.name == name } == true
      case .tag(let name): model.tags.contains { $0.name == name }
      case .remote(let name): model.remotes.contains { $0.name == name }
      case .stash(let target): model.stashes.contains { $0.target == target }
      case .history, .changes: true
      }
    }
    if valid != navigation.sidebarSelections {
      if valid.isEmpty { navigation.select(.history) } else { navigation.sidebarSelections = valid }
    }
  }

  private func reload() {
    let visibility = SidebarVisibility.shared
    var workspace: [SidebarItem] = [.changes, .history]
    if visibility.reflog { workspace.append(.reflog) }
    if visibility.pullRequests, model.gitHubRepoRef != nil { workspace.append(.pullRequests) }
    var groups: [Node] = []
    func group(_ section: SidebarEntry.Section, _ nodes: [Node], empty: String? = nil) {
      let fallback = empty ?? "No matching \(section.rawValue.lowercased())"
      let children = nodes.isEmpty ? [Node(.empty(section, fallback), selectable: false)] : nodes
      groups.append(Node(.group(section), children: children, group: true))
    }
    group(.workspace, workspace.map { Node(.workspace($0)) })
    if let current = model.currentBranch?.name, previousBranch != current {
      expansion.revealBranch(named: current)
      previousBranch = current
    }
    let search = query
    func matches(_ text: String?) -> Bool { text?.matchesSidebarSearch(search) == true }
    let branches = model.branches.filter {
      matches($0.name) || matches($0.subject) || matches($0.upstream)
    }
    group(
      .branches, branchNodes(BranchTreeNode.make(from: branches)),
      empty: search.hasSidebarSearchQuery ? nil : "No branches yet")
    if !model.stashes.isEmpty {
      group(
        .stashes,
        model.stashes.filter { matches($0.message) || matches($0.reference) }.map {
          Node(.stash($0))
        })
    }
    let remotes: [Node] = model.remotes.compactMap { remote in
      let showAll = matches(remote.name) || matches(remote.fetchURL) || matches(remote.pushURL)
      let filtered = (model.remoteBranchesByRemote[remote.name] ?? []).filter {
        showAll || matches($0.name) || matches($0.subject)
      }
      guard showAll || !filtered.isEmpty else { return nil }
      let nodes = BranchTreeNode.make(from: filtered, removingPrefix: remote.name + "/")
      return Node(.remote(remote), children: branchNodes(nodes, remote: remote))
    }
    group(
      .remotes, remotes,
      empty: search.hasSidebarSearchQuery ? "No matching remotes or branches" : "No remotes")
    if !model.submodules.isEmpty {
      let modules = model.submodules.filter { matches($0.path) || matches($0.url) }
      group(.submodules, modules.map { Node(.submodule($0), selectable: false) })
    }
    if !model.tags.isEmpty {
      let tags = model.tags.filter { matches($0.name) || matches($0.target.rawValue) }
      group(.tags, tags.map { Node(.tag($0)) })
    }
    // Row metadata changes independently of the tree structure.
    _ = model.pendingChangeCount
    _ = model.prByBranch
    _ = model.openPullRequests
    _ = model.worktrees
    _ = model.hiddenHistoryReferenceIDs
    _ = model.focusedHistoryReferenceIDs
    tree.reload(groups) { $0.item.map(self.selection.contains) == true }
  }

  private func branchNodes(_ nodes: [BranchTreeNode], remote: Remote? = nil) -> [Node] {
    nodes.map { node in
      if let branch = node.branch {
        if let remote { return Node(.tracking(.init(remote: remote, branch: branch))) }
        return Node(.local(branch))
      }
      return Node(
        .folder(name: node.name, path: node.path, remote: remote?.name),
        children: branchNodes(node.children, remote: remote), selectable: false)
    }
  }

  private func cell(_ entry: SidebarEntry) -> NSView {
    switch entry {
    case .group(let section):
      return label(section.rawValue, .subheadline, color: .secondaryLabelColor)
    case .empty(_, let text):
      return listCell(text, symbol: query.hasSidebarSearchQuery ? "magnifyingglass" : "tray")
    case .workspace(let item):
      switch item {
      case .changes:
        let count = model.pendingChangeCount
        return listCell(
          "Changes", symbol: "square.and.pencil", color: .controlAccentColor,
          trailing: count > 0 ? String(count) : nil)
      case .history: return listCell("History", symbol: "clock", color: .controlAccentColor)
      case .reflog:
        return listCell("Reflog", symbol: "clock.arrow.circlepath", color: .controlAccentColor)
      default:
        let count = model.openPullRequests.count
        return listCell(
          "Pull Requests", symbol: "arrow.triangle.pull", color: .controlAccentColor,
          trailing: count > 0 ? String(count) : nil)
      }
    case .folder(let name, _, _): return listCell(name, symbol: "folder")
    case .local(let branch): return branchRow(branch, entry: entry, local: branch)
    case .tracking(let selection):
      let local = model.branches.first { $0.name == selection.localName }
      return branchRow(selection.branch, entry: entry, local: local)
    case .remote(let remote):
      let id = HistoryReferenceFilterID.remoteID(remote.name)
      let hidden = model.isHistoryReferenceHidden(id)
      let cell = ReferenceCell(
        title: listCell(remote.name, symbol: "network", color: .controlAccentColor),
        actions: row([hideButton(id, hidden: hidden)], spacing: 2), active: hidden)
      return cell.help(remote.fetchURL)
    case .stash(let stash):
      return listCell(stash.message, symbol: "tray").help("\(stash.reference) · \(stash.message)")
    case .tag(let tag):
      let info = tag.isSigned ? "Signed tag" : tag.isAnnotated ? "Annotated tag" : "Tag"
      let title = listCell(
        tag.name, symbol: tag.isSigned ? "checkmark.seal" : "tag", trailing: tag.target.shortened)
      return referenceRow(
        title, entry: entry, description: "\(info) · \(tag.name) · \(tag.target.shortened)")
    case .submodule(let module):
      let state: String =
        switch module.state {
        case .notInitialized: "Not initialized"
        case .upToDate: module.commit.shortened
        case .differentCommit: "Changed"
        case .conflicted: "Conflict"
        }
      return listCell(module.path, symbol: "shippingbox", trailing: state)
        .help(
          [module.path, state, module.describe, module.url].compactMap { $0 }.joined(
            separator: "\n"))
    }
  }

  private func branchRow(_ branch: Branch, entry: SidebarEntry, local: Branch?) -> NSView {
    let current = branch.isCurrent
    let name = String(branch.name.split(separator: "/").last ?? "")
    let title = label(name, current ? .headline : .body).flexible()
    title.lineBreakMode = .byTruncatingMiddle
    var parts: [NSView] = [
      icon(
        current ? "checkmark.circle.fill" : "arrow.trianglehead.branch",
        color: current ? .controlAccentColor : .secondaryLabelColor), title,
    ]
    var description = [branch.name, branch.subject]
    if current { description.append("Current branch") }
    if case .local = entry {
      if let pr = model.prByBranch[branch.name] { parts.append(pr.badge()) }
      if branch.upstreamGone {
        parts.append(icon("exclamationmark.triangle", color: .systemOrange))
        description.append("Upstream branch is gone")
      } else if let upstream = branch.upstream {
        description.append("Tracking \(upstream)")
        var divergence = ""
        if let ahead = branch.ahead, ahead > 0 { divergence += "↑\(ahead)" }
        if let behind = branch.behind, behind > 0 { divergence += "↓\(behind)" }
        if !divergence.isEmpty {
          parts.append(label(divergence, .caption1))
          description.append(divergence)
        } else if model.prByBranch[branch.name] == nil {
          parts.append(icon("link", style: .caption1))
        }
      }
    }
    if let local, let worktree = model.worktree(for: local), !local.isCurrent {
      let name =
        worktree.isPrunable
        ? "folder.badge.questionmark" : worktree.isLocked ? "lock.fill" : "folder"
      parts.append(icon(name, color: worktree.isPrunable ? .systemOrange : .secondaryLabelColor))
      description.append("Worktree \(worktree.id)")
      if let reason = worktree.lockReason { description.append("Locked \(reason)") }
      if let reason = worktree.prunableReason { description.append("Missing \(reason)") }
    }
    return referenceRow(
      row(parts, spacing: 4), entry: entry, description: description.joined(separator: "\n"))
  }

  private func referenceRow(_ title: NSView, entry: SidebarEntry, description: String) -> NSView {
    guard let id = entry.reference?.id else { return title }
    let focused = model.isHistoryReferenceFocused(id)
    let hidden = model.isHistoryReferenceHidden(id)
    let focus = iconButton(
      focused ? "Stop focusing on this reference" : "Show only this reference",
      focused ? "eye.fill" : "eye"
    ) { [model] in Task { await model.toggleHistoryFocus(id) } }
    let hide = hideButton(id, hidden: hidden)
    focus.controlSize = .small
    focus.isBordered = false
    let cell = ReferenceCell(
      title: title, actions: row([focus, hide], spacing: 2), active: focused || hidden)
    cell.setAccessibilityLabel(description)
    return cell.help(description)
  }

  private func hideButton(_ id: String, hidden: Bool) -> NSButton {
    let hide = iconButton(
      hidden ? "Show in history" : "Hide from history",
      hidden ? "eye.slash.fill" : "eye.slash"
    ) { [model] in Task { await model.toggleHistoryHidden(id) } }
    hide.controlSize = .small
    hide.isBordered = false
    return hide
  }
}

private final class ReferenceCell: NSTableCellView {
  private let actions: NSView
  private let active: Bool

  init(title: NSView, actions: NSView, active: Bool) {
    self.actions = actions
    self.active = active
    super.init(frame: .zero)
    row([title.flexible(), actions], spacing: 4).pin(to: self)
    actions.isHidden = !active
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
        owner: self))
  }

  required init?(coder: NSCoder) { fatalError() }

  override func mouseEntered(with event: NSEvent) { actions.isHidden = false }
  override func mouseExited(with event: NSEvent) { actions.isHidden = !active }
}
