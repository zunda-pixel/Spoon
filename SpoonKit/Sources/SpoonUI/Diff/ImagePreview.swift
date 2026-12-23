import AppKit
import SpoonCore

/// Cancel both image reads when virtualization removes the preview.
final class ImagePreview: NSView {
  private let host = ContentHost()
  private var operation: Task<Void, Never>?

  init(file: FileDiff, loader: DiffImageLoader) {
    super.init(frame: .zero)
    host.pin(to: self)
    host.content = centered(spinner())
    load(file: file, loader: loader)
  }

  func load(file: FileDiff, loader: DiffImageLoader) {
    operation?.cancel()
    operation = Task { [weak host] in
      guard !Task.isCancelled else { return }
      let sides = await loader.load(file)
      guard !Task.isCancelled else { return }
      host?.content = sides.preview()
    }
  }

  required init?(coder: NSCoder) { fatalError() }
  deinit { operation?.cancel() }
}

@MainActor
extension ImageDiffSides {
  func preview() -> NSView {
    var panes: [NSView] = []
    if let old { panes.append(preview("Before", side: old, tint: .systemRed)) }
    if let new { panes.append(preview("After", side: new, tint: .systemGreen)) }
    let stack = row(panes, spacing: 12, alignment: .height)
    stack.distribution = .fillEqually
    return stack.inset(12)
  }

  private func preview(_ title: String, side: ImageDiffSide, tint: NSColor) -> NSView {
    var views: [NSView] = [label(title, .headline, color: tint)]
    if case .image(let image, let bytes) = side {
      let representation = image.representations.first
      let width = representation?.pixelsWide ?? Int(image.size.width)
      let height = representation?.pixelsHigh ?? Int(image.size.height)
      let details = "\(width) × \(height) px · \(bytes.formatted(.byteCount(style: .file)))"
      let picture = CheckerboardImage(image: image)
      picture.imageScaling = .scaleProportionallyDown
      picture.clipsToBounds = true
      picture.setAccessibilityLabel("\(title) image")
      picture.setAccessibilityValue(details)
      views.append(picture.flexible().flexible(.vertical))
      views.append(label(details, .caption1, color: .secondaryLabelColor))
    } else {
      views.append(centered(note("Image not available")))
    }
    return column(views)
  }
}

private final class CheckerboardImage: NSImageView {
  override func draw(_ dirtyRect: NSRect) {
    // AppKit may pass the dirty area of a shared backing layer. Paint
    // only this preview, never its title or the adjacent image.
    let region = dirtyRect.intersection(bounds)
    guard !region.isEmpty else { return }
    NSColor.textBackgroundColor.setFill()
    region.fill()
    NSColor.quaternaryLabelColor.setFill()
    let side: CGFloat = 8
    for y in Int(floor(region.minY / side))..<Int(ceil(region.maxY / side)) {
      for x in Int(floor(region.minX / side))..<Int(ceil(region.maxX / side))
      where (x + y).isMultiple(of: 2) {
        NSRect(x: CGFloat(x) * side, y: CGFloat(y) * side, width: side, height: side).fill()
      }
    }
    super.draw(dirtyRect)
  }
}
