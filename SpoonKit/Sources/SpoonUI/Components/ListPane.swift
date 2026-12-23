import AppKit

/// A single column, view-based list. The data stays with the screen so large
/// results only construct cells for visible rows.
final class ListPane: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
  let table = ActionTable()
  private var count = 0
  private var suppressSelection = false
  private let empty = label("", color: .secondaryLabelColor, wrap: true)

  var cell: (Int) -> NSView = { _ in NSView() }
  var selected: (IndexSet) -> Void = { _ in }
  var activate: ((Int) -> Void)?
  var context: ((Int, NSMenu) -> Void)?
  var canSelect: ((Int) -> Bool)?
  var heightForRow: ((Int) -> CGFloat)?
  var reorder: ((Int, Int) -> Void)? {
    didSet {
      table.registerForDraggedTypes([Self.dragType])
      table.setDraggingSourceOperationMask(.move, forLocal: true)
    }
  }
  private static let dragType = NSPasteboard.PasteboardType("com.spoon.app.list-index")

  init(
    _ name: String, height: CGFloat = 28, multiple: Bool = false, style: NSTableView.Style = .inset
  ) {
    super.init(frame: .zero)
    let col = NSTableColumn(identifier: .init("content"))
    col.resizingMask = [.autoresizingMask]
    table.addTableColumn(col)
    table.headerView = nil
    table.style = style
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    table.usesAutomaticRowHeights = false
    table.rowHeight = height
    table.allowsMultipleSelection = multiple
    table.allowsEmptySelection = true
    table.allowsColumnReordering = false
    table.setAccessibilityLabel(name)
    table.delegate = self
    table.dataSource = self
    table.target = self
    table.doubleAction = #selector(openRow)
    table.onReturn = { [weak self] in self?.openSelection() }
    table.context = { [weak self] index in
      guard let self, let context, (0..<count).contains(index) else { return nil }
      let menu = NSMenu()
      menu.autoenablesItems = false
      context(index, menu)
      return menu.items.isEmpty ? nil : menu
    }
    hasVerticalScroller = true
    autohidesScrollers = true
    documentView = table
    empty.alignment = .center
    empty.isHidden = true
    addSubview(empty)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func layout() {
    super.layout()
    // NSScrollView tiles its subviews itself. Align the message with the
    // clip view, excluding the space occupied by any non-overlay scrollers.
    guard !empty.isHidden else { return }
    let frame = contentView.frame.insetBy(dx: 12, dy: 0)
    guard frame.width > 0 else { return }
    empty.preferredMaxLayoutWidth = frame.width
    let height = min(frame.height, ceil(empty.fittingSize.height))
    empty.frame = NSRect(
      x: frame.minX, y: floor(frame.midY - height / 2), width: frame.width, height: height)
  }

  func reload(_ count: Int, selection: IndexSet = [], empty message: String = "") {
    suppressSelection = true
    self.count = count
    table.reloadData()
    select(selection)
    empty.stringValue = message
    empty.isHidden = count > 0 || message.isEmpty
    if !empty.isHidden { needsLayout = true }
    suppressSelection = false
  }

  func select(_ selection: IndexSet, scroll: Bool = false) {
    let previous = suppressSelection
    suppressSelection = true
    let valid = selection.intersection(IndexSet(integersIn: 0..<count))
    if valid != table.selectedRowIndexes {
      table.selectRowIndexes(valid, byExtendingSelection: false)
    }
    if scroll, let first = valid.first { table.scrollRowToVisible(first) }
    suppressSelection = previous
  }

  func numberOfRows(in tableView: NSTableView) -> Int { count }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    guard (0..<count).contains(row) else { return nil }
    return cell(row)
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    canSelect?(row) ?? true
  }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    heightForRow?(row) ?? tableView.rowHeight
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    if !suppressSelection { selected(table.selectedRowIndexes) }
  }

  @objc private func openRow() {
    if (0..<count).contains(table.clickedRow) { activate?(table.clickedRow) }
  }

  private func openSelection() {
    if (0..<count).contains(table.selectedRow) { activate?(table.selectedRow) }
  }

  func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (
    any NSPasteboardWriting
  )? {
    guard reorder != nil else { return nil }
    let item = NSPasteboardItem()
    item.setString(String(row), forType: Self.dragType)
    return item
  }

  func tableView(
    _ tableView: NSTableView, validateDrop info: any NSDraggingInfo,
    proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation
  )
    -> NSDragOperation
  {
    guard reorder != nil, info.draggingSource as? NSTableView === table else { return [] }
    table.setDropRow(row, dropOperation: .above)
    return .move
  }

  func tableView(
    _ tableView: NSTableView, acceptDrop info: any NSDraggingInfo,
    row: Int, dropOperation: NSTableView.DropOperation
  ) -> Bool {
    guard let reorder, info.draggingSource as? NSTableView === table,
      let value = info.draggingPasteboard.string(forType: Self.dragType), let source = Int(value),
      (0..<count).contains(source), (0...count).contains(row)
    else { return false }
    reorder(source, source < row ? row - 1 : row)
    return true
  }
}

final class ActionTable: NSTableView {
  var context: ((Int) -> NSMenu?)?
  var onReturn: (() -> Void)?
  var onDelete: (() -> Void)?
  var onCopy: (() -> Void)?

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

  @objc func copy(_ sender: Any?) { onCopy?() }
}

@MainActor
func listCell(
  _ title: String, _ subtitle: String? = nil, symbol name: String? = nil,
  color: NSColor = .secondaryLabelColor, trailing: String? = nil
) -> NSView {
  var views: [NSView] = []
  if let name { views.append(icon(name, color: color).sized(width: 18)) }
  let main = label(title, subtitle == nil ? .body : .headline)
  if let subtitle {
    let detail = label(subtitle, .caption1, color: .secondaryLabelColor)
    detail.lineBreakMode = .byTruncatingMiddle
    views.append(column([main, detail], spacing: 2).flexible())
  } else {
    views.append(main.flexible())
  }
  if let trailing { views.append(label(trailing, .caption1, color: .secondaryLabelColor)) }
  return row(views).help([title, subtitle, trailing].compactMap { $0 }.joined(separator: "\n"))
}
