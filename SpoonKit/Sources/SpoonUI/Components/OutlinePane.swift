import AppKit

/// NSOutlineView requires stable object identities even if two files or
/// branches have the same display name in different groups.
final class OutlineNode<Value>: NSObject {
  let value: Value
  let children: [OutlineNode]
  let isGroup: Bool
  let selectable: Bool

  init(_ value: Value, children: [OutlineNode] = [], group: Bool = false, selectable: Bool = true) {
    self.value = value
    self.children = children
    self.isGroup = group
    self.selectable = selectable && !group
  }
}

final class OutlinePane<Value>: NSScrollView, NSOutlineViewDataSource, NSOutlineViewDelegate {
  typealias Node = OutlineNode<Value>
  let outline = ActionOutline()
  private var roots: [Node] = []
  private var restoring = false
  var cell: (Value) -> NSView = { _ in NSView() }
  var selected: ([Value]) -> Void = { _ in }
  var activate: ((Value) -> Void)?
  var context: ((Value, NSMenu) -> Void)?
  var expanded: (Value) -> Bool = { _ in true }
  var expansionChanged: ((Value, Bool) -> Void)?
  var rowHeight: ((Value) -> CGFloat)?
  var drag: ((Value) -> NSPasteboardItem?)?
  var drop: (([NSPasteboardItem], Value, Bool) -> Bool)?

  init(_ name: String, sidebar: Bool = false) {
    super.init(frame: .zero)
    let col = NSTableColumn(identifier: .init("outline"))
    col.resizingMask = [.autoresizingMask]
    outline.addTableColumn(col)
    unsafe outline.outlineTableColumn = col
    outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    outline.headerView = nil
    outline.style = sidebar ? .sourceList : .inset
    outline.floatsGroupRows = false
    outline.allowsMultipleSelection = true
    outline.allowsEmptySelection = true
    outline.rowHeight = sidebar ? 28 : 24
    outline.indentationPerLevel = 14
    outline.usesAutomaticRowHeights = false
    outline.setAccessibilityLabel(name)
    outline.dataSource = self
    outline.delegate = self
    outline.target = self
    outline.doubleAction = #selector(openRow)
    outline.addGestureRecognizer(FirstClickObserver(target: nil, action: nil))
    outline.context = { [weak self] row in
      guard let self, let value = self.value(at: row) else { return nil }
      let menu = NSMenu()
      menu.autoenablesItems = false
      self.context?(value, menu)
      return menu.items.isEmpty ? nil : menu
    }
    outline.onReturn = { [weak self] in
      guard let self, let value = value(at: outline.selectedRow) else { return }
      activate?(value)
    }
    hasVerticalScroller = true
    autohidesScrollers = true
    if sidebar {
      drawsBackground = false
      outline.backgroundColor = .clear
    }
    documentView = outline
  }

  required init?(coder: NSCoder) { fatalError() }

  func value(at row: Int) -> Value? {
    guard row >= 0, row < outline.numberOfRows else { return nil }
    return (outline.item(atRow: row) as? Node)?.value
  }

  var selection: [Value] { outline.selectedRowIndexes.compactMap { value(at: $0) } }

  func reload(_ nodes: [Node], selecting: (Value) -> Bool) {
    restoring = true
    defer { restoring = false }
    roots = nodes
    outline.reloadData()
    restore(nodes)
    select(where: selecting)
  }

  private func restore(_ nodes: [Node]) {
    for node in nodes where !node.children.isEmpty && expanded(node.value) {
      outline.expandItem(node)
      restore(node.children)
    }
  }

  func select(where matches: (Value) -> Bool) {
    var indexes = IndexSet()
    for row in 0..<outline.numberOfRows {
      if let item = value(at: row), matches(item) { indexes.insert(row) }
    }
    guard indexes != outline.selectedRowIndexes else { return }
    let previous = restoring
    restoring = true
    outline.selectRowIndexes(indexes, byExtendingSelection: false)
    restoring = previous
  }

  @objc private func openRow() {
    let row = outline.clickedRow
    guard let node = outline.item(atRow: row) as? Node else { return }
    if !node.children.isEmpty {
      if outline.isItemExpanded(node) {
        outline.collapseItem(node)
      } else {
        outline.expandItem(node)
      }
    } else {
      activate?(node.value)
    }
  }

  func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    (item as? Node)?.children.count ?? roots.count
  }

  func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    ((item as? Node)?.children ?? roots)[index]
  }

  func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool {
    (item as? Node)?.children.isEmpty == false
  }

  func outlineView(_ view: NSOutlineView, isGroupItem item: Any) -> Bool {
    (item as? Node)?.isGroup == true
  }

  func outlineView(_ view: NSOutlineView, shouldSelectItem item: Any) -> Bool {
    (item as? Node)?.selectable == true
  }

  func outlineView(_ view: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView?
  {
    guard let node = item as? Node else { return nil }
    let content = cell(node.value)
    guard !node.children.isEmpty, !(content is NSTableCellView) else { return content }
    // AppKit centers its disclosure image in a table cell. With a bare
    // label or stack it assumes the default height even for taller rows.
    let container = NSTableCellView()
    content.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      content.centerYAnchor.constraint(equalTo: container.centerYAnchor),
    ])
    return container
  }

  func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
    if let node = item as? Node, let rowHeight { return rowHeight(node.value) }
    return outlineView.rowHeight
  }

  func outlineViewSelectionDidChange(_ notification: Notification) {
    if !restoring { selected(selection) }
  }

  func outlineViewItemDidExpand(_ notification: Notification) {
    record(notification, expanded: true)
  }
  func outlineViewItemDidCollapse(_ notification: Notification) {
    record(notification, expanded: false)
  }

  private func record(_ notification: Notification, expanded: Bool) {
    guard !restoring, let node = notification.userInfo?["NSObject"] as? Node else { return }
    expansionChanged?(node.value, expanded)
  }

  func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (
    any NSPasteboardWriting
  )? {
    guard let node = item as? Node else { return nil }
    return drag?(node.value)
  }

  private func handle(_ info: any NSDraggingInfo, item: Any?, perform: Bool) -> Bool {
    guard info.draggingSource as? NSOutlineView === outline, let node = item as? Node,
      let items = info.draggingPasteboard.pasteboardItems
    else { return false }
    return drop?(items, node.value, perform) == true
  }

  func outlineView(
    _ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
    proposedItem item: Any?, proposedChildIndex index: Int
  ) -> NSDragOperation {
    guard handle(info, item: item, perform: false) else { return [] }
    outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
    return .move
  }

  func outlineView(
    _ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo,
    item: Any?, childIndex index: Int
  ) -> Bool {
    handle(info, item: item, perform: true)
  }
}

/// Snapshot the selection before AppKit handles the first click of a
/// double-click. Immediately fail recognition so the outline still handles
/// selection, disclosure and drags with its native gesture recognizers.
private final class FirstClickObserver: NSGestureRecognizer {
  override func mouseDown(with event: NSEvent) {
    super.mouseDown(with: event)
    if event.clickCount == 1, let outline = view as? ActionOutline {
      let point = outline.convert(event.locationInWindow, from: nil)
      outline.onFirstMouseDown?(outline.row(at: point))
    }
    state = .failed
  }
}

final class ActionOutline: NSOutlineView {
  var context: ((Int) -> NSMenu?)?
  var onFirstMouseDown: ((Int) -> Void)?
  var onReturn: (() -> Void)?
  var onDelete: (() -> Void)?

  override func menu(for event: NSEvent) -> NSMenu? {
    let index = row(at: convert(event.locationInWindow, from: nil))
    return context?(index) ?? super.menu(for: event)
  }

  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 36, 76:
      if let onReturn {
        onReturn()
        return
      }
    case 51, 117:
      if let onDelete {
        onDelete()
        return
      }
    default: break
    }
    super.keyDown(with: event)
  }
}
