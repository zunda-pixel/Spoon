import AppKit
import SpoonCore

extension RepositoryContext {
  func codeSearch() {
    let form = FormSheet("Search Code", width: 810)
    let content = CodeSearchView(self, form: form)
    form.add(content)
    form.cancelButton.keyEquivalent = "\u{1b}"
    form.initialFirstResponder = content.pattern
    form.show(on: window)
  }
}

private final class CodeSearchView: NSView {
  private enum Result {
    case file(String, Int)
    case line(CodeSearchMatch)
  }

  private let context: RepositoryContext
  private weak var form: FormSheet?
  let pattern = SearchField("Search code")
  private let paths = InputField("Limit to files", prompt: "Files, e.g. *.swift Sources/")
  private let revision: Choice
  private let revisions: [String]
  private let matchCase = check("Match Case")
  private let whole = check("Whole Word")
  private let regex = check("Regular Expression")
  private let untracked = check("Include Untracked")
  private let search = ActionButton("Search", enabled: false)
  private let summary = note("Find text in tracked files with git grep.")
  private let outline = OutlinePane<Result>("Matching lines")
  private var query: CodeSearchQuery?

  init(_ context: RepositoryContext, form: FormSheet) {
    self.context = context
    self.form = form
    let branches = context.model.branches.map(\.name)
    let tags = context.model.tags.map(\.name)
    revisions = branches.map { "refs/heads/\($0)" } + tags.map { "refs/tags/\($0)" }
    revision = Choice(
      "Search in", ["Working Tree"] + branches.map { "Branch · \($0)" } + tags.map { "Tag · \($0)" }
    )
    super.init(frame: .zero)
    pattern.changed = { [weak self] value in
      self?.search.isEnabled = !value.isEmpty
      if value.isEmpty { self?.clear() }
    }
    pattern.submitted = { [weak self] in self?.submit() }
    paths.onReturn = { [weak self] in self?.submit() }
    search.keyEquivalent = "\r"
    search.onPress = { [weak self] in self?.submit() }
    for toggle in [matchCase, whole, regex, untracked] {
      toggle.controlSize = .small
      toggle.onPress = { [weak self] in self?.submit() }
    }
    regex.toolTip = "POSIX extended regular expression (git grep -E)"
    revision.changed = { [weak self] in
      guard let self else { return }
      self.untracked.isEnabled = self.revision.indexOfSelectedItem == 0
      self.submit()
    }
    outline.cell = { [weak self] value in
      switch value {
      case .file(let path, let count):
        return listCell(path, symbol: "doc.text", trailing: "\(count)")
      case .line(let match): return self?.cell(match) ?? NSView()
      }
    }
    outline.activate = { [weak self] value in
      guard let self, case .line(let match) = value, self.query?.revision == nil else { return }
      NSWorkspace.shared.open(self.context.model.repository.rootURL.appending(path: match.path))
    }
    outline.context = { [weak self] value, menu in
      guard case .line(let match) = value else { return }
      self?.addActions(match, to: menu)
    }
    let options = row([matchCase, whole, regex, untracked, spacer()], spacing: 16)
    column([
      row([pattern, search]), row([revision.sized(width: 265), paths]), options, divider(),
      summary, outline.sized(height: 320),
    ]).pin(to: self)
  }

  required init?(coder: NSCoder) { fatalError() }

  private func clear() {
    form?.operation = nil
    query = nil
    outline.reload([], selecting: { _ in false })
    summary.stringValue = "Find text in tracked files with git grep."
    form?.report()
  }

  private func submit() {
    guard !pattern.stringValue.isEmpty else {
      clear()
      return
    }
    let index = revision.indexOfSelectedItem - 1
    let request = CodeSearchQuery(
      pattern: pattern.stringValue,
      revision: revisions.indices.contains(index) ? revisions[index] : nil,
      matchesCase: matchCase.checked, matchesWholeWord: whole.checked,
      syntax: regex.checked ? .regularExpression : .literal,
      includesUntracked: untracked.isEnabled && untracked.checked,
      paths: paths.value.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init))
    query = request
    summary.stringValue = ""
    outline.reload([], selecting: { _ in false })
    form?.load("Searching…") { [model = context.model] in
      try await model.searchCode(request)
    } display: { [weak self] _, result in
      guard let self else { return }
      let files = result.files
      let nodes = files.map { file in
        OutlineNode<Result>(
          .file(file.path, file.matches.count),
          children: file.matches.map { OutlineNode(.line($0)) }, group: true)
      }
      self.outline.reload(nodes, selecting: { _ in false })
      let count = result.matches.count
      let text =
        "\(count) \(count == 1 ? "line" : "lines") in \(files.count) \(files.count == 1 ? "file" : "files")"
      self.summary.stringValue =
        result.isTruncated
        ? "Showing the first \(text). Narrow the search to see the rest."
        : (count == 0 ? "No matches." : text)
    }
  }

  private func cell(_ match: CodeSearchMatch) -> NSView {
    let number = label(String(match.lineNumber), .caption1, color: .secondaryLabelColor).sized(
      width: 48)
    number.alignment = .right
    number.setAccessibilityLabel("Line \(match.lineNumber)")
    let text = String(match.text.drop(while: { $0 == " " || $0 == "\t" }))
    let line = label("").help(match.text)
    let value = NSMutableAttributedString(
      string: text,
      attributes: [
        .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
      ])
    for range in query?.matchRanges(in: text) ?? [] {
      value.addAttributes(
        [
          .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.35),
          .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
        ],
        range: NSRange(range, in: text))
    }
    line.attributedStringValue = value
    return row([number, line.flexible()])
  }

  private func addActions(_ match: CodeSearchMatch, to menu: NSMenu) {
    let model = context.model
    let navigation = context.navigation
    if query?.revision == nil {
      let url = model.repository.rootURL.appending(path: match.path)
      menu.command("Open") { NSWorkspace.shared.open(url) }
      menu.command("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
      menu.separate()
      menu.command("Blame…") { [weak form] in
        form?.replace(with: .blame(path: match.path), in: navigation)
      }
      menu.command(
        "Show History of This Line…", enabled: !model.hasUncommittedChanges(at: match.path)
      ) { [weak form] in
        form?.replace(
          with: .lineHistory(path: match.path, lines: match.lineNumber...match.lineNumber),
          in: navigation)
      }
    }
    menu.command("Show File History…") { [weak form] in
      form?.replace(with: .fileHistory(path: match.path), in: navigation)
    }
    menu.separate()
    menu.command("Copy Line") { copyText(match.text) }
    menu.command("Copy Path") { copyText("\(match.path):\(match.lineNumber)") }
  }
}
