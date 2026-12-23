import AppKit

/// An Auto Layout document whose width always follows its clip view.
final class VerticalScroll: NSScrollView {
  private final class Document: NSView {
    override var isFlipped: Bool { true }
  }

  init(_ content: NSView, inset: CGFloat = 0) {
    super.init(frame: .zero)
    hasVerticalScroller = true
    autohidesScrollers = true
    drawsBackground = false
    let document = Document()
    content.pin(to: document, inset: inset)
    document.translatesAutoresizingMaskIntoConstraints = false
    documentView = document
    NSLayoutConstraint.activate([
      document.widthAnchor.constraint(equalTo: contentView.widthAnchor),
      document.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      document.topAnchor.constraint(equalTo: contentView.topAnchor),
    ])
  }

  required init?(coder: NSCoder) { fatalError() }
}
