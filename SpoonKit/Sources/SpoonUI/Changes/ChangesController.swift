import AppKit
import SpoonCore

typealias FileSelection = RepositoryModel.FileSelection
typealias ChangeArea = RepositoryModel.ChangeArea

/// The same path can appear on both sides of the index. A drag transfers
/// only entries that were on the other side and still exist there at drop.
struct ChangeTransfer: Codable, Hashable {
  static let type = NSPasteboard.PasteboardType("com.spoon.app.change-paths")
  let path: String
  let staged: Bool

  init(_ file: FileSelection) {
    path = file.path
    staged = file.area == .staged
  }

  static func paths(_ items: [ChangeTransfer], into area: ChangeArea, status: WorkingTreeStatus)
    -> [String]
  {
    guard area == .staged || area == .unstaged else { return [] }
    let staging = area == .staged
    let paths = items.filter { $0.staged != staging }.map(\.path)
    return eligible(paths, staging: staging, status: status)
  }

  static func eligible(_ paths: [String], staging: Bool, status: WorkingTreeStatus) -> [String] {
    let entries =
      staging
      ? status.unstagedEntries + status.untrackedEntries + status.conflictedEntries
      : status.stagedEntries
    return Set(paths).intersection(entries.lazy.map(\.path)).sorted()
  }
}

private enum ChangeRow {
  case group(String, ChangeArea?)
  case folder(String, String, ChangeArea)
  case file(String, FileStatusEntry, ChangeArea)
  case target(ChangeArea)
  case skipped(String)

  var file: FileSelection? {
    guard case .file(_, let entry, let area) = self else { return nil }
    return FileSelection(path: entry.path, area: area)
  }

  var area: ChangeArea? {
    switch self {
    case .group(_, let area): area
    case .target(let area), .file(_, _, let area), .folder(_, _, let area): area
    case .skipped: nil
    }
  }

  var key: String {
    switch self {
    case .group(let name, _): name
    case .folder(_, let path, let area): "\(area)|\(path)"
    default: ""
    }
  }
}

final class ChangesController: RepositoryController {
  private typealias Node = OutlineNode<ChangeRow>
  private let tree = OutlinePane<ChangeRow>("Changed files")
  private let host = ContentHost()
  private var collapsed: Set<String> = []
  private var clickedSelection: Set<FileSelection> = []

  override func loadView() {
    let composer = CommitComposer(context)
    addChild(composer)
    view = column([host.flexible(.vertical), divider(), composer.view], spacing: 0)
    tree.cell = { [weak self] row in self?.cell(row) ?? NSView() }
    tree.rowHeight = { row in
      if case .file(_, let entry, _) = row, entry.originalPath != nil { return 40 }
      if case .group = row { return 30 }
      return 24
    }
    tree.expanded = { [weak self] in self?.collapsed.contains($0.key) == false }
    tree.expansionChanged = { [weak self] item, open in
      if open { self?.collapsed.remove(item.key) } else { self?.collapsed.insert(item.key) }
    }
    tree.selected = { [weak self] rows in
      guard let self else { return }
      navigation.fileSelections = Set(rows.compactMap(\.file))
    }
    // AppKit may reduce a multi-selection to the clicked row during the
    // first mouse-up. Remember only the selection for this click sequence.
    tree.outline.onFirstMouseDown = { [weak self] index in
      guard let self else { return }
      clickedSelection = tree.value(at: index)?.file.map(targets(for:)) ?? []
    }
    tree.activate = { [weak self] row in
      guard let self, let file = row.file else { return }
      let targets = clickedSelection.contains(file) ? clickedSelection : self.targets(for: file)
      clickedSelection = []
      context.move(targets.filter { ($0.area == .staged) == (file.area == .staged) })
    }
    tree.outline.onReturn = { [weak self] in
      guard let self else { return }
      context.move(navigation.fileSelections)
    }
    tree.outline.onDelete = { [weak self] in
      guard let self else { return }
      context.discard(navigation.fileSelections)
    }
    tree.context = { [weak self] row, menu in self?.menu(menu, for: row) }
    tree.outline.registerForDraggedTypes([ChangeTransfer.type])
    tree.outline.setDraggingSourceOperationMask(.move, forLocal: true)
    tree.drag = { row in
      guard let file = row.file, let data = try? JSONEncoder().encode(ChangeTransfer(file)) else {
        return nil
      }
      let item = NSPasteboardItem()
      item.setData(data, forType: ChangeTransfer.type)
      return item
    }
    tree.drop = { [weak self] items, row, perform in
      guard let self, let area = row.area, !context.busy, let status = model.status else {
        return false
      }
      let files = items.compactMap { $0.data(forType: ChangeTransfer.type) }
        .compactMap { try? JSONDecoder().decode(ChangeTransfer.self, from: $0) }
      let paths = ChangeTransfer.paths(files, into: area, status: status)
      guard !paths.isEmpty else { return false }
      if perform { context.move(paths, stage: area == .staged) }
      return true
    }
    trackUI { [weak self] in self?.reload() }
    trackUI { [weak self] in
      guard let self else { return }
      let files = navigation.fileSelections
      if files != Set(tree.selection.compactMap(\.file)) {
        tree.select { $0.file.map(files.contains) == true }
      }
    }
  }

  private func targets(for file: FileSelection) -> Set<FileSelection> {
    let files = navigation.fileSelections
    return files.contains(file) ? files : [file]
  }

  private var previousTrees: ChangeTrees?
  private var previousSkipped: [String] = []

  private func reload() {
    guard let status = model.status else {
      host.content = model.lastErrorMessage == nil ? centered(spinner()) : NSView()
      return
    }
    let trees = model.changeTrees
    let skipped = model.skipWorktreePaths
    guard trees != previousTrees || skipped != previousSkipped else { return }
    clickedSelection = []
    previousTrees = trees
    previousSkipped = skipped
    if status.isClean, skipped.isEmpty {
      navigation.fileSelections = []
      host.content = placeholder(
        "No Changes", "The working tree is clean.", symbol: "checkmark.circle")
      return
    }
    host.content = tree
    var groups: [Node] = []
    var valid = Set<FileSelection>()
    func entry(_ node: FileTreeNode, _ area: ChangeArea) -> Node {
      if let file = node.entry {
        valid.insert(FileSelection(path: file.path, area: area))
        return Node(.file(node.name, file, area))
      }
      return Node(
        .folder(node.name, node.path, area),
        children: (node.children ?? []).map { entry($0, area) },
        selectable: false)
    }
    func group(_ title: String, _ nodes: [FileTreeNode], _ area: ChangeArea, always: Bool = false) {
      guard !nodes.isEmpty || always else { return }
      let children =
        nodes.isEmpty ? [Node(.target(area), selectable: false)] : nodes.map { entry($0, area) }
      groups.append(Node(.group(title, area), children: children, group: true))
    }
    group("Conflicts", trees.conflicted, .conflicted)
    group("Staged", trees.staged, .staged, always: true)
    group("Modified", trees.unstaged, .unstaged, always: !trees.staged.isEmpty)
    group("Untracked", trees.untracked, .untracked)
    if !skipped.isEmpty {
      groups.append(
        Node(
          .group("Not Tracking Local Changes", nil),
          children: skipped.map { Node(.skipped($0), selectable: false) }, group: true))
    }
    let selection = navigation.fileSelections.intersection(valid)
    if selection != navigation.fileSelections { navigation.fileSelections = selection }
    tree.reload(groups) { $0.file.map(selection.contains) == true }
  }

  private func cell(_ item: ChangeRow) -> NSView {
    switch item {
    case .group(let name, _): return label(name, .headline, color: .secondaryLabelColor)
    case .folder(let name, let path, _):
      return listCell(name, symbol: "folder.fill", color: .controlAccentColor).help(path)
    case .skipped(let path):
      return listCell(path, symbol: "eye.slash").help("Git ignores local changes to \(path)")
    case .target(let area):
      return listCell(
        area == .staged ? "Drop files here to stage" : "Drop files here to unstage",
        symbol: "tray.and.arrow.down")
    case .file(let title, let file, let area):
      let info: (String, String, NSColor)
      if file.conflict != nil {
        info = ("Conflicted", "exclamationmark.triangle.fill", .systemOrange)
      } else if file.isUntracked {
        info = ("Untracked", "plus.circle.fill", .systemGreen)
      } else {
        info =
          switch area == .staged ? file.staged : file.unstaged {
          case .added: ("Added", "plus.circle.fill", .systemGreen)
          case .deleted: ("Deleted", "minus.circle.fill", .systemRed)
          case .renamed: ("Renamed", "arrow.right.circle.fill", .systemBlue)
          case .copied: ("Copied", "doc.on.doc", .systemBlue)
          case .typeChanged: ("Type changed", "arrow.triangle.2.circlepath", .systemOrange)
          default: ("Modified", "pencil.circle.fill", .systemYellow)
          }
      }
      let cell = listCell(
        title, file.originalPath.map { "from \($0)" }, symbol: info.1, color: info.2)
      cell.setAccessibilityLabel(file.path)
      cell.setAccessibilityValue(info.0)
      let action = area == .staged ? "unstage" : "stage"
      return cell.help("\(info.0) · \(file.path)\nPress Return to \(action)")
    }
  }

  private func menu(_ menu: NSMenu, for item: ChangeRow) {
    if case .skipped(let path) = item {
      menu.command("Track Local Changes Again", enabled: !context.busy) { [model] in
        Task { await model.setSkipWorktree(paths: [path], skip: false) }
      }
    } else if case .file(_, let entry, let area) = item, let file = item.file {
      context.fileActions(menu, entry: entry, area: area, targets: targets(for: file))
    }
  }
}
