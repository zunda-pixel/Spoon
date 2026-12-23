import AppKit

/// Document-modal forms share field alignment, validation, progress and
/// Escape/Return behavior. Data and actions belong to the presenting feature.
final class FormSheet: NSPanel {
  let fields = column(spacing: 10)
  let primary: ActionButton
  let cancelButton: ActionButton
  let extra = row([])
  private let progress = spinner()
  private var inputs: [InputField] = []
  private let validationNote = label("", .callout, color: .systemRed, wrap: true)
  private let status = label("", .callout, color: .secondaryLabelColor, wrap: true)
  private let bodyWidth: CGFloat
  private var submitted: ((FormSheet) -> Void)?
  private var validation: () -> Bool = { true }
  private var waiting = false
  var changed: (() -> Void)?
  var onDismiss: (() -> Void)?
  var operation: Task<Void, Never>? { willSet { operation?.cancel() } }

  init(
    _ name: String, detail: String = "", action: String? = nil, destructive: Bool = false,
    width: CGFloat = 460
  ) {
    bodyWidth = width
    primary = ActionButton(action ?? "OK")
    cancelButton = ActionButton(action == nil ? "Done" : "Cancel")
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: width + 40, height: 180),
      styleMask: [.titled], backing: .buffered, defer: true)
    isReleasedWhenClosed = false
    title = name
    primary.isHidden = action == nil
    primary.hasDestructiveAction = destructive
    primary.keyEquivalent = destructive ? "" : "\r"
    primary.onPress = { [weak self] in self?.submit() }
    cancelButton.keyEquivalent = action == nil ? "\r" : "\u{1b}"
    cancelButton.onPress = { [weak self] in self?.cancelOperation(nil) }
    progress.stopAnimation(nil)
    validationNote.isHidden = true
    status.isHidden = true
    status.maximumNumberOfLines = 4
    let footer = row([progress, extra, spacer(), cancelButton, primary])
    let layout = column(
      [label(name, .title3, wrap: true), fields, validationNote, status, footer], spacing: 14)
    layout.sized(width: width)
    if !detail.isEmpty { add(note(detail)) }
    let container = NSView()
    layout.pin(to: container, inset: 20)
    contentView = container
  }

  required init?(coder: NSCoder) { fatalError() }

  func add(_ view: NSView) {
    fields.addArrangedSubview(view)
  }

  func line(_ title: String, _ view: NSView) {
    let key = label(title, wrap: true).sized(width: min(136, bodyWidth * 0.3))
    key.alignment = .right
    add(row([key, view], spacing: 10))
  }

  @discardableResult
  func input(_ title: String, value: String = "", prompt: String? = nil) -> InputField {
    let field = InputField(title, value: value, prompt: prompt)
    inputs.append(field)
    field.onChange = { [weak self] in self?.refreshForm() }
    line(title, field)
    return field
  }

  func toggle(_ title: String, _ value: Bool = false) -> ActionButton {
    let toggle = check(title, value) { [weak self] _ in self?.refreshForm() }
    add(row([toggle, spacer()]))
    return toggle
  }

  func choice(_ title: String, _ titles: [String], selected: Int = 0) -> Choice {
    let field = Choice(title, titles, selected: selected)
    field.changed = { [weak self] in self?.refreshForm() }
    line(title, field)
    return field
  }

  func editor(_ title: String, value: String = "", height: CGFloat = 100) -> TextPane {
    let pane = TextPane(title, editable: true, height: height)
    pane.text = value
    pane.onChange = { [weak self] in self?.refreshForm() }
    add(column([label(title, .headline), pane], spacing: 5))
    return pane
  }

  func folder(_ title: String = "Location", value: String) -> InputField {
    let path = InputField(title, value: value)
    inputs.append(path)
    path.onChange = { [weak self] in self?.refreshForm() }
    let choose = ActionButton("Choose…") { [weak self] in
      self?.chooseFolder(title, at: URL(filePath: path.stringValue), create: true) {
        [weak self] url in
        path.stringValue = url.path(percentEncoded: false)
        self?.refreshForm()
      }
    }
    line(title, row([path, choose]))
    return path
  }

  func show(on parent: NSWindow?, submit: ((FormSheet) -> Void)? = nil) {
    show(on: parent, validate: { true }, submit: submit)
  }

  func show(
    on parent: NSWindow?, validate: @escaping () -> Bool,
    submit: ((FormSheet) -> Void)? = nil
  ) {
    guard let parent else { return }
    validation = validate
    submitted = submit
    refreshForm()
    trackUI { [weak self] in self?.validatePrimaryButton() }
    parent.beginSheet(self) { [self] _ in
      operation?.cancel()
      submitted = nil
      validation = { false }
      changed = nil
      onDismiss?()
      onDismiss = nil
    }
  }

  private func validatePrimaryButton() {
    primary.isEnabled = validation() && !waiting
    let error = inputs.first { !$0.stringValue.isEmpty && $0.validationError != nil }?
      .validationError
    validationNote.stringValue = error ?? ""
    validationNote.isHidden = waiting || error == nil
  }

  func refreshForm() {
    changed?()
    validatePrimaryButton()
    guard let contentView else { return }
    contentView.layoutSubtreeIfNeeded()
    let size = contentView.fittingSize
    if contentView.frame.size != size { setContentSize(size) }
  }

  func report(_ message: String = "", busy: Bool = false, error: Bool = false) {
    status.stringValue = message
    status.toolTip = message
    status.textColor = error ? .systemRed : .secondaryLabelColor
    status.isHidden = message.isEmpty
    if busy { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    waiting = busy
    refreshForm()
  }

  func finish() {
    operation?.cancel()
    sheetParent?.endSheet(self)
  }

  override func cancelOperation(_ sender: Any?) {
    finish()
  }

  private func submit() {
    guard !waiting, validation() else { return }
    submitted?(self)
  }
}

extension InputField {
  var value: String { stringValue.trimmed }
}

extension FormSheet {
  /// Replacing a read (e.g. after changing a query) cancels it. Some git
  /// commands can complete after cancellation, so also discard stale output.
  func load<Value>(
    _ message: String,
    read: @escaping @MainActor () async throws -> Value,
    display: @escaping @MainActor (FormSheet, Value) -> Void
  ) {
    report(message, busy: true)
    operation = Task { [weak self] in
      do {
        try Task.checkCancellation()
        let result = try await read()
        guard let self, !Task.isCancelled else { return }
        display(self, result)
        if !Task.isCancelled { report() }
      } catch {
        guard !Task.isCancelled else { return }
        self?.report(error.localizedDescription, error: true)
      }
    }
  }
}
