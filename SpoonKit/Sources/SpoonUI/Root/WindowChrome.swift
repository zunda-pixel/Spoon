import AppKit
import AppKitPrivate

/// The native tab strip can extend below the toolbar as tabs are attached or
/// detached. Measure the visible chrome, in window coordinates, without
/// changing AppKit's private views. The public content layout rect is also
/// the fallback if a class or the frame view is unavailable.
@MainActor
enum WindowChrome {
  private static let barClasses = [toolbarViewClass(), tabBarClass()].compactMap {
    $0 as? NSView.Type
  }

  static func contentTop(in window: NSWindow) -> CGFloat {
    let layout = window.contentLayoutRect
    guard let content = window.contentView, let frame = unsafe content.superview,
      !barClasses.isEmpty
    else {
      return layout.maxY
    }
    var top = layout.maxY
    func measure(_ view: NSView) {
      guard view !== content, !view.isHidden, view.alphaValue > 0 else { return }
      if barClasses.contains(where: { view.isKind(of: $0) }) {
        let rect = view.convert(view.bounds, to: nil)
        if !rect.isEmpty && rect.minY > layout.midY { top = min(top, rect.minY) }
      }
      for child in view.subviews { measure(child) }
    }
    measure(frame)
    return top
  }
}
