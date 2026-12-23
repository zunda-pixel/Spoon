import AppKit
import SpoonCore
import Testing

@testable import SpoonUI

struct PatchScrollViewTests {
  private func hunk(at start: Int = 1) -> Hunk {
    Hunk(
      header: "@@ -\(start),3 +\(start),4 @@",
      oldStart: start, oldCount: 3, newStart: start, newCount: 4,
      lines: [
        .init(kind: .context, text: "header", oldLine: start, newLine: start),
        .init(kind: .deletion, text: "old", oldLine: start + 1),
        .init(kind: .addition, text: "new", newLine: start + 1),
        .init(kind: .context, text: "separator", oldLine: start + 2, newLine: start + 2),
        .init(kind: .addition, text: "extra", newLine: start + 3),
      ]
    )
  }

  @Test func selectOnlyChangedLinesWithinOneHunk() {
    let first = hunk()
    var selection: DiffLineSelection?
    func click(_ index: Int, file: String = "a", extend: Bool = false, toggle: Bool = false) {
      selection = .selecting(
        index, in: first, file: file, current: selection, extend: extend, toggle: toggle)
    }
    click(0)
    #expect(selection == nil)
    click(4)
    click(1, extend: true)
    #expect(selection?.offsets == [1, 2, 4])
    #expect(selection?.anchor == 4)
    click(2, toggle: true)
    #expect(selection?.offsets == [1, 4])
    click(2, file: "b", extend: true)
    #expect(selection?.fileID == "b")
    #expect(selection?.offsets == [2])
    let next = DiffLineSelection.selecting(
      4, in: hunk(at: 20), file: "b", current: selection, extend: true, toggle: false)
    #expect(next?.offsets == [4])
    var incomplete = first
    incomplete.lines.append(.init(kind: .noNewlineMarker, text: "No newline at end of file"))
    let ignored = DiffLineSelection.selecting(
      1, in: incomplete, file: "b", current: next, extend: false, toggle: false)
    #expect(ignored == next)
    click(2, file: "b", toggle: true)
    #expect(selection == nil)
  }

  @MainActor @Test func selectingTextSelectsItsChangedLinesAndShowsTheirActions() throws {
    _ = NSApplication.shared
    let patch = PatchScrollView()
    patch.frame = NSRect(x: 0, y: 0, width: 500, height: 420)
    patch.canSelect = { _, _ in true }
    let stage = NSButton(title: "Stage", target: nil, action: nil)
    patch.lineActions = { _, _ in [stage] }
    patch.show([FileDiff(path: "file", hunks: [hunk()])])
    patch.layoutSubtreeIfNeeded()
    let view = try #require(patch.documentView?.subviews.compactMap { $0 as? HunkView }.first)
    let code = try #require(view.subviews.compactMap { $0 as? DiffCodeTextView }.first)

    // "header\nold\nnew\nseparator\nextra": from inside "old" to inside "separator".
    code.setSelectedRange(NSRange(location: 8, length: 10))
    #expect(patch.selection?.offsets == [1, 2])
    #expect(stage.isDescendant(of: view))

    // Only context lines are covered, so nothing can be staged.
    code.setSelectedRange(NSRange(location: 0, length: 3))
    #expect(patch.selection == nil)
    #expect(!stage.isDescendant(of: view))

    // A collapsed text selection keeps lines picked in the gutter.
    view.onSelect?(4, [])
    code.setSelectedRange(NSRange(location: 0, length: 0))
    #expect(patch.selection?.offsets == [4])
  }

  @MainActor @Test func keyboardSelectionIsLocalToTheFocusedHunk() throws {
    _ = NSApplication.shared
    let patch = PatchScrollView()
    patch.frame = NSRect(x: 0, y: 0, width: 500, height: 420)
    patch.canSelect = { _, _ in true }
    var applications = 0
    patch.onApply = { applications += 1 }
    patch.show([FileDiff(path: "file", hunks: [hunk(), hunk(at: 20)])])
    patch.layoutSubtreeIfNeeded()
    let document = try #require(patch.documentView)
    let views = document.subviews.compactMap { $0 as? HunkView }.sorted {
      $0.frame.minY < $1.frame.minY
    }
    try #require(views.count == 2)
    func press(_ view: HunkView, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws {
      let event = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
          context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
          keyCode: code))
      view.keyDown(with: event)
    }
    #expect(views[0].becomeFirstResponder())
    try press(views[0], 49)  // Space
    try press(views[0], 125, .shift)  // Shift-Down
    try press(views[0], 125, .shift)
    #expect(views[0].selected == [1, 2, 4])
    try press(views[0], 36)  // Return
    #expect(applications == 1)
    #expect(views[1].becomeFirstResponder())
    try press(views[1], 36)
    #expect(applications == 1)
    try press(views[1], 53)  // Escape
    #expect(views[0].selected.isEmpty)
    #expect(patch.selection == nil)
  }

  @MainActor @Test func visibleHunksFollowViewportAndSelectionSurvivesScrolling() throws {
    _ = NSApplication.shared
    let patch = PatchScrollView()
    patch.frame = NSRect(x: 0, y: 0, width: 540, height: 300)
    patch.canSelect = { _, _ in true }
    let file = FileDiff(path: "many.txt", hunks: (0..<300).map { hunk(at: 10 * $0 + 1) })
    patch.show([file])
    patch.layoutSubtreeIfNeeded()
    let document = try #require(patch.documentView)
    func visible() -> [HunkView] { document.subviews.compactMap { $0 as? HunkView } }
    let first = try #require(visible().min { $0.frame.minY < $1.frame.minY })
    #expect(visible().count < 10)
    first.onSelect?(1, [])
    first.onSelect?(2, .shift)
    #expect(first.selected == [1, 2])
    document.scroll(NSPoint(x: 0, y: document.frame.height / 2))
    patch.layoutSubtreeIfNeeded()
    #expect(!visible().contains(first))
    #expect(!visible().isEmpty)
    #expect(visible().allSatisfy { $0.selected.isEmpty })
    document.scroll(.zero)
    patch.layoutSubtreeIfNeeded()
    #expect(visible().contains { $0.selected == [1, 2] })
    patch.show([])
    #expect(patch.selection == nil)
    #expect(visible().isEmpty)
  }
}
