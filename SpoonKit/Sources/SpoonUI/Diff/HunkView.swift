import AppKit
import SpoonCore

/// Offsets are always relative to one hunk. Context and missing-newline
/// markers must never become part of a selectable patch.
struct DiffLineSelection: Equatable {
  let fileID: FileDiff.ID
  let hunkID: Hunk.ID
  var offsets: Set<Int>
  let anchor: Int

  static func selecting(
    _ index: Int, in hunk: Hunk, file: FileDiff.ID, current: Self?,
    extend: Bool, toggle: Bool
  ) -> Self? {
    guard hunk.lines.indices.contains(index),
      !hunk.lines.contains(where: { $0.kind == .noNewlineMarker })
    else {
      return current
    }
    let eligible = DiffPatchBuilder.changedLineOffsets(of: hunk)
    guard eligible.contains(index) else { return current }
    if var current, current.fileID == file, current.hunkID == hunk.id {
      if extend {
        let range = min(current.anchor, index)...max(current.anchor, index)
        current.offsets = eligible.filter { range.contains($0) }
        return current
      }
      if toggle {
        current.offsets.formSymmetricDifference([index])
        return current.offsets.isEmpty ? nil : current
      }
      if current.offsets == [index] { return nil }
    }
    return Self(fileID: file, hunkID: hunk.id, offsets: [index], anchor: index)
  }
}

/// One TextKit view per visible hunk keeps character selection and clipboard
/// text independent of the line numbers. Only the visible gutter is painted.
final class HunkView: NSView {
  private let code = DiffCodeTextView()
  private let hunk: Hunk
  private let selectable: Bool
  private let numberWidth: CGFloat
  private let changed: [Int]
  private var focused: Int?
  private var highlights: Task<Void, Never>?
  private var highlightRanges: [Int: [Range<Int>]]?
  private var highlightsEnabled = false

  var onSelect: ((Int, NSEvent.ModifierFlags) -> Void)?
  var onApply: (() -> Void)?
  var onClear: (() -> Void)?
  /// Selecting text in the code selects the changed lines it covers.
  var onSelectLines: ((Set<Int>) -> Void)?
  /// Buttons that act on the selected lines, shown beside their first row.
  var makeActions: (() -> [NSView])?
  private var actions: NSView?
  private var selectedFromText = false
  /// UTF-16 offset of each line in the code text.
  private let lineStarts: [Int]
  var selected: Set<Int> = [] {
    didSet {
      if selected != oldValue {
        needsDisplay = true
        updateAccessibility()
        updateActions()
      }
    }
  }
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { selectable && !changed.isEmpty }
  private var gutterWidth: CGFloat { numberWidth * 2 + 32 }
  var naturalWidth: CGFloat { gutterWidth + code.contentSize.width + 16 }

  init(hunk: Hunk, selectable: Bool) {
    self.hunk = hunk
    self.selectable = selectable
    changed = DiffPatchBuilder.changedLineOffsets(of: hunk).sorted()
    let digits = max(
      4, String(max(hunk.oldStart + hunk.oldCount, hunk.newStart + hunk.newCount)).count)
    numberWidth =
      ceil(
        (String(repeating: "0", count: digits) as NSString)
          .size(withAttributes: [.font: DiffTextMetrics.font]).width) + 10
    var start = 0
    lineStarts = hunk.lines.map { line in
      defer { start += line.text.utf16.count + 1 }
      return start
    }
    super.init(frame: .zero)
    addSubview(code)
    code.delegate = self
    code.show(.init(lines: hunk.lines, changedRanges: [:]))
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Diff hunk \(hunk.header)")
    if selectable {
      focusRingType = .exterior
      helpText()
    }
  }

  required init?(coder: NSCoder) { fatalError() }
  isolated deinit { highlights?.cancel() }

  private func helpText() {
    _ = help(
      "Select changed lines in the gutter or by dragging over the code. Shift extends and Command toggles. Use arrow keys to navigate, Space to select and Return to apply."
    )
  }

  override func layout() {
    super.layout()
    code.frame = NSRect(
      x: gutterWidth, y: 0, width: max(1, bounds.width - gutterWidth), height: bounds.height)
    guard let actions, let first = selected.min() else { return }
    // Keep the buttons at the trailing edge of the viewport while the code
    // scrolls sideways, and inside the hunk when its last line is selected.
    let size = actions.fittingSize
    let y = min(CGFloat(first) * DiffTextMetrics.rowHeight + 2, bounds.height - size.height)
    actions.frame = NSRect(
      origin: NSPoint(x: max(gutterWidth, visibleRect.maxX - size.width - 12), y: max(0, y)),
      size: size)
  }

  /// The viewport moved without changing this view's frame.
  func viewportChanged() {
    if actions != nil { needsLayout = true }
  }

  private func updateActions() {
    if selected.isEmpty {
      actions?.removeFromSuperview()
      actions = nil
      selectedFromText = false
    } else if actions == nil, let views = makeActions?(), !views.isEmpty {
      let bar = row(views, spacing: 4)
      addSubview(bar)
      actions = bar
    }
    needsLayout = true
  }

  func highlight(_ enabled: Bool) {
    guard enabled != highlightsEnabled else { return }
    highlightsEnabled = enabled
    highlights?.cancel()
    if !enabled || highlightRanges != nil {
      code.show(.init(lines: hunk.lines, changedRanges: enabled ? highlightRanges ?? [:] : [:]))
      return
    }
    highlights = Task { [weak self, hunk] in
      let ranges = await Self.compare(hunk)
      guard !Task.isCancelled, let self else { return }
      highlightRanges = ranges
      code.show(.init(lines: hunk.lines, changedRanges: ranges))
    }
  }

  @concurrent private static func compare(_ hunk: Hunk) async -> [Int: [Range<Int>]] {
    InlineChanges.ranges(in: hunk)
  }

  override func draw(_ dirtyRect: NSRect) {
    let height = DiffTextMetrics.rowHeight
    let lower = max(0, Int(floor(dirtyRect.minY / height)))
    let upper = min(hunk.lines.count, Int(ceil(dirtyRect.maxY / height)))
    guard lower < upper else { return }
    let focusedView = hostWindow?.firstResponder === self
    let increased = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    let font = DiffTextMetrics.font
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: NSColor.secondaryLabelColor,
    ]
    for index in lower..<upper {
      let line = hunk.lines[index]
      let y = CGFloat(index) * height
      let rect = NSRect(x: 0, y: y, width: bounds.width, height: height)
      let tint: NSColor =
        line.kind == .addition ? .systemGreen : line.kind == .deletion ? .systemRed : .clear
      let marker = line.kind == .addition ? "+" : line.kind == .deletion ? "−" : ""
      if selected.contains(index) {
        NSColor.controlAccentColor.withAlphaComponent(increased ? 0.4 : 0.23).setFill()
        rect.fill()
        NSColor.controlAccentColor.setFill()
        NSRect(x: 0, y: y, width: 3, height: height).fill()
      } else if !marker.isEmpty {
        tint.withAlphaComponent(increased ? 0.22 : 0.11).setFill()
        rect.fill()
      }
      for (position, number) in [line.oldLine, line.newLine].enumerated() {
        guard let number else { continue }
        let digits = String(number) as NSString
        let x = CGFloat(position + 1) * numberWidth - digits.size(withAttributes: attributes).width
        digits.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
      }
      (marker as NSString).draw(
        at: NSPoint(x: gutterWidth - 21, y: y),
        withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
      if focusedView && focused == index {
        NSColor.keyboardFocusIndicatorColor.setStroke()
        NSBezierPath(
          rect: NSRect(x: 2, y: y, width: gutterWidth - 4, height: height).insetBy(dx: 1, dy: 1)
        ).stroke()
      }
    }
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let index = Int(point.y / DiffTextMetrics.rowHeight)
    guard selectable, point.x < gutterWidth, changed.contains(index) else { return }
    focused = index
    hostWindow?.makeFirstResponder(self)
    onSelect?(index, event.modifierFlags)
    needsDisplay = true
  }

  override func becomeFirstResponder() -> Bool {
    guard acceptsFirstResponder else { return false }
    focused = focused ?? changed.first
    updateAccessibility()
    needsDisplay = true
    return true
  }

  override func resignFirstResponder() -> Bool {
    needsDisplay = true
    return true
  }

  override func keyDown(with event: NSEvent) {
    guard let focused, let position = changed.firstIndex(of: focused) else {
      super.keyDown(with: event)
      return
    }
    switch event.keyCode {
    case 125, 126:
      let next = changed[min(changed.count - 1, max(0, position + (event.keyCode == 125 ? 1 : -1)))]
      self.focused = next
      if event.modifierFlags.contains(.shift) { onSelect?(next, .shift) }
      let y = CGFloat(next) * DiffTextMetrics.rowHeight
      scrollToVisible(
        NSRect(x: 0, y: max(0, y - 46), width: gutterWidth, height: 46 + DiffTextMetrics.rowHeight))
      updateAccessibility()
      needsDisplay = true
    case 49: onSelect?(focused, event.modifierFlags)
    case 36, 76:
      // A different hunk may still have selected lines after Tab.
      if !selected.isEmpty { onApply?() }
    case 53: onClear?()
    case 48:
      if event.modifierFlags.contains(.shift) {
        hostWindow?.selectPreviousKeyView(self)
      } else {
        hostWindow?.selectNextKeyView(self)
      }
    default: super.keyDown(with: event)
    }
  }

  @objc func copy(_ sender: Any?) {
    guard !selected.isEmpty else { return }
    copyText(selected.sorted().map { hunk.lines[$0].text }.joined(separator: "\n"))
  }

  private func updateAccessibility() {
    guard let focused else { return }
    let line = hunk.lines[focused]
    let location =
      line.kind == .addition
      ? "Added line \(line.newLine ?? 0)" : "Removed line \(line.oldLine ?? 0)"
    setAccessibilityValue("\(location), \(line.text), \(selected.count) selected")
    unsafe NSAccessibility.post(element: self, notification: .valueChanged)
  }
}

extension HunkView: NSTextViewDelegate {
  func textViewDidChangeSelection(_ notification: Notification) {
    guard let onSelectLines else { return }
    let range = code.selectedRange()
    func line(at location: Int) -> Int { (lineStarts.lastIndex { $0 <= location }) ?? 0 }
    let lines =
      range.length > 0
      ? Set(changed.filter { (line(at: range.location)...line(at: range.upperBound - 1)) ~= $0 })
      : []
    if !lines.isEmpty {
      selectedFromText = true
      onSelectLines(lines)
    } else if selectedFromText {
      // Lines picked in the gutter stay selected when the text selection ends.
      selectedFromText = false
      onClear?()
    }
  }
}
