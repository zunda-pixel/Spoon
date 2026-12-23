import AppKit

final class WrappingLayout: NSView {
  /// Pure placement calculation, shared by measurement and placement.
  struct Arrangement {
    let frames: [CGRect]
    let size: CGSize

    init(sizes: [CGSize], width: CGFloat?, spacing: CGFloat) {
      let limit = width ?? .infinity
      var frames: [CGRect] = []
      var x: CGFloat = 0
      var y: CGFloat = 0
      var rowHeight: CGFloat = 0
      var usedWidth: CGFloat = 0
      for size in sizes {
        if x > 0, x + size.width > limit {
          x = 0
          y += rowHeight + spacing
          rowHeight = 0
        }
        frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
        usedWidth = max(usedWidth, x + size.width)
        rowHeight = max(rowHeight, size.height)
        x += size.width + spacing
      }
      self.frames = frames
      self.size = CGSize(width: usedWidth, height: y + rowHeight)
    }
  }
  private let spacing: CGFloat
  private let alignsLastGroup: Bool
  override var isFlipped: Bool { true }

  init(_ views: [NSView], spacing: CGFloat = 8, alignsLastGroup: Bool = false) {
    self.spacing = spacing
    self.alignsLastGroup = alignsLastGroup
    super.init(frame: .zero)
    for view in views { addSubview(view) }
    setContentCompressionResistancePriority(.required, for: .vertical)
  }

  required init?(coder: NSCoder) { fatalError() }

  func arrangement(width: CGFloat?) -> Arrangement {
    let sizes = subviews.filter { !$0.isHidden }.map { view -> CGSize in
      if let group = view as? WrappingLayout {
        return group.arrangement(width: width).size
      }
      return view.fittingSize
    }
    return Arrangement(sizes: sizes, width: width, spacing: spacing)
  }

  override var intrinsicContentSize: NSSize {
    let size = arrangement(width: bounds.width > 0 ? bounds.width : nil).size
    return NSSize(width: NSView.noIntrinsicMetric, height: size.height)
  }

  override func setFrameSize(_ newSize: NSSize) {
    let previous = bounds.width
    super.setFrameSize(newSize)
    if previous != newSize.width { invalidateIntrinsicContentSize() }
  }

  override func layout() {
    super.layout()
    let views = subviews.filter { !$0.isHidden }
    let frames = arrangement(width: bounds.width).frames
    for (index, view) in views.enumerated() {
      var frame = frames[index]
      if alignsLastGroup && index == views.count - 1 {
        frame.origin.x = max(frame.origin.x, bounds.width - frame.width)
      }
      view.frame = frame
    }
  }
}
