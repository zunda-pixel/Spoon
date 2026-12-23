import AppKit
import SpoonCore

final class ChangeDetailController: RepositoryController {
  private let files: Set<FileSelection>
  private let host = ContentHost()
  private var load: Task<Void, Never>?
  private var previous: [FileDiff]?
  private var previousWhitespace: Bool?
  private var viewer: DiffPane?

  init(_ context: RepositoryContext, files: Set<FileSelection>) {
    self.files = files
    super.init(context)
  }

  isolated deinit { load?.cancel() }

  override func loadView() {
    view = host
    guard files.count == 1, let file = files.first else {
      trackUI { [weak self] in self?.showMultiple() }
      return
    }
    host.content = centered(spinner())
    trackUI { [weak self] in
      guard let self else { return }
      // Even when the porcelain status is unchanged, a refresh can replace
      // both sides of a patch. Don't start a second read mid-refresh.
      _ = self.model.status
      _ = self.model.diffIgnoresWhitespace
      guard !self.model.isRefreshing else { return }
      self.reload(file)
    }
  }

  private func showMultiple() {
    let unstaged = files.filter { $0.area != .staged }
    let staged = files.filter { $0.area == .staged }
    let plan = RepositoryModel.DiscardPlan(files)
    var actions: [NSView] = []
    if !unstaged.isEmpty {
      actions.append(
        ActionButton("Stage (\(unstaged.count))", enabled: !context.busy) { [context] in
          context.move(unstaged)
        })
    }
    if !staged.isEmpty {
      actions.append(
        ActionButton("Unstage (\(staged.count))", enabled: !context.busy) { [context] in
          context.move(staged)
        })
    }
    if !plan.isEmpty {
      let discard = ActionButton(
        plan.modifiedPaths.isEmpty ? "Delete (\(plan.count))…" : "Discard (\(plan.count))…",
        enabled: !context.busy
      ) { [context, files] in context.discard(files) }
      discard.hasDestructiveAction = true
      actions.append(discard)
    }
    let count = Set(files.map(\.path)).count
    let title =
      count == files.count
      ? "\(count) files selected"
      : "\(files.count) changes in \(count) \(count == 1 ? "file" : "files")"
    let detail =
      !staged.isEmpty && !unstaged.isEmpty
      ? "Choose whether to stage or unstage the selected changes."
      : "Press Return to \(staged.isEmpty ? "stage" : "unstage") the selected changes."
    host.content = placeholder(title, detail, symbol: "doc.on.doc", actions: actions)
  }

  private func reload(_ file: FileSelection) {
    load?.cancel()
    load = Task { [weak self, model] in
      do {
        var conflict: ConflictDocument?
        if file.area == .conflicted {
          do {
            conflict = try await model.conflictDocument(path: file.path)
          } catch RepositoryModel.ConflictEditError.notText {
            // Non-text files can be resolved as a whole, never by editing regions.
          }
          if let entry = model.status?.conflictedEntries.first(where: { $0.path == file.path }),
            conflict == nil
              || entry.conflictSideHasFile(.ours) != entry.conflictSideHasFile(.theirs)
          {
            guard !Task.isCancelled, let self else { return }
            self.previous = nil
            self.host.content = self.wholeFileConflict(entry)
            return
          }
        }
        if let conflict, !conflict.blocks.isEmpty {
          guard !Task.isCancelled, let self else { return }
          self.previous = nil
          self.host.content = self.conflictView(conflict, file: file)
          return
        }
        let diffs = try await model.diff(for: file)
        guard let self, !Task.isCancelled else { return }
        if diffs == previous, previousWhitespace == model.diffIgnoresWhitespace,
          conflict == nil
        {
          if diffs.contains(where: \.isBinary) { viewer?.patch.refreshImages() }
          return
        }
        previous = diffs
        previousWhitespace = model.diffIgnoresWhitespace
        let content: NSView
        if diffs.isEmpty && conflict == nil && model.diffIgnoresWhitespace {
          let show = ActionButton("Show Whitespace Changes") { [model] in
            model.diffIgnoresWhitespace = false
          }
          content = placeholder(
            "No Visible Changes", "Whitespace changes are hidden.", symbol: "doc", actions: [show])
        } else if diffs.isEmpty {
          content =
            conflict == nil
            ? placeholder("No Changes", "This file has no changes in this area.", symbol: "doc")
            : placeholder(
              "No Conflicts Left", "Review the file in your editor, then mark it resolved.",
              symbol: "doc")
        } else {
          let diff = viewer ?? DiffPane(context, area: file.area)
          viewer = diff
          diff.patch.fileActions = { [context] menu, diff in
            context.fileLinks(menu, path: diff.path, tracked: file.area != .untracked)
          }
          diff.show(diffs, loader: loader(for: file.area))
          content = diff
        }
        if conflict != nil {
          host.content = column([conflictHeader(file, count: 0), divider(), content], spacing: 0)
        } else {
          host.content = content
        }
      } catch {
        guard !Task.isCancelled else { return }
        self?.previous = nil
        self?.host.content = placeholder(
          "Could Not Load Diff", error.localizedDescription, symbol: "exclamationmark.triangle")
      }
    }
  }

  private func loader(for area: ChangeArea) -> DiffImageLoader {
    DiffImageLoader(model: model) { diff in
      let old: [FileVersion] =
        switch area {
        case .staged, .conflicted: [.revision("HEAD")]
        case .unstaged: [.index]
        case .untracked: []
        }
      let new: [FileVersion] = area == .staged ? [.index] : [.workingTree]
      return .init(old: diff.kind == .added ? [] : old, new: diff.kind == .deleted ? [] : new)
    }
  }

  private func wholeFileConflict(_ entry: FileStatusEntry) -> NSView {
    let kind = model.sequencerState?.kind
    let sides: [FileStatusEntry.ConflictSide] = [.ours, .theirs]
    var buttons = sides.map { side in
      let name = side.shortName(during: kind)
      let title = entry.conflictSideHasFile(side) ? "Use \(name)…" : "Accept \(name) Deletion…"
      let button = ActionButton(title) { [context] in context.resolve(entry, using: side) }
      button.hasDestructiveAction = !entry.conflictSideHasFile(side)
      return button
    }
    let mark = ActionButton("Mark Resolved") { [model] in
      Task { await model.stage(paths: [entry.path]) }
    }
    buttons.append(mark)
    for button in buttons { observeBusy(button) }
    let title = label(entry.path, .headline, wrap: true)
    title.isSelectable = true
    let detail = note(
      "Choose one side to replace the file and stage it, or resolve it in your editor and mark it resolved. If the file is missing, marking it resolved stages the deletion."
    )
    let contents = column([title, detail, WrappingLayout(buttons)])
    return VerticalScroll(contents, inset: 14)
  }

  private func conflictHeader(_ file: FileSelection, count: Int) -> NSView {
    let path = file.path
    let recorded = model.rerereResolvedPaths.contains(path)
    let title =
      count > 0
      ? "\(count) conflict\(count == 1 ? "" : "s") left"
      : recorded ? "Resolved from a recorded resolution" : "No conflict markers left"
    let heading = row([
      icon(
        count == 0 ? "checkmark.circle" : "exclamationmark.triangle",
        color: count == 0 ? .systemGreen : .systemOrange), label(title, .headline).flexible(),
    ])
    let restore = ActionButton("Restore Conflict Markers…") { [context, model] in
      context.window?.confirm(
        "Restore the conflict markers in “\(path)”?",
        "This discards resolutions and any other edits in the file.",
        action: "Restore Conflict Markers"
      ) {
        Task { await model.restoreConflictMarkers(path: path) }
      }
    }
    var actions = [restore]
    if count == 0 {
      if recorded {
        actions.append(
          ActionButton("Forget Resolution…") { [context, model] in
            context.window?.confirm(
              "Forget the recorded resolution for “\(path)”?",
              "This restores the markers so you can record a new resolution.",
              action: "Forget Resolution"
            ) {
              Task { await model.forgetRecordedResolution(path: path) }
            }
          })
      }
      actions.append(
        ActionButton("Mark Resolved") { [model] in Task { await model.stage(paths: [path]) } })
    }
    for button in actions { observeBusy(button) }
    return column([heading, WrappingLayout(actions)]).inset(12)
  }

  private func observeBusy(_ button: ActionButton) {
    button.controlSize = .small
    trackUI { [weak button, weak self] in
      guard let self, let button else { return }
      button.isEnabled = !self.context.busy
    }
  }

  private func conflictView(_ document: ConflictDocument, file: FileSelection) -> NSView {
    let stack = column(spacing: 10)
    let count = document.blocks.count
    let kind = model.sequencerState?.kind
    func lines(_ text: [String]) -> NSTextField {
      let field = label(text.joined().trimmingCharacters(in: .newlines), wrap: true)
      field.font = DiffTextMetrics.font
      field.isSelectable = true
      field.lineBreakMode = .byCharWrapping
      return field
    }
    for item in document.outline() {
      switch item {
      case .omitted(let n):
        stack.addArrangedSubview(note("⋯ \(n) unchanged line\(n == 1 ? "" : "s")"))
      case .context(let context):
        stack.addArrangedSubview(lines(context))
      case .conflict(let block):
        let group = column(spacing: 8)
        group.addArrangedSubview(
          label("Conflict \(block.index + 1) of \(count) · Line \(block.startLine)", .headline))
        func action(_ name: String, _ choice: ConflictChoice) -> ActionButton {
          let button = ActionButton("Use \(name)") { [weak self, model] in
            guard !model.isBusy else { return }
            Task { [weak self] in
              await model.resolveConflictBlock(block, in: file.path, using: choice)
              self?.reload(file)
            }
          }
          observeBusy(button)
          return button
        }
        group.addArrangedSubview(
          WrappingLayout([
            action(FileStatusEntry.ConflictSide.ours.shortName(during: kind), .ours),
            action(FileStatusEntry.ConflictSide.theirs.shortName(during: kind), .theirs),
            action("Both", .both),
          ]))
        func side(_ name: String, _ ref: String, _ source: [String], _ color: NSColor) {
          group.addArrangedSubview(divider())
          group.addArrangedSubview(
            label(
              [name, ref].filter { !$0.isEmpty }.joined(separator: " · "),
              .subheadline, color: color, wrap: true))
          group.addArrangedSubview(source.isEmpty ? note("Empty") : lines(source))
        }
        side(
          FileStatusEntry.ConflictSide.ours.displayName(during: kind), block.oursLabel, block.ours,
          .systemGreen)
        if let base = block.base {
          side("Common Ancestor", block.baseLabel ?? "", base, .secondaryLabelColor)
        }
        side(
          FileStatusEntry.ConflictSide.theirs.displayName(during: kind), block.theirsLabel,
          block.theirs, .systemBlue)
        let box = NSBox()
        box.titlePosition = .noTitle
        box.contentView = group.inset(8)
        stack.addArrangedSubview(box)
      }
    }
    return column(
      [conflictHeader(file, count: count), divider(), VerticalScroll(stack, inset: 12)], spacing: 0)
  }
}
