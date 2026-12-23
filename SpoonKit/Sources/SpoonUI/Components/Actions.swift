import AppKit

/// AppKit's control and menu targets are weak. Let each control own its
/// action, without having to keep separate target objects alive in a window.
final class ActionButton: NSButton {
  var onPress: () -> Void = {}

  init(
    _ title: String, symbol name: String? = nil, enabled: Bool = true,
    action: @escaping () -> Void = {}
  ) {
    super.init(frame: .zero)
    self.title = title
    bezelStyle = .push
    setButtonType(.momentaryPushIn)
    if let name {
      image = symbol(name)
      imagePosition = .imageLeading
    }
    isEnabled = enabled
    target = self
    self.action = #selector(performAction)
    onPress = action
  }

  required init?(coder: NSCoder) { fatalError() }

  @objc private func performAction() { onPress() }

  var checked: Bool {
    get { state == .on }
    set { state = newValue ? .on : .off }
  }
}

@MainActor
func check(_ title: String, _ value: Bool = false, action: @escaping (Bool) -> Void = { _ in })
  -> ActionButton
{
  let button = ActionButton(title)
  button.setButtonType(.switch)
  button.checked = value
  button.onPress = { [weak button] in action(button?.checked == true) }
  return button
}

@MainActor
func iconButton(
  _ title: String, _ name: String, enabled: Bool = true,
  action: @escaping () -> Void
) -> ActionButton {
  let button = ActionButton(title, symbol: name, enabled: enabled, action: action)
  button.bezelStyle = .toolbar
  button.imagePosition = .imageOnly
  button.setAccessibilityLabel(title)
  return button.help(title)
}

final class InputField: NSTextField, NSTextFieldDelegate {
  var onChange: () -> Void = {}
  var validationError: String? {
    didSet {
      guard validationError != oldValue else { return }
      toolTip = validationError
      setAccessibilityHelp(validationError)
    }
  }
  var onReturn: (() -> Void)?

  init(_ name: String, value: String = "", prompt: String? = nil) {
    super.init(frame: .zero)
    stringValue = value
    placeholderString = prompt ?? name
    bezelStyle = .roundedBezel
    usesSingleLineMode = true
    lineBreakMode = .byTruncatingMiddle
    setAccessibilityLabel(name)
    delegate = self
    target = self
    action = #selector(submit)
    cell?.sendsActionOnEndEditing = false
    _ = flexible()
  }

  required init?(coder: NSCoder) { fatalError() }

  func controlTextDidChange(_ obj: Notification) { onChange() }

  @objc private func submit() {
    if let onReturn { onReturn() } else { hostWindow?.defaultButtonCell?.performClick(self) }
  }
}

final class SearchField: NSSearchField, NSSearchFieldDelegate {
  var changed: (String) -> Void = { _ in }
  var submitted: (() -> Void)?

  init(_ name: String) {
    super.init(frame: .zero)
    placeholderString = name
    setAccessibilityLabel(name)
    delegate = self
    sendsWholeSearchString = true
    target = self
    action = #selector(submit)
    _ = flexible()
  }

  required init?(coder: NSCoder) { fatalError() }

  func controlTextDidChange(_ obj: Notification) { changed(stringValue) }
  @objc private func submit() { submitted?() }
}

final class Choice: NSPopUpButton {
  var changed: () -> Void = {}

  init(_ name: String, _ titles: [String], selected: Int = 0) {
    super.init(frame: .zero, pullsDown: false)
    addItems(withTitles: titles)
    if titles.indices.contains(selected) { selectItem(at: selected) }
    setAccessibilityLabel(name)
    target = self
    action = #selector(choose)
    setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
  }

  required init?(coder: NSCoder) { fatalError() }

  @objc private func choose() { changed() }
}

final class MenuButton: NSPopUpButton, NSMenuDelegate {
  private let populate: (NSMenu) -> Void

  init(_ title: String, symbol name: String? = nil, populate: @escaping (NSMenu) -> Void) {
    self.populate = populate
    super.init(frame: .zero, pullsDown: true)
    addItem(withTitle: title)
    if let name { item(at: 0)?.image = symbol(name) }
    menu?.delegate = self
    menu?.autoenablesItems = false
    setAccessibilityLabel(title)
  }

  required init?(coder: NSCoder) { fatalError() }

  func menuNeedsUpdate(_ menu: NSMenu) {
    while menu.numberOfItems > 1 { menu.removeItem(at: 1) }
    populate(menu)
  }
}

@MainActor private final class ActionItem: NSMenuItem, NSMenuItemValidation {
  var performAction: () -> Void = {}
  var validate: ((NSMenuItem) -> Bool)?

  @objc func invoke() { performAction() }
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { validate?(menuItem) ?? isEnabled }
}

@MainActor extension NSMenu {
  @discardableResult
  func command(
    _ title: String, symbol name: String? = nil, key: String = "",
    modifiers: NSEvent.ModifierFlags = .command, enabled: Bool = true,
    checked: Bool = false, destructive: Bool = false,
    validate: ((NSMenuItem) -> Bool)? = nil, action: @escaping () -> Void
  ) -> NSMenuItem {
    let item = ActionItem(title: title, action: #selector(ActionItem.invoke), keyEquivalent: key)
    item.target = item
    item.performAction = action
    item.validate = validate
    item.keyEquivalentModifierMask = modifiers
    item.isEnabled = enabled
    item.state = checked ? .on : .off
    if destructive { item.image = symbol("trash") }
    if let name { item.image = symbol(name) }
    addItem(item)
    return item
  }

  @discardableResult
  func group(_ title: String, enabled: Bool = true, _ build: (NSMenu) -> Void = { _ in }) -> NSMenu
  {
    let submenu = NSMenu(title: title)
    submenu.autoenablesItems = autoenablesItems
    let item = addItem(withTitle: title, action: nil, keyEquivalent: "")
    item.submenu = submenu
    item.isEnabled = enabled
    build(submenu)
    return submenu
  }

  func separate() {
    if let last = items.last, !last.isSeparatorItem { addItem(.separator()) }
  }
}

extension NSWindow {
  func message(_ title: String, _ detail: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.beginSheetModal(for: self)
  }

  func confirm(
    _ title: String, _ detail: String, action: String, destructive: Bool = true,
    perform: @escaping @MainActor () -> Void
  ) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    let cancel = alert.addButton(withTitle: "Cancel")
    cancel.keyEquivalent = "\u{1b}"
    let accept = alert.addButton(withTitle: action)
    accept.hasDestructiveAction = destructive
    alert.beginSheetModal(for: self) { response in
      if response == .alertSecondButtonReturn { perform() }
    }
  }

  func chooseFolder(
    _ title: String, at url: URL? = nil, create: Bool = false,
    selected: @escaping @MainActor (URL) -> Void
  ) {
    let panel = NSOpenPanel()
    panel.title = title
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = create
    panel.directoryURL = url
    panel.beginSheetModal(for: self) { result in
      if result == .OK, let url = panel.url { selected(url) }
    }
  }
}

@MainActor
func copyText(_ string: String) {
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(string, forType: .string)
}
