import AppKit
import SpoonCore

/// Lay out an entire patch by row heights, but keep only the visible hunks
/// in TextKit. File headers stay pinned vertically and headers don't follow
/// the code's horizontal scroll offset.
final class PatchScrollView: NSScrollView {
  struct HunkKey: Hashable {
    let file: FileDiff.ID
    let hunk: Hunk.ID
  }

  private struct Block {
    enum Kind {
      case file
      case hunk(Int)
      case code(Int)
      case image
      case note(String)
    }
    let kind: Kind
    let file: Int
    let top: CGFloat
    let height: CGFloat
    var bottom: CGFloat { top + height }
  }

  private let document = PatchDocument()
  private var diffs: [FileDiff] = []
  private var blocks: [Block] = []
  private var headers: [Int] = []
  private var displayed: [Int: NSView] = [:]
  private var foldedFiles: Set<String> = []
  private var expandedHunks: [HunkKey: Bool] = [:]
  private var largeFiles: Set<Int> = []
  private var codeWidth: CGFloat = 0
  private var updating = false
  var imageLoader: DiffImageLoader?
  var fileActions: ((NSMenu, FileDiff) -> Void)?
  var controls: ((FileDiff, Hunk) -> [NSView])?
  var canSelect: ((FileDiff, Hunk) -> Bool)?
  var onSelection: ((DiffLineSelection?) -> Void)?
  var onApply: (() -> Void)?
  /// Buttons shown beside the selected lines of a hunk. When set, selecting
  /// text in a selectable hunk also selects its changed lines.
  var lineActions: ((FileDiff, Hunk) -> [NSView])?
  var highlights = false {
    didSet { if oldValue != highlights { updateCode() } }
  }
  var selection: DiffLineSelection? {
    didSet {
      guard selection != oldValue else { return }
      updateCode()
      onSelection?(selection)
    }
  }

  init() {
    super.init(frame: .zero)
    hasVerticalScroller = true
    hasHorizontalScroller = true
    autohidesScrollers = true
    backgroundColor = .textBackgroundColor
    documentView = document
    setAccessibilityLabel("File differences")
  }

  required init?(coder: NSCoder) { fatalError() }

  func show(_ files: [FileDiff]) {
    selection = nil
    if files.map(\.id) != diffs.map(\.id) {
      foldedFiles.removeAll()
      expandedHunks.removeAll()
      document.scroll(.zero)
    }
    diffs = files
    largeFiles = Set(files.indices.filter { files[$0].isTruncated || files[$0].lineCount > 5_000 })
    rebuild()
  }

  /// A binary diff doesn't contain the bytes. Re-read visible images
  /// after a filesystem event, retaining the last preview until ready.
  func refreshImages() {
    guard let imageLoader else { return }
    for (index, view) in displayed {
      guard let preview = view as? ImagePreview else { continue }
      preview.load(file: diffs[blocks[index].file], loader: imageLoader)
    }
  }

  private func expanded(_ hunk: Hunk, in index: Int) -> Bool {
    expandedHunks[HunkKey(file: diffs[index].id, hunk: hunk.id)] ?? !largeFiles.contains(index)
  }

  private func rebuild(scrollToFile: Int? = nil) {
    updating = true
    for child in displayed.values { child.removeFromSuperview() }
    displayed.removeAll()
    blocks.removeAll(keepingCapacity: true)
    headers.removeAll(keepingCapacity: true)
    codeWidth = 0
    for (index, diff) in diffs.enumerated() {
      func add(_ kind: Block.Kind, _ height: CGFloat) {
        blocks.append(Block(kind: kind, file: index, top: blocks.last?.bottom ?? 0, height: height))
      }
      headers.append(blocks.count)
      add(.file, diff.oldPath == nil ? 36 : 48)
      if foldedFiles.contains(diff.id) { continue }
      if imageLoader != nil && DiffImageLoader.isImage(diff) {
        add(.image, 300)
      } else if diff.isBinary {
        add(.note("Binary file"), 44)
      } else if diff.hunks.isEmpty {
        let reason: String =
          switch diff.kind {
          case .added: "Empty file"
          case .renamed: "Renamed with no content changes"
          case .copied: "Copied with no content changes"
          default: "No textual changes (mode or metadata only)"
          }
        add(.note(reason), 44)
      } else {
        if diff.isTruncated {
          add(.note("Partial preview. Staging includes the entire file."), 44)
        }
        for (offset, hunk) in diff.hunks.enumerated() {
          add(.hunk(offset), 32)
          if expanded(hunk, in: index) {
            add(.code(offset), CGFloat(hunk.lines.count) * DiffTextMetrics.rowHeight)
          }
        }
      }
    }
    resizeDocument()
    if let index = scrollToFile {
      document.scroll(NSPoint(x: 0, y: blocks[headers[index]].top))
    }
    updating = false
    updateVisibleBlocks()
  }

  private func resizeDocument() {
    let size = NSSize(
      width: max(contentSize.width, codeWidth), height: (blocks.last?.bottom ?? 0) + 12)
    if document.frame.size != size { document.setFrameSize(size) }
  }

  override func reflectScrolledClipView(_ clipView: NSClipView) {
    super.reflectScrolledClipView(clipView)
    updateVisibleBlocks()
  }

  override func layout() {
    super.layout()
    updateVisibleBlocks()
  }

  /// Index of the first block intersecting the top of the viewport.
  private func firstBlock(at y: CGFloat) -> Int {
    var low = 0
    var high = blocks.count
    while low < high {
      let middle = (low + high) / 2
      if blocks[middle].bottom <= y { low = middle + 1 } else { high = middle }
    }
    return low
  }

  private func updateVisibleBlocks() {
    guard !updating, !blocks.isEmpty, contentSize.width > 0 else { return }
    updating = true
    defer { updating = false }
    resizeDocument()
    let visible = contentView.bounds
    let first = firstBlock(at: max(0, visible.minY))
    guard first < blocks.count else { return }
    let pinned = headers[blocks[first].file]
    var wanted: Set<Int> = [pinned]
    var index = firstBlock(at: max(0, visible.minY - 150))
    while index < blocks.count, blocks[index].top <= visible.maxY + 150 {
      wanted.insert(index)
      index += 1
    }
    for key in displayed.keys where !wanted.contains(key) {
      displayed.removeValue(forKey: key)?.removeFromSuperview()
    }
    for key in wanted.sorted() where displayed[key] == nil {
      let view = makeView(for: blocks[key])
      displayed[key] = view
      if case .file = blocks[key].kind {
        document.addSubview(view, positioned: .above, relativeTo: nil)
      } else {
        document.addSubview(view, positioned: .below, relativeTo: nil)
      }
      if let code = view as? HunkView { codeWidth = max(codeWidth, code.naturalWidth) }
    }
    resizeDocument()
    for (key, view) in displayed {
      let block = blocks[key]
      var rect = NSRect(x: visible.minX, y: block.top, width: visible.width, height: block.height)
      if key == pinned {
        let end =
          block.file + 1 < headers.count
          ? blocks[headers[block.file + 1]].top : document.frame.height
        rect.origin.y = max(block.top, min(visible.minY, end - block.height))
      } else if case .code = block.kind {
        rect.origin.x = 0
        rect.size.width = document.frame.width
      }
      if view.frame != rect { view.frame = rect }
      (view as? HunkView)?.viewportChanged()
    }
  }

  private func makeView(for block: Block) -> NSView {
    let index = block.file
    let file = diffs[index]
    switch block.kind {
    case .file:
      return fileHeader(file, index: index)
    case .hunk(let offset):
      return hunkHeader(file, hunk: file.hunks[offset], index: index)
    case .code(let offset):
      let hunk = file.hunks[offset]
      let selectable = canSelect?(file, hunk) == true
      let code = HunkView(hunk: hunk, selectable: selectable)
      code.highlight(highlights)
      if selectable, let lineActions {
        code.makeActions = { lineActions(file, hunk) }
        code.onSelectLines = { [weak self] lines in
          guard let self, let anchor = lines.min() else { return }
          selection = DiffLineSelection(
            fileID: file.id, hunkID: hunk.id, offsets: lines, anchor: anchor)
        }
      }
      code.selected = selectedOffsets(file, hunk: hunk)
      code.onSelect = { [weak self] line, flags in
        guard let self else { return }
        selection = .selecting(
          line, in: hunk, file: file.id, current: selection,
          extend: flags.contains(.shift), toggle: flags.contains(.command))
      }
      code.onClear = { [weak self] in self?.selection = nil }
      code.onApply = { [weak self] in self?.onApply?() }
      return code
    case .image:
      guard let imageLoader else { return note("Image not available") }
      return ImagePreview(file: file, loader: imageLoader)
    case .note(let reason):
      return label(reason, color: .secondaryLabelColor).inset(10)
    }
  }

  private func selectedOffsets(_ file: FileDiff, hunk: Hunk) -> Set<Int> {
    guard selection?.fileID == file.id, selection?.hunkID == hunk.id else { return [] }
    return selection?.offsets ?? []
  }

  private func updateCode() {
    for (key, view) in displayed {
      guard let code = view as? HunkView, case .code(let offset) = blocks[key].kind else {
        continue
      }
      let file = diffs[blocks[key].file]
      code.selected = selectedOffsets(file, hunk: file.hunks[offset])
      code.highlight(highlights)
    }
  }

  private func fold(_ folded: Bool, file index: Int, all: Bool) {
    guard diffs.indices.contains(index) else { return }
    let ids = all ? diffs.map(\.id) : [diffs[index].id]
    if folded { foldedFiles.formUnion(ids) } else { foldedFiles.subtract(ids) }
    if let id = selection?.fileID, foldedFiles.contains(id) { selection = nil }
    let wasPinned = blocks[headers[index]].top < contentView.bounds.minY
    rebuild(scrollToFile: all || wasPinned ? index : nil)
  }

  private func fileHeader(_ file: FileDiff, index: Int) -> NSView {
    let folded = foldedFiles.contains(file.id)
    let toggle = ActionButton(file.path, symbol: folded ? "chevron.right" : "chevron.down") {
      [weak self] in
      self?.fold(!folded, file: index, all: NSEvent.modifierFlags.contains(.option))
    }
    toggle.font = .preferredFont(forTextStyle: .headline)
    toggle.isBordered = false
    toggle.alignment = .left
    toggle.lineBreakMode = .byTruncatingMiddle
    toggle.setAccessibilityValue(
      "\(file.kind) file, \(file.additionCount) additions, \(file.deletionCount) deletions, \(folded ? "collapsed" : "expanded")"
    )
    _ = toggle.help(
      "\(file.path)\nClick to \(folded ? "expand" : "collapse"). Option-click applies to all files."
    )
    let title = column([toggle.flexible()], spacing: 0)
    if let old = file.oldPath {
      title.addArrangedSubview(label("from \(old)", .caption1, color: .secondaryLabelColor))
    }
    let actions: (NSMenu) -> Void = { [weak self] menu in
      menu.command(folded ? "Expand" : "Collapse") { [weak self] in
        self?.fold(!folded, file: index, all: false)
      }
      menu.command("Collapse All") { [weak self] in self?.fold(true, file: index, all: true) }
      menu.command("Expand All") { [weak self] in self?.fold(false, file: index, all: true) }
      self?.fileActions?(menu, file)
    }
    let menu = MenuButton("", symbol: "ellipsis.circle", populate: actions)
    menu.isBordered = false
    menu.controlSize = .small
    menu.setAccessibilityLabel("Actions for \(file.path)")
    var items: [NSView] = [title.flexible()]
    if file.isTruncated {
      items.append(label("Partial preview", .callout, color: .secondaryLabelColor))
    } else if file.additionCount > 0 {
      items.append(label("+\(file.additionCount)", .callout, color: .systemGreen))
    }
    if file.deletionCount > 0 {
      items.append(label("−\(file.deletionCount)", .callout, color: .systemRed))
    }
    items.append(menu)
    let bar = PatchHeader(content: row(items), isFile: true)
    bar.context = actions
    return bar
  }

  private func hunkHeader(_ file: FileDiff, hunk: Hunk, index: Int) -> NSView {
    let open = expanded(hunk, in: index)
    let toggle = ActionButton(hunk.header, symbol: open ? "chevron.down" : "chevron.right") {
      [weak self] in
      guard let self else { return }
      expandedHunks[HunkKey(file: file.id, hunk: hunk.id)] = !open
      if selection?.fileID == file.id && selection?.hunkID == hunk.id { selection = nil }
      rebuild()
    }
    toggle.controlSize = .small
    toggle.font = DiffTextMetrics.font
    toggle.lineBreakMode = .byTruncatingTail
    toggle.alignment = .left
    toggle.isBordered = false
    toggle.setAccessibilityValue(open ? "Expanded" : "Collapsed")
    toggle.toolTip = hunk.header
    let actions = controls?(file, hunk) ?? []
    return PatchHeader(content: row([toggle.flexible()] + actions, spacing: 4), isFile: false)
  }
}

private final class PatchDocument: NSView {
  override var isFlipped: Bool { true }
}

private final class PatchHeader: NSView {
  private let isFile: Bool
  var context: ((NSMenu) -> Void)?

  init(content: NSView, isFile: Bool) {
    self.isFile = isFile
    super.init(frame: .zero)
    content.translatesAutoresizingMaskIntoConstraints = false
    addSubview(content)
    NSLayoutConstraint.activate([
      content.centerYAnchor.constraint(equalTo: centerYAnchor),
      content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
    ])
  }

  required init?(coder: NSCoder) { fatalError() }

  override func draw(_ dirtyRect: NSRect) {
    (isFile ? NSColor.windowBackgroundColor : NSColor.controlBackgroundColor).setFill()
    bounds.fill()
    NSColor.separatorColor.setFill()
    NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    guard let context else { return super.menu(for: event) }
    let menu = NSMenu()
    menu.autoenablesItems = false
    context(menu)
    return menu
  }
}
