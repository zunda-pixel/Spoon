import AppKit
import Testing

@testable import SpoonUI

@Suite("Wrapping controls")
struct WrappingLayoutTests {
  @MainActor
  @Test func stackedActionsCanWrapAcrossMoreThanTwoRows() {
    let buttons = WrappingLayout((0..<3).map { _ in NSView().sized(width: 60, height: 30) })
    let layout = WrappingLayout(
      [NSView().sized(width: 40, height: 20), buttons], alignsLastGroup: true)
    layout.setFrameSize(NSSize(width: 100, height: 134))
    layout.layoutSubtreeIfNeeded()
    #expect(layout.intrinsicContentSize.height == 134)
    #expect(buttons.frame == CGRect(x: 40, y: 28, width: 60, height: 106))
    #expect(buttons.subviews.last?.frame.minY == 76)
  }

  @MainActor
  @Test func groupsAdaptInPlaceWhenResizing() {
    let actions = NSView().sized(width: 60, height: 30)
    let layout = WrappingLayout(
      [NSView().sized(width: 60, height: 20), actions], alignsLastGroup: true)
    layout.setFrameSize(NSSize(width: 160, height: 30))
    layout.layoutSubtreeIfNeeded()
    #expect(layout.intrinsicContentSize.height == 30)
    #expect(actions.frame.origin == CGPoint(x: 100, y: 0))
    layout.setFrameSize(NSSize(width: 100, height: 58))
    layout.layoutSubtreeIfNeeded()
    #expect(layout.intrinsicContentSize.height == 58)
    #expect(actions.frame.origin == CGPoint(x: 40, y: 28))
  }

  @Test func fitsAnExactWidthWithoutWrapping() {
    let arrangement = WrappingLayout.Arrangement(
      sizes: [CGSize(width: 40, height: 20), CGSize(width: 50, height: 30)],
      width: 98, spacing: 8
    )
    #expect(arrangement.size == CGSize(width: 98, height: 30))
    #expect(arrangement.frames[1].origin == CGPoint(x: 48, y: 0))
  }

  @Test func wrapsBelowTheTallestControlAndPreservesOrder() {
    let arrangement = WrappingLayout.Arrangement(
      sizes: [
        CGSize(width: 40, height: 30), CGSize(width: 50, height: 20), CGSize(width: 60, height: 25),
      ],
      width: 98, spacing: 8
    )
    #expect(arrangement.frames[2].origin == CGPoint(x: 0, y: 38))
    #expect(arrangement.size == CGSize(width: 98, height: 63))
  }

  @Test func unconstrainedWidthUsesOneRow() {
    let arrangement = WrappingLayout.Arrangement(
      sizes: [CGSize(width: 40, height: 20), CGSize(width: 50, height: 30)],
      width: nil, spacing: 8
    )
    #expect(arrangement.size == CGSize(width: 98, height: 30))
  }

  @Test func emptyContentHasNoSpacingOrHeight() {
    let arrangement = WrappingLayout.Arrangement(sizes: [], width: 100, spacing: 8)
    #expect(arrangement.frames.isEmpty)
    #expect(arrangement.size == .zero)
  }

  @Test func zeroWidthDoesNotAddAnEmptyFirstRow() {
    let arrangement = WrappingLayout.Arrangement(
      sizes: [CGSize(width: 40, height: 20), CGSize(width: 50, height: 30)],
      width: 0, spacing: 8
    )
    #expect(arrangement.frames[0].origin == .zero)
    #expect(arrangement.frames[1].origin == CGPoint(x: 0, y: 28))
    #expect(arrangement.size == CGSize(width: 50, height: 58))
  }
}
