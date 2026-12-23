import AppKit
import SpoonCore

extension RepositoryContext {
  func fileHistory(_ path: String) {
    let form = FormSheet("File History", detail: path, width: 890)
    let history = FileHistory(self, path: path)
    form.add(history)
    form.show(on: window)
    history.loadFirstPage()
  }

  func lineHistory(_ path: String, lines: ClosedRange<Int>) {
    let form = FormSheet("History of \(lineDescription(lines))", detail: path, width: 890)
    let list = ListPane("Commits that changed these lines", height: 42)
    let viewer = DiffPane(self, options: false)
    form.add(historySplit(list, viewer))
    form.load("Loading line history…") { [model] in
      try await model.lineHistory(path: path, lines: lines)
    } display: { [navigation] sheet, entries in
      list.cell = { entries[$0].commit.summaryCell() }
      list.selected = { indexes in viewer.show(indexes.first.map { entries[$0].diffs } ?? []) }
      list.context = { [weak sheet] index, menu in
        menu.command("Show in History") { [weak sheet] in
          navigation.revealInHistory(entries[index].commit.oid)
          sheet?.finish()
        }
      }
      list.reload(
        entries.count, selection: IndexSet(integer: 0), empty: "No commits changed these lines.")
      viewer.show(entries.first?.diffs ?? [])
    }
    form.show(on: window)
  }
}

func lineDescription(_ lines: ClosedRange<Int>) -> String {
  lines.count == 1 ? "Line \(lines.lowerBound)" : "Lines \(lines.lowerBound)–\(lines.upperBound)"
}

@MainActor
private func historySplit(_ left: NSView, _ right: NSView) -> NSSplitView {
  let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 890, height: 425))
  split.isVertical = true
  split.dividerStyle = .thin
  left.frame = NSRect(x: 0, y: 0, width: 290, height: 425)
  right.frame = NSRect(x: 291, y: 0, width: 599, height: 425)
  split.addArrangedSubview(left)
  split.addArrangedSubview(right)
  left.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
  right.widthAnchor.constraint(greaterThanOrEqualToConstant: 330).isActive = true
  return split.sized(height: 425)
}

private final class FileHistory: NSView {
  private let context: RepositoryContext
  private let path: String
  private let follow = check("Follow Renames", true)
  private let list = ListPane("File history", height: 42)
  private let detail = ContentHost()
  private var controller: CommitController?
  private var commits: [Commit] = []
  private var next: LogQuery?
  private var task: Task<Void, Never>?

  init(_ context: RepositoryContext, path: String) {
    self.context = context
    self.path = path
    super.init(frame: .zero)
    follow.onPress = { [weak self] in self?.loadFirstPage() }
    list.cell = { [weak self] index in
      guard let self else { return NSView() }
      if self.commits.indices.contains(index) { return self.commits[index].summaryCell() }
      if let query = self.next, self.task == nil { self.load(query) }
      return centered(spinner(), margin: 0)
    }
    list.canSelect = { [weak self] index in self?.commits.indices.contains(index) == true }
    list.selected = { [weak self] indexes in self?.show(indexes.first) }
    column([row([follow, spacer()]), historySplit(list, detail)]).pin(to: self)
  }

  required init?(coder: NSCoder) { fatalError() }
  deinit { task?.cancel() }

  func loadFirstPage() {
    task?.cancel()
    commits = []
    next = nil
    list.reload(0, empty: "Loading file history…")
    show(nil)
    load(LogQuery(path: path, followRenames: follow.checked, maxCount: 200))
  }

  private func load(_ query: LogQuery) {
    task = Task { [weak self, model = context.model] in
      do {
        let page = try await model.fileHistory(query)
        guard let self, !Task.isCancelled else { return }
        self.commits += page.commits
        self.next = page.hasMore ? query.next() : nil
        self.task = nil
        let selected = query.skip == 0 ? IndexSet(integer: 0) : self.list.table.selectedRowIndexes
        self.list.reload(
          self.commits.count + (page.hasMore ? 1 : 0),
          selection: selected, empty: "No commits include this path.")
        if query.skip == 0 { self.show(self.commits.indices.first) }
      } catch {
        guard let self, !Task.isCancelled else { return }
        self.task = nil
        self.next = nil
        self.list.reload(
          self.commits.count, selection: self.list.table.selectedRowIndexes,
          empty: error.localizedDescription)
        if !self.commits.isEmpty {
          self.hostWindow?.message("Could Not Load File History", error.localizedDescription)
        }
      }
    }
  }

  private func show(_ index: Int?) {
    if let index, commits.indices.contains(index) {
      controller = CommitController(context, oid: commits[index].oid, embedded: true)
    } else {
      controller = nil
    }
    detail.content =
      controller?.view
      ?? placeholder("No Commit Selected", "Select a commit to inspect its changes.")
  }
}
