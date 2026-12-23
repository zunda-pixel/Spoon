import AppKit
import SpoonCore

extension RepositoryContext {
  func blame(_ path: String) {
    let form = FormSheet("Blame", detail: path, width: 840)
    let content = BlameView(self, path: path, form: form)
    form.add(content)
    form.show(on: window)
    content.reload()
  }
}

extension FormSheet {
  func replace(
    with next: RepositoryNavigationState.ActiveSheet, in navigation: RepositoryNavigationState
  ) {
    let previous = onDismiss
    onDismiss = {
      previous?()
      navigation.present(next)
    }
    finish()
  }
}

private final class BlameView: NSView {
  private let context: RepositoryContext
  private weak var form: FormSheet?
  private let path: String
  private let list = ListPane("Blame lines", height: 22, multiple: true, style: .plain)
  private let history = ActionButton("Show Line History…", enabled: false)
  private let skip = check("Skip listed commits", true)
  private let restore = ActionButton("Stop Skipping")
  private let hint = note("Shift-click to select a range of lines.")
  private let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
  private var lines: [BlameLine] = []
  private var settings = BlameIgnoreSettings()
  private var ignoring: [BlameCommit] = []

  init(_ context: RepositoryContext, path: String, form: FormSheet) {
    self.context = context
    self.path = path
    self.form = form
    super.init(frame: .zero)
    skip.isHidden = true
    restore.isHidden = true
    skip.onPress = { [weak self] in self?.reload() }
    restore.onPress = { [weak self] in
      self?.ignoring = []
      self?.reload()
    }
    history.onPress = { [weak self] in
      guard let self, let range = self.selectedLines else { return }
      self.form?.replace(
        with: .lineHistory(path: self.path, lines: range), in: self.context.navigation)
    }
    list.table.intercellSpacing = .zero
    list.sized(height: 375)
    list.cell = { [weak self] index in self?.cell(index) ?? NSView() }
    list.heightForRow = { [weak self] index in self?.height(index) ?? 22 }
    list.selected = { [weak self] _ in self?.selectionChanged() }
    list.activate = { [weak self] index in
      guard let self else { return }
      self.showInHistory(self.lines[index].commit)
    }
    list.context = { [weak self] index, menu in self?.addActions(index, to: menu) }
    list.table.onCopy = { [weak self] in self?.copyLines() }
    let bar = row([skip, restore, spacer(), history])
    column([bar, hint, list]).pin(to: self)
  }

  required init?(coder: NSCoder) { fatalError() }

  func reload() {
    let revisions = ignoring.map(\.oid)
    let skipListed = skip.checked
    form?.load("Loading blame…") { [path, model = context.model] in
      let settings = await model.blameIgnoreSettings()
      let options = settings.options(skippingListedCommits: skipListed, ignoring: revisions)
      return (settings, try await model.blame(path: path, options: options))
    } display: { [weak self] _, result in
      guard let self else { return }
      self.settings = result.0
      self.lines = result.1
      self.skip.title = "Skip commits listed in \(self.settings.listFileForAdding)"
      self.skip.isHidden = !self.settings.hasList
      self.restore.isHidden = self.ignoring.isEmpty
      self.restore.title = "Stop Skipping (\(self.ignoring.count))"
      self.restore.toolTip = self.ignoring.map { "\($0.oid.shortened) \($0.summary)" }.joined(
        separator: "\n")
      self.list.reload(
        self.lines.count, selection: self.list.table.selectedRowIndexes,
        empty: "There are no lines to blame.")
      self.selectionChanged()
    }
  }

  private var selectedLines: ClosedRange<Int>? {
    let indexes = list.table.selectedRowIndexes
    guard let first = indexes.first, let last = indexes.last, last < lines.count,
      last - first + 1 == indexes.count
    else { return nil }
    return lines[first].lineNumber...lines[last].lineNumber
  }

  private func selectionChanged() {
    let modified = context.model.hasUncommittedChanges(at: path)
    history.isEnabled = !modified && selectedLines != nil
    history.title =
      selectedLines.map { "Show History of \(lineDescription($0))…" } ?? "Show Line History…"
    hint.stringValue =
      modified
      ? "Commit or stash changes to this file before viewing line history."
      : "Shift-click to select a range of lines."
  }

  private func height(_ index: Int) -> CGFloat {
    let text = lines[index].text
    if text.utf8.count < 50 && !text.contains("\t") { return 22 }
    let size = NSSize(width: 455, height: CGFloat.greatestFiniteMagnitude)
    let rect = (text as NSString).boundingRect(
      with: size, options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: font])
    return max(22, ceil(rect.height) + 5)
  }

  private func cell(_ index: Int) -> NSView {
    let line = lines[index]
    let commit = line.commit
    let author: NSView
    if index > 0, lines[index - 1].commit.oid == commit.oid {
      author = NSView()
    } else if commit.isUncommitted {
      author = label("Not committed yet", .caption1, color: .secondaryLabelColor)
    } else {
      let date = commit.authoredAt.formatted(date: .abbreviated, time: .omitted)
      let button = ActionButton("\(commit.oid.shortened)  \(commit.authorName)  \(date)") {
        [weak self] in
        self?.showInHistory(commit)
      }
      button.controlSize = .small
      button.isBordered = false
      button.alignment = .left
      button.lineBreakMode = .byTruncatingMiddle
      author = button.help(commit.summary)
    }
    let number = label("\(line.lineNumber)", .caption1, color: .secondaryLabelColor)
    number.font = font
    number.alignment = .right
    number.setAccessibilityLabel("Line \(line.lineNumber)")
    let text = label(line.text.isEmpty ? " " : line.text, wrap: true)
    text.font = font
    text.isSelectable = true
    return row(
      [author.sized(width: 265), number.sized(width: 45), text.flexible()], spacing: 10,
      alignment: .top)
  }

  private func showInHistory(_ commit: BlameCommit) {
    guard !commit.isUncommitted else { return }
    context.navigation.revealInHistory(commit.oid)
    form?.finish()
  }

  private func copyLines() {
    let selection = list.table.selectedRowIndexes
    if !selection.isEmpty { copyText(selection.map { lines[$0].text }.joined(separator: "\n")) }
  }

  private func addActions(_ index: Int, to menu: NSMenu) {
    let line = lines[index]
    let commit = line.commit
    menu.command("Copy Line") { copyText(line.text) }
    guard !commit.isUncommitted else { return }
    menu.command("Show in History") { [weak self] in self?.showInHistory(commit) }
    menu.separate()
    menu.command("Skip This Commit") { [weak self] in
      guard let self, !self.ignoring.contains(where: { $0.oid == commit.oid }) else { return }
      self.ignoring.append(commit)
      self.reload()
    }
    menu.command("Add to \(settings.listFileForAdding)", enabled: !context.busy) {
      [weak self, model = context.model, settings] in
      Task { [weak self] in
        if await model.addToBlameIgnoreList(commit, settings: settings) {
          self?.skip.checked = true
          self?.reload()
        }
      }
    }
  }
}
