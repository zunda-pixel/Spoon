import AppKit
import Observation

/// Observe just the properties read by one part of the interface. Observation
/// fires before the write, so coalesce changes until the next main-actor turn.
/// Always capture the owner weakly, including on the first update.
@MainActor
func trackUI(_ update: @escaping @MainActor () -> Void) {
  withObservationTracking {
    update()
  } onChange: {
    Task { @MainActor in trackUI(update) }
  }
}

extension NSView {
  // AppKit exposes this as unowned(unsafe). Only access it synchronously on the main actor.
  var hostWindow: NSWindow? { unsafe window }

  func pin(to parent: NSView, inset: CGFloat = 0, safeArea: Bool = false) {
    translatesAutoresizingMaskIntoConstraints = false
    parent.addSubview(self)
    let area = parent.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      leadingAnchor.constraint(
        equalTo: safeArea ? area.leadingAnchor : parent.leadingAnchor, constant: inset),
      trailingAnchor.constraint(
        equalTo: safeArea ? area.trailingAnchor : parent.trailingAnchor, constant: -inset),
      topAnchor.constraint(equalTo: safeArea ? area.topAnchor : parent.topAnchor, constant: inset),
      bottomAnchor.constraint(
        equalTo: safeArea ? area.bottomAnchor : parent.bottomAnchor, constant: -inset),
    ])
  }

  func inset(_ amount: CGFloat) -> NSView {
    let parent = NSView()
    pin(to: parent, inset: amount)
    return parent
  }

  @discardableResult
  func sized(width: CGFloat? = nil, height: CGFloat? = nil) -> Self {
    translatesAutoresizingMaskIntoConstraints = false
    if let width { widthAnchor.constraint(equalToConstant: width).isActive = true }
    if let height { heightAnchor.constraint(equalToConstant: height).isActive = true }
    return self
  }

  func flexible(_ axis: NSLayoutConstraint.Orientation = .horizontal) -> Self {
    setContentHuggingPriority(.defaultLow - 1, for: axis)
    setContentCompressionResistancePriority(.defaultLow, for: axis)
    return self
  }

  func help(_ text: String) -> Self {
    toolTip = text
    setAccessibilityHelp(text)
    return self
  }
}

extension NSStackView {
  func replace(with views: [NSView]) {
    for child in arrangedSubviews { child.removeFromSuperview() }
    for child in views { addArrangedSubview(child) }
  }
}

/// NSStackView aligns views across the stack but doesn't stretch them.
/// Allow large labels to truncate and scroll views to fill the available
/// width, including items added after the initial layout.
private final class ColumnStack: NSStackView {
  override func addArrangedSubview(_ view: NSView) {
    super.addArrangedSubview(view)
    let fill = view.widthAnchor.constraint(equalTo: widthAnchor)
    fill.priority = .defaultHigh + 1
    fill.isActive = true
  }
}

@MainActor
func column(
  _ views: [NSView] = [], spacing: CGFloat = 8,
  alignment: NSLayoutConstraint.Attribute = .width
) -> NSStackView {
  let stack = alignment == .width ? ColumnStack() : NSStackView()
  stack.orientation = .vertical
  stack.alignment = alignment == .width ? .leading : alignment
  stack.distribution = .fill
  stack.spacing = spacing
  for view in views { stack.addArrangedSubview(view) }
  return stack
}

@MainActor
func row(
  _ views: [NSView], spacing: CGFloat = 8,
  alignment: NSLayoutConstraint.Attribute = .centerY
) -> NSStackView {
  let stack = NSStackView(views: views)
  stack.orientation = .horizontal
  stack.distribution = .fill
  stack.alignment = alignment == .height ? .top : alignment
  stack.spacing = spacing
  if alignment == .height {
    for view in views { view.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true }
  }
  return stack
}

@MainActor
func spacer() -> NSView {
  NSView().flexible().flexible(.vertical)
}

@MainActor
func divider() -> NSBox {
  let box = NSBox()
  box.boxType = .separator
  return box
}

@MainActor
func label(
  _ text: String, _ style: NSFont.TextStyle = .body, color: NSColor = .labelColor,
  wrap: Bool = false
) -> NSTextField {
  let field = wrap ? NSTextField(wrappingLabelWithString: text) : NSTextField(labelWithString: text)
  field.font = .preferredFont(forTextStyle: style)
  field.textColor = color
  field.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
  field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
  field.setContentCompressionResistancePriority(.required, for: .vertical)
  return field
}

@MainActor
func note(_ text: String) -> NSTextField {
  label(text, .callout, color: .secondaryLabelColor, wrap: true)
}

@MainActor
func symbol(_ name: String, _ description: String? = nil) -> NSImage? {
  NSImage(systemSymbolName: name, accessibilityDescription: description)
}

@MainActor
func icon(_ name: String, color: NSColor = .secondaryLabelColor, style: NSFont.TextStyle = .body)
  -> NSImageView
{
  let image = NSImageView()
  image.image = symbol(name)
  image.contentTintColor = color
  image.symbolConfiguration = .init(textStyle: style)
  image.setAccessibilityElement(false)
  return image
}

@MainActor
func centered(_ content: NSView, margin: CGFloat = 20) -> NSView {
  let parent = NSView()
  parent.addSubview(content)
  content.translatesAutoresizingMaskIntoConstraints = false
  let minLeft = content.leadingAnchor.constraint(
    greaterThanOrEqualTo: parent.leadingAnchor, constant: margin)
  let minTop = content.topAnchor.constraint(
    greaterThanOrEqualTo: parent.topAnchor, constant: margin)
  minLeft.priority = .defaultHigh
  minTop.priority = .defaultHigh
  NSLayoutConstraint.activate([
    content.centerXAnchor.constraint(equalTo: parent.centerXAnchor),
    content.centerYAnchor.constraint(equalTo: parent.centerYAnchor), minLeft, minTop,
  ])
  return parent
}

@MainActor
func placeholder(
  _ title: String = "No Selection",
  _ explanation: String = "Select a file or commit to see its changes.",
  symbol name: String = "doc.text.magnifyingglass", actions: [NSView] = []
) -> NSView {
  let titleField = label(title, .title3, color: .secondaryLabelColor, wrap: true)
  titleField.alignment = .center
  let body = note(explanation)
  body.alignment = .center
  let stack = column(
    [icon(name, color: .tertiaryLabelColor, style: .largeTitle), titleField, body] + actions,
    spacing: 10, alignment: .centerX)
  stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
  return centered(stack)
}

@MainActor
func spinner() -> NSProgressIndicator {
  let progress = NSProgressIndicator()
  progress.style = .spinning
  progress.controlSize = .small
  progress.isDisplayedWhenStopped = false
  progress.startAnimation(nil)
  return progress
}

/// Wrapper for a native text system with scrolling, selection, undo and Find.
final class TextPane: NSScrollView, NSTextViewDelegate {
  let editor = NSTextView()
  var onChange: (() -> Void)?
  var text: String {
    get { editor.string }
    set {
      guard newValue != editor.string else { return }
      editor.string = newValue
      editor.scrollToBeginningOfDocument(nil)
    }
  }

  init(_ name: String, editable: Bool = false, code: Bool = false, height: CGFloat? = nil) {
    super.init(frame: .zero)
    hasVerticalScroller = true
    autohidesScrollers = true
    borderType = editable ? .bezelBorder : .noBorder
    editor.isEditable = editable
    editor.isSelectable = true
    editor.isRichText = false
    editor.allowsUndo = editable
    editor.usesFindBar = true
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.textContainerInset = NSSize(width: 6, height: 8)
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    editor.autoresizingMask = [.width]
    unsafe editor.textContainer?.widthTracksTextView = true
    editor.font =
      code
      ? .monospacedSystemFont(
        ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize,
        weight: .regular) : .preferredFont(forTextStyle: .body)
    editor.setAccessibilityLabel(name)
    editor.delegate = self
    documentView = editor
    sized(height: height)
  }

  required init?(coder: NSCoder) { fatalError() }

  func textDidChange(_ notification: Notification) { onChange?() }
}

/// A replaceable region of a screen. Removing the old subtree also releases
/// its event handlers and cancels any view-owned work.
final class ContentHost: NSView {
  var content: NSView? {
    didSet {
      if content === oldValue { return }
      oldValue?.removeFromSuperview()
      content?.pin(to: self)
    }
  }
}

extension String {
  var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
  var nonEmpty: String? { trimmed.isEmpty ? nil : trimmed }
}
