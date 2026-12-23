import AppKit
import SpoonCore

/// The graph and search share a table. Keep row lookups separate from
/// selection so a click never walks the history or rebuilds reference labels.
final class HistoryController: RepositoryController {
  private let list = ListPane("History", height: 42, multiple: true, style: .plain)
  private let search = SearchField("Search history")
  private let scope = Choice("Search in", ["Message", "Author", "Code", "Changed Lines (Regex)"])
  private var focus: HistoryFocus?
  private var graph: [GraphRow] = []
  private var laneSpacing: CGFloat = 12
  private var labels: [ObjectID: [HistoryReferenceLabel]] = [:]
  private var indexes: [String: Int] = [:]
  private var selection: Set<String> = []
  private var query: HistorySearch?
  private var results: [Commit] = []
  private var nextPage: Int?
  private var focusTask: Task<Void, Never>?
  private var searchTask: Task<Void, Never>?
  private var pageTask: Task<Void, Never>?

  deinit {
    focusTask?.cancel()
    searchTask?.cancel()
    pageTask?.cancel()
  }

  override func loadView() {
    view = NSView()
    scope.changed = { [weak self] in self?.submit() }
    search.changed = { [weak self] text in if text.trimmed.isEmpty { self?.submit() } }
    search.submitted = { [weak self] in self?.submit() }
    search.placeholderString = "Search commit messages"
    let fetch = ActionButton("Fetch More…") { [navigation] in navigation.present(.fetchHistory) }
    let shallow = row([
      icon("clock.badge.questionmark"),
      label("Shallow clone", color: .secondaryLabelColor).flexible(), fetch,
    ]).inset(8)
      .help("Commits older than this clone’s boundary aren’t downloaded.")
    trackUI { [weak self, weak fetch, weak shallow] in
      guard let self else { return }
      shallow?.isHidden = !self.model.isShallow
      fetch?.isEnabled = !self.context.busy
    }
    list.table.intercellSpacing = .zero
    list.cell = { [weak self] in self?.makeCell($0) ?? NSView() }
    list.canSelect = { [weak self] index in index < (self?.commitCount ?? 0) }
    list.selected = { [weak self] selected in
      guard let self else { return }
      self.focusTask?.cancel()
      self.navigation.selectedCommitIDs = Set(selected.compactMap { self.commit(at: $0)?.id })
    }
    list.context = { [weak self] index, menu in
      guard let self, let commit = self.commit(at: index) else { return }
      let selected = self.list.table.selectedRowIndexes
      let commits = selected.contains(index) ? selected.compactMap(self.commit(at:)) : [commit]
      self.context.commitMenu(menu, commits: commits, labels: self.labels[commit.oid] ?? [])
    }
    list.table.onCopy = { [weak self] in
      guard let self else { return }
      let ids = self.list.table.selectedRowIndexes.compactMap { self.commit(at: $0)?.id }
      if !ids.isEmpty { copyText(ids.joined(separator: "\n")) }
    }
    column(
      [row([scope, search]).inset(8), shallow, divider(), list.flexible(.vertical)], spacing: 0
    ).pin(to: view)
    trackUI { [weak self] in self?.refreshGraph() }
    trackUI { [weak self] in
      guard let self else { return }
      self.selection = self.navigation.selectedCommitIDs
      self.list.select(self.selectionIndexes, scroll: self.selection.count == 1)
    }
    trackUI { [weak self] in self?.updateFocus() }
  }

  private var commitCount: Int { query == nil ? graph.count : results.count }
  private var selectionIndexes: IndexSet { IndexSet(selection.compactMap { indexes[$0] }) }

  private func commit(at index: Int) -> Commit? {
    guard (0..<commitCount).contains(index) else { return nil }
    return query == nil ? graph[index].commit : results[index]
  }

  private func makeCell(_ index: Int) -> NSView {
    guard let commit = commit(at: index) else {
      requestNextPage()
      return centered(spinner(), margin: 0)
    }
    if query != nil { return commit.summaryCell() }
    let graphRow = graph[index]
    var parts: [NSView] = []
    if let refs = labels[commit.oid], let first = refs.first {
      parts.append(context.referenceButton(first, focus: focus?.reference))
      if refs.count > 1 {
        let more = MenuButton("+\(refs.count - 1)") { [context] menu in
          context.referenceMenus(menu, labels: refs)
        }
        more.controlSize = .mini
        more.toolTip = refs.map(\.descriptionText).joined(separator: "\n")
        parts.append(more)
      }
    }
    if commit.isMerge { parts.append(icon("arrow.triangle.merge", style: .caption1)) }
    parts.append(label(commit.subject).flexible())
    let info = column(
      [row(parts, spacing: 4), label(commit.summary, .caption1, color: .secondaryLabelColor)],
      spacing: 2)
    return row([CommitGraphView(graphRow, laneSpacing: laneSpacing), info.flexible()], spacing: 5)
      .help("\(commit.subject)\n\(commit.summary)")
  }

  private func refreshGraph() {
    graph = model.historyRows
    laneSpacing = CommitGraphView.spacing(lanes: graph.lazy.map(\.laneCount).max() ?? 1)
    labels = HistoryReferenceLabelBuilder.build(
      branches: model.branches, remoteBranchesByRemote: model.remoteBranchesByRemote,
      worktrees: model.worktrees, tags: model.tags, stashes: model.stashes,
      activeWorktreeRoot: model.repository.rootURL, selectedReference: resolvedFocus?.reference,
      visibleReferenceIDs: model.visibleHistoryReferenceIDs)
    let loading = model.isLoadingHistory
    let more = model.hasMoreHistory
    guard query == nil else { return }
    reload(more: more, message: loading ? "Loading history…" : "No commits yet.")
  }

  private func reload(more: Bool, message: String) {
    let needsReveal = selection.count == 1 && selectionIndexes.isEmpty
    indexes.removeAll(keepingCapacity: true)
    for index in 0..<commitCount {
      if let commit = commit(at: index) { indexes[commit.id] = index }
    }
    list.reload(commitCount + (more ? 1 : 0), selection: selectionIndexes, empty: message)
    if needsReveal, let row = selectionIndexes.first { list.table.scrollRowToVisible(row) }
  }

  private var resolvedFocus: HistoryFocus? {
    switch navigation.sidebarSelection {
    case .branch(let name):
      if let branch = model.branches.first(where: { $0.name == name }) {
        return HistoryFocus(tip: branch.tip, reference: .localBranch(name))
      }
    case .remoteBranch(let remote, let name):
      if let branch = model.remoteBranchesByRemote[remote]?.first(where: { $0.name == name }) {
        return HistoryFocus(tip: branch.tip, reference: .remoteBranch(remote: remote, name: name))
      }
    case .tag(let name):
      if let tag = model.tags.first(where: { $0.name == name }) {
        return HistoryFocus(tip: tag.target, reference: .tag(name))
      }
    case .history: return nil
    default: break
    }
    return navigation.historyFocus
  }

  private func updateFocus() {
    let next = resolvedFocus
    let reveal = navigation.commitToReveal
    let restoring =
      focusTask == nil && next != nil && next == navigation.historyFocus
      && navigation.selectedCommitID != nil
    guard focusTask == nil || focus != next || reveal != nil else { return }
    if reveal != nil { navigation.commitToReveal = nil }
    focus = next
    navigation.historyFocus = next
    if query != nil {
      search.stringValue = ""
      submit()
    }
    focusTask?.cancel()
    focusTask = Task { [weak self, model] in
      do {
        while model.isLoadingHistory { try await Task.sleep(for: .milliseconds(20)) }
        try Task.checkCancellation()
        await model.loadHistoryIfNeeded()
        guard let target = reveal ?? (restoring ? nil : next?.tip) else { return }
        try Task.checkCancellation()
        guard await model.ensureCommitLoaded(target) else { return }
        guard !Task.isCancelled, let self, self.query == nil else { return }
        self.navigation.selectedCommitID = target.rawValue
        if let index = self.indexes[target.rawValue] { self.list.table.scrollRowToVisible(index) }
      } catch {}
    }
  }

  private func submit() {
    let field = HistorySearch.Field.allCases[scope.indexOfSelectedItem]
    search.placeholderString =
      switch field {
      case .message: "Search commit messages"
      case .author: "Search authors"
      case .code: "Search added or removed code"
      case .changedLines: "Regular expression"
      }
    searchTask?.cancel()
    searchTask = nil
    results.removeAll()
    nextPage = nil
    query = search.stringValue.trimmed.nonEmpty.map { HistorySearch(text: $0, field: field) }
    if let query {
      // Details and menu actions must never refer to a commit from a
      // previous query while the new result list is empty.
      selection = []
      navigation.selectedCommitIDs = []
      reload(more: false, message: "Searching…")
      loadResults(query, skip: 0)
    } else {
      refreshGraph()
      list.select(selectionIndexes, scroll: true)
    }
  }

  private func requestNextPage() {
    if let query {
      if let nextPage, searchTask == nil { loadResults(query, skip: nextPage) }
    } else if pageTask == nil, model.hasMoreHistory, !model.isLoadingHistory {
      pageTask = Task { [weak self, model] in
        await model.loadMoreHistory()
        self?.pageTask = nil
      }
    }
  }

  private func loadResults(_ query: HistorySearch, skip: Int) {
    searchTask = Task { [weak self, model] in
      do {
        let page = try await model.searchHistory(query, skip: skip)
        guard !Task.isCancelled, let self else { return }
        self.searchTask = nil
        self.results += page.commits
        self.nextPage = page.hasMore ? skip + 200 : nil
        self.reload(more: page.hasMore, message: "No matching commits.")
      } catch {
        guard !Task.isCancelled, let self else { return }
        self.searchTask = nil
        self.nextPage = nil
        self.reload(more: false, message: error.localizedDescription)
        if !self.results.isEmpty {
          self.context.window?.message("Could Not Search History", error.localizedDescription)
        }
      }
    }
  }
}

extension Commit {
  var summary: String {
    "\(oid.shortened)   \(authorName)   \(committedAt.formatted(.relative(presentation: .named)))"
  }

  @MainActor func summaryCell() -> NSView {
    listCell(subject, summary, symbol: isMerge ? "arrow.triangle.merge" : nil)
  }
}

final class ReflogController: RepositoryController {
  private let list = ListPane("Reflog", height: 42)
  private var entries: [ReflogEntry] = []
  private var task: Task<Void, Never>?

  deinit { task?.cancel() }

  override func loadView() {
    view = list
    list.cell = { [weak self] index in
      guard let entry = self?.entries[index] else { return NSView() }
      return listCell(
        entry.subject,
        "\(entry.selector)   \(entry.oid.shortened)   \(entry.date.formatted(.relative(presentation: .named)))"
      )
    }
    list.selected = { [weak self] indexes in self?.select(indexes.first) }
    list.context = { [weak self] index, menu in
      guard let self else { return }
      let entry = self.entries[index]
      self.context.revisionMenu(
        menu, oid: entry.oid, start: entry.selector, title: "\(entry.selector) — \(entry.subject)")
    }
    list.reload(0, empty: "Loading reflog…")
    task = Task { [weak self, model] in
      do {
        let entries = try await model.reflog()
        guard !Task.isCancelled, let self else { return }
        self.entries = entries
        let index =
          entries.firstIndex { $0.selector == self.navigation.selectedReflogSelector }
          ?? entries.indices.first
        self.list.reload(
          entries.count, selection: index.map(IndexSet.init(integer:)) ?? [],
          empty: "No reflog entries.")
        self.select(index)
      } catch {
        self?.list.reload(0, empty: error.localizedDescription)
      }
    }
  }

  private func select(_ index: Int?) {
    let entry = index.map { entries[$0] }
    navigation.selectedReflogSelector = entry?.selector
    navigation.selectedReflogOID = entry?.oid
  }
}
