import AppKit
import SpoonCore

/// Shared patch viewer for Changes, commits, stashes, and history sheets.
final class DiffPane: NSView {
  private let context: RepositoryContext
  private var model: RepositoryModel { context.model }
  private let area: ChangeArea?
  private let selectedLines = column(spacing: 0)
  let patch = PatchScrollView()
  private var files: [FileDiff] = []
  private var ignoringWhitespace = false
  private let whitespace = check("Ignore Whitespace")
  private let words = check("Highlight Changed Words")

  init(_ context: RepositoryContext, area: ChangeArea? = nil, options: Bool = true) {
    self.context = context
    self.area = area
    super.init(frame: .zero)
    whitespace.onPress = { [weak self] in
      self?.model.diffIgnoresWhitespace = self?.whitespace.checked == true
    }
    words.onPress = { [weak self] in
      self?.model.diffHighlightsWordChanges = self?.words.checked == true
    }
    whitespace.controlSize = .small
    words.controlSize = .small
    whitespace.toolTip = "Turn off Ignore Whitespace to stage or discard hunks and lines"
    words.toolTip = "Highlight changed words within modified lines"
    let optionsBar = WrappingLayout([whitespace, words], spacing: 14).inset(8)
    selectedLines.isHidden = true
    let rows: [NSView] =
      options ? [optionsBar, divider(), selectedLines, patch] : [selectedLines, patch]
    column(rows, spacing: 0).pin(to: self)
    patch.controls = { [weak self] file, hunk in self?.buttons(file, hunk: hunk) ?? [] }
    patch.canSelect = { [weak self] file, hunk in
      guard let self, !file.isBinary,
        !hunk.lines.contains(where: { $0.kind == .noNewlineMarker })
      else { return false }
      return self.area == nil || self.editable(file)
    }
    patch.onSelection = { [weak self] selection in self?.showSelection(selection) }
    patch.onApply = { [weak self] in self?.applySelection() }
    trackUI { [weak self] in
      guard let self else { return }
      self.whitespace.checked = self.model.diffIgnoresWhitespace
      self.words.checked = self.model.diffHighlightsWordChanges
      self.patch.highlights = self.model.diffHighlightsWordChanges
    }
  }

  required init?(coder: NSCoder) { fatalError() }

  func show(_ files: [FileDiff], loader: DiffImageLoader? = nil) {
    self.files = files
    ignoringWhitespace = model.diffIgnoresWhitespace
    patch.imageLoader = loader
    patch.show(files)
  }

  private func editable(_ file: FileDiff) -> Bool {
    !ignoringWhitespace && !model.diffIgnoresWhitespace && file.kind == .modified && !file.isBinary
      && (area == .staged || area == .unstaged)
  }

  private func buttons(_ file: FileDiff, hunk: Hunk) -> [NSView] {
    guard editable(file) else { return [] }
    let stage = area == .unstaged
    let apply = ActionButton(
      stage ? "Stage Hunk" : "Unstage Hunk", symbol: stage ? "plus.circle" : "minus.circle"
    ) {
      [weak self] in
      guard let self, editable(file), !context.busy else { return }
      patch.selection = nil
      Task { [model] in
        if stage {
          await model.stageHunk(hunk.id, of: file)
        } else {
          await model.unstageHunk(hunk.id, of: file)
        }
      }
    }
    var buttons = [apply]
    if stage && !hunk.lines.contains(where: { $0.kind == .noNewlineMarker }) {
      buttons.append(
        ActionButton("Discard Hunk…", symbol: "arrow.uturn.backward") { [weak self] in
          self?.discard(file, hunk: hunk, offsets: nil)
        })
    }
    for button in buttons {
      button.controlSize = .small
      trackUI { [weak button, weak self] in
        guard let self, let button else { return }
        button.isEnabled = !self.context.busy && self.editable(file)
      }
    }
    return buttons
  }

  private func selected(_ selection: DiffLineSelection) -> (FileDiff, Hunk)? {
    guard let file = files.first(where: { $0.id == selection.fileID }),
      let hunk = file.hunks.first(where: { $0.id == selection.hunkID })
    else { return nil }
    return (file, hunk)
  }

  private func showSelection(_ selection: DiffLineSelection?) {
    selectedLines.isHidden = selection == nil
    guard let selection, let (file, hunk) = selected(selection) else {
      selectedLines.replace(with: [])
      return
    }
    let count = selection.offsets.count
    let action = area == .unstaged ? "Stage" : area == .staged ? "Unstage" : "Copy"
    var buttons = [
      ActionButton("\(action) Selected Lines") { [weak self] in self?.applySelection() }
    ]
    if area == .unstaged {
      buttons.append(
        ActionButton("Discard Selected Lines…") { [weak self] in
          self?.discard(file, hunk: hunk, offsets: selection.offsets)
        })
    }
    if area != nil {
      for button in buttons {
        trackUI { [weak self, weak button] in
          guard let self else { return }
          button?.isEnabled = !self.context.busy && self.editable(file)
        }
      }
    }
    buttons.append(ActionButton("Deselect") { [weak self] in self?.patch.selection = nil })
    for button in buttons { button.controlSize = .small }
    let summary = label(
      "\(count) \(count == 1 ? "line" : "lines") selected", .callout, color: .secondaryLabelColor)
    selectedLines.replace(with: [WrappingLayout([summary] + buttons).inset(8), divider()])
  }

  private func applySelection() {
    guard let selection = patch.selection, let (file, hunk) = selected(selection) else { return }
    if area == nil {
      copyText(selection.offsets.sorted().map { hunk.lines[$0].text }.joined(separator: "\n"))
      return
    }
    guard !context.busy, editable(file) else { return }
    patch.selection = nil
    Task { [model, area] in
      if area == .unstaged {
        await model.stageLines(selection.offsets, of: hunk.id, in: file)
      } else {
        await model.unstageLines(selection.offsets, of: hunk.id, in: file)
      }
    }
  }

  private func discard(_ file: FileDiff, hunk: Hunk, offsets: Set<Int>?) {
    guard !context.busy, area == .unstaged, editable(file) else { return }
    let count = offsets?.count ?? DiffPatchBuilder.changedLineOffsets(of: hunk).count
    hostWindow?.confirm(
      "Discard \(count) changed line\(count == 1 ? "" : "s")?",
      "This permanently reverts the selected changes in \(file.path).", action: "Discard Changes"
    ) { [weak self] in
      guard let self, !context.busy, editable(file), files.contains(file) else { return }
      patch.selection = nil
      Task { [model] in
        if let offsets {
          await model.discardLines(offsets, of: hunk.id, in: file)
        } else {
          await model.discardHunk(hunk.id, of: file)
        }
      }
    }
  }
}
