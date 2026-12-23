import AppKit
import SpoonCore

extension RepositoryContext {
  func ignoredFiles() {
    let form = FormSheet("Ignored Files", width: 710)
    let content = IgnoredFiles(self, form: form)
    form.add(content)
    form.show(on: window)
    content.loadPaths()
  }
}

private final class IgnoredFiles: NSView {
  private let model: RepositoryModel
  private weak var form: FormSheet?
  private let query = InputField("Check a path", prompt: "Repository-relative path")
  private let result = column()
  private let summary = note("")
  private let list = ListPane("Ignored paths", height: 42, multiple: true)
  private let deleteAll = ActionButton("Delete All Ignored Files…", enabled: false)
  private var paths: [RepositoryModel.IgnoredPath] = []
  private var checkTask: Task<Void, Never>?

  init(_ context: RepositoryContext, form: FormSheet) {
    model = context.model
    self.form = form
    super.init(frame: .zero)
    let check = ActionButton("Check", enabled: false) { [weak self] in self?.checkPath() }
    query.onReturn = { [weak self] in self?.checkPath() }
    query.onChange = { [weak self, weak check] in
      guard let self else { return }
      self.checkTask?.cancel()
      self.result.replace(with: [])
      check?.isEnabled = !self.query.value.isEmpty
      self.form?.refreshForm()
    }
    list.cell = { [weak self] index in
      guard let entry = self?.paths[index] else { return NSView() }
      return listCell(
        entry.path, entry.rule?.summary, symbol: entry.path.hasSuffix("/") ? "folder" : "doc")
    }
    list.context = { [weak self] index, menu in self?.addActions(index, to: menu) }
    list.table.onDelete = { [weak self] in
      guard let self else { return }
      let selected = self.list.table.selectedRowIndexes.map { self.paths[$0].path }
      if !selected.isEmpty { self.confirmDelete(selected) }
    }
    deleteAll.hasDestructiveAction = true
    deleteAll.onPress = { [weak self] in self?.confirmDelete([]) }
    form.extra.addArrangedSubview(deleteAll)
    column([row([query, check]), result, divider(), summary, list.sized(height: 310)]).pin(to: self)
  }

  required init?(coder: NSCoder) { fatalError() }
  deinit { checkTask?.cancel() }

  func loadPaths() {
    deleteAll.isEnabled = false
    form?.load("Finding ignored paths…") { [model] in
      try await model.ignoredPaths()
    } display: { [weak self] _, values in
      guard let self else { return }
      self.paths = values.paths
      let count = self.paths.count
      let prefix = values.isTruncated ? "Showing the first " : ""
      self.summary.stringValue = "\(prefix)\(count) ignored \(count == 1 ? "path" : "paths")"
      self.list.reload(count, empty: "No untracked files match an ignore rule.")
      self.deleteAll.isEnabled = count > 0
    }
  }

  private func addActions(_ index: Int, to menu: NSMenu) {
    let entry = paths[index]
    let selection = list.table.selectedRowIndexes
    let targets = selection.contains(index) ? selection.map { paths[$0].path } : [entry.path]
    menu.command("Reveal in Finder") { [model] in
      NSWorkspace.shared.activateFileViewerSelecting(
        targets.map { model.repository.rootURL.appending(path: $0) })
    }
    if let rule = entry.rule {
      menu.command("Open \(rule.source)") { [weak self] in self?.open(rule) }
    }
    menu.command("Copy Path") { copyText(targets.joined(separator: "\n")) }
    menu.separate()
    menu.command("Delete…", enabled: !model.isBusy, destructive: true) { [weak self] in
      self?.confirmDelete(targets)
    }
  }

  private func confirmDelete(_ targets: [String]) {
    guard !model.isBusy, !paths.isEmpty else { return }
    let title =
      switch targets.count {
      case 0: "Delete every ignored file and folder?"
      case 1: "Delete “\(targets[0])”?"
      default: "Delete \(targets.count) ignored paths?"
      }
    form?.confirm(
      title,
      "Git permanently removes these files from disk without using the Trash. Tracked files and other untracked files remain.",
      action: "Delete"
    ) { [weak self, model] in
      self?.form?.report("Deleting ignored files…", busy: true)
      Task { [weak self] in
        await model.deleteIgnored(targets)
        self?.loadPaths()
      }
    }
  }

  private func checkPath() {
    let path = query.value.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
    guard !path.isEmpty else { return }
    checkTask?.cancel()
    checkTask = Task { [weak self, model] in
      do {
        let status = try await model.ignoreStatus(of: path)
        guard let self, !Task.isCancelled else { return }
        let message: String
        var rule: IgnoreRule?
        switch status {
        case .tracked: message = "This file is tracked. Ignore rules don’t apply."
        case .notIgnored: message = "No ignore rule matches this path."
        case .ignored(let value):
          rule = value
          message = "Ignored by \(value.summary)"
        case .reincluded(let value):
          rule = value
          message = "Re-included by \(value.summary)"
        }
        var views: [NSView] = [note(message).flexible()]
        if let rule { views.append(ActionButton("Open") { [weak self] in self?.open(rule) }) }
        self.result.replace(with: [row(views)])
      } catch {
        guard !Task.isCancelled else { return }
        self?.result.replace(with: [note(error.localizedDescription)])
      }
      self?.form?.refreshForm()
    }
  }

  private func open(_ rule: IgnoreRule) {
    let path = (rule.source as NSString).expandingTildeInPath
    let url =
      path.hasPrefix("/") ? URL(filePath: path) : model.repository.rootURL.appending(path: path)
    NSWorkspace.shared.open(url)
  }
}

extension IgnoreRule {
  fileprivate var summary: String { "\(source):\(line)   \(pattern)" }
}
