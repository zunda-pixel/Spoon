import AppKit
import SpoonCore
import Testing

@testable import SpoonUI

@MainActor
@Suite(.serialized)
struct AppKitControlTests {
  init() { _ = NSApplication.shared }

  @Test func columnFillsWidthAfterReplacingContent() {
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 180))
    let field = InputField("Branch")
    let stack = column([field, NSView()])
    stack.pin(to: container, inset: 10)
    container.layoutSubtreeIfNeeded()
    #expect(field.frame.width == 340)
    let replacement = label("Short")
    stack.replace(with: [NSView(), replacement])
    container.setFrameSize(NSSize(width: 460, height: 240))
    container.layoutSubtreeIfNeeded()
    let alignment = replacement.alignmentRect(forFrame: replacement.frame)
    #expect(alignment.minX == 0)
    #expect(alignment.width == 440)
  }

  @Test func reloadClampsSelectionWithoutSimulatingAUserClick() {
    let list = ListPane("Commits", multiple: true)
    var events: [IndexSet] = []
    list.selected = { events.append($0) }
    list.reload(5, selection: [0, 2, 4])
    #expect(list.table.selectedRowIndexes == [0, 2, 4])
    list.reload(3, selection: [0, 2, 4])
    #expect(list.table.selectedRowIndexes == [0, 2])
    list.select([1, 3])
    #expect(list.table.selectedRowIndexes == [1])
    #expect(events.isEmpty)
    list.table.selectRowIndexes([2], byExtendingSelection: false)
    #expect(events == [[2]])
    list.setFrameSize(NSSize(width: 380, height: 240))
    list.reload(0, empty: "No commits")
    list.layoutSubtreeIfNeeded()
    let message = list.subviews.compactMap { $0 as? NSTextField }.first
    #expect(message?.stringValue == "No commits")
    #expect(message?.isHidden == false)
    #expect((message?.frame.width ?? 0) > 300)
    #expect(list.table.selectedRowIndexes.isEmpty)
    #expect(events == [[2]])
  }

  @Test func doubleClickCapturesTheSelectionBeforeOutlineHandling() throws {
    let tree = OutlinePane<String>("Files")
    let window = OutlineTestPanel(content: tree)
    defer { window.close() }
    tree.cell = { label($0) }
    tree.reload(["first", "second", "third"].map { OutlineNode($0) }) { $0 == "first" }
    window.layoutIfNeeded()
    tree.layoutSubtreeIfNeeded()
    let outline = tree.outline
    var origins: [[String]] = []
    var activated: [String] = []
    outline.onFirstMouseDown = { _ in origins.append(tree.selection) }
    tree.activate = { activated.append($0) }
    try window.click(outline, row: 1, count: 1)
    #expect(tree.selection == ["second"])
    try window.click(outline, row: 1, count: 2)
    #expect(origins == [["first"]])
    #expect(tree.selection == ["second"])
    #expect(activated == ["second"])
    tree.select { $0 != "third" }
    try window.click(outline, row: 0, count: 1)
    try window.click(outline, row: 0, count: 2)
    #expect(origins == [["first"], ["first", "second"]])
    #expect(activated == ["second", "first"])
  }

  @Test func replacingReadRejectsCancelledResultsEvenWhenTheySucceed() async {
    let sheet = FormSheet("Delete Branch", action: "Delete", destructive: true)
    #expect(sheet.primary.keyEquivalent.isEmpty)
    #expect(sheet.cancelButton.keyEquivalent == "\u{1b}")
    var results: [String] = []
    var oldRead: CheckedContinuation<String, Never>?
    await withCheckedContinuation { started in
      sheet.load("Reading…") {
        await withCheckedContinuation { continuation in
          oldRead = continuation
          started.resume()
        }
      } display: { _, result in
        results.append(result)
      }
    }
    let previous = sheet.operation
    sheet.load("Reading…") {
      "current"
    } display: { _, result in
      results.append(result)
    }
    #expect(!sheet.primary.isEnabled)
    await sheet.operation?.value
    oldRead?.resume(returning: "old")
    await previous?.value
    #expect(results == ["current"])
    #expect(sheet.primary.isEnabled)
  }

  @Test func settingsKeepInheritedAndUneditedGitValues() throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let model = RepositoryModel(
      repository: Repository(rootURL: root),
      gitClient: SystemGitClient(
        repositoryRoot: root, git: URL(filePath: "/usr/bin/git"), runner: SubprocessCommandRunner())
    )
    let config = RepositoryConfig(entries: [
      .init(scope: "global", key: "user.name", value: "Inherited"),
      .init(scope: "local", key: "user.email", value: "local@example.org"),
      .init(scope: "local", key: "fetch.prune", value: "Yes"),
      .init(scope: "local", key: "pull.rebase", value: "interactive"),
      .init(scope: "local", key: "blame.ignorerevsfile", value: ""),
    ])
    let form = FormSheet("Settings", action: "Save")
    let editor = RepositorySettings(config, form: form, model: model)
    let controls = editor.stack.arrangedSubviews.flatMap(\.subviews)
    let inputs = controls.compactMap { $0 as? InputField }
    let choices = controls.compactMap { $0 as? Choice }
    let name = try #require(inputs.first { $0.accessibilityLabel() == "Name" })
    let email = try #require(inputs.first { $0.accessibilityLabel() == "Email" })
    let prune = try #require(
      choices.first { $0.accessibilityLabel() == "Prune deleted remote branches on fetch" })
    #expect(name.stringValue.isEmpty)
    #expect(name.placeholderString == "Inherited (global)")
    #expect(prune.titleOfSelectedItem == "On")
    #expect(choices.contains { $0.titleOfSelectedItem == "interactive" })
    #expect(editor.changes.isEmpty)
    name.stringValue = "Local"
    name.onChange()
    email.stringValue = ""
    email.onChange()
    #expect(editor.changes == [.userName: "Local", .userEmail: nil])
    prune.selectItem(at: 0)
    prune.changed()
    #expect(editor.changes == [.userName: "Local", .userEmail: nil, .fetchPrune: nil])
  }

  @Test func imagePreviewsHaveSeparateBoundsAndAccessibleDimensions() throws {
    let before = NSImage(size: NSSize(width: 80, height: 64))
    let after = NSImage(size: NSSize(width: 100, height: 96))
    let sides = ImageDiffSides(
      old: .image(before, byteCount: 500), new: .image(after, byteCount: 600))
    let view = sides.preview()
    view.setFrameSize(NSSize(width: 380, height: 300))
    view.layoutSubtreeIfNeeded()
    let row = try #require(view.subviews.first as? NSStackView)
    let images = row.arrangedSubviews.flatMap(\.subviews).compactMap { $0 as? NSImageView }
    try #require(images.count == 2)
    #expect(images.allSatisfy { $0.clipsToBounds })
    #expect(images.map { $0.accessibilityLabel() } == ["Before image", "After image"])
    let left = images[0].convert(images[0].bounds, to: view)
    let right = images[1].convert(images[1].bounds, to: view)
    #expect(!left.intersects(right))
    #expect(left.width > 150 && right.width > 150)
    #expect((images[0].accessibilityValue() as? String)?.contains("80 × 64") == true)
  }

  @Test func repositoryAndWorktreeFormsExplainInvalidDestinations() throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let parent = InputField("Location", value: folder.deletingLastPathComponent().path)
    let name = InputField("Folder name", value: folder.lastPathComponent)
    #expect(!RepositoryCreation.validateDestination(parent: parent, name: name))
    #expect(name.validationError?.contains("already exists") == true)
    name.stringValue = "../unexpected"
    #expect(!RepositoryCreation.validateDestination(parent: parent, name: name))
    #expect(name.accessibilityHelp() == name.validationError)
    parent.stringValue = folder.path
    name.stringValue = "New 日本語"
    #expect(RepositoryCreation.validateDestination(parent: parent, name: name))
    #expect(name.validationError == nil)
    #expect(!FileManager.default.fileExists(atPath: folder.appending(component: name.value).path))
  }

  @Test func cloneLocationPrefersLastUsedFolderWhileItExists() throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let fallback = RepositoryCreation.defaultLocation(lastUsed: nil)
    #expect(RepositoryCreation.defaultLocation(lastUsed: folder.path) == fallback)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(RepositoryCreation.defaultLocation(lastUsed: folder.path) == folder.path)
    let file = folder.appending(component: "file")
    try Data().write(to: file)
    #expect(RepositoryCreation.defaultLocation(lastUsed: file.path) == fallback)
  }

  @Test func windowWithoutToolbarUsesContentLayout() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 400),
      styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
    #expect(WindowChrome.contentTop(in: window) == window.contentLayoutRect.maxY)
  }

  @Test func rebaseReorderPreservesEditsAndRevalidatesSteps() throws {
    func commit(_ digit: String) throws -> Commit {
      let oid = try #require(ObjectID(rawValue: String(repeating: digit, count: 40)))
      return Commit(
        oid: oid, parents: [], subject: digit, authorName: "Dev", authorEmail: "dev@example.com",
        authoredAt: .distantPast, committedAt: .distantPast)
    }
    let plan = RebasePlan(
      steps: [
        .init(action: .reword, commit: try commit("1"), newMessage: "Edited subject"),
        .init(action: .fixup, commit: try commit("2")),
        .init(action: .pick, commit: try commit("3")),
      ], baseOID: nil)
    let editor = RebaseEditor(plan)
    var changes = 0
    editor.onChange = { changes += 1 }
    editor.move(0, to: -1)
    editor.move(1, to: 1)
    #expect(changes == 0)
    editor.move(0, to: 2)
    #expect(editor.plan.validationError == .squashWithoutTarget)
    #expect(editor.plan.steps.last?.newMessage == "Edited subject")
    editor.move(2, to: 0)
    #expect(editor.plan == plan)
    #expect(changes == 2)
  }

  @Test func referenceBadgeDrawsAnOpaqueBackgroundBehindItsLabel() throws {
    let badge = ReferenceBadge(NSTextField(labelWithString: "0.0.28"), fill: .systemYellow)
    badge.frame = NSRect(origin: .zero, size: badge.fittingSize)
    badge.layoutSubtreeIfNeeded()
    let bitmap = try #require(badge.bitmapImageRepForCachingDisplay(in: badge.bounds))
    badge.cacheDisplay(in: badge.bounds, to: bitmap)
    // Just inside the leading edge, clear of the text and the rounded corners.
    let color = try #require(bitmap.colorAt(x: 2, y: bitmap.pixelsHigh / 2))
    #expect(color.alphaComponent == 1)
  }
}

/// Inactive ordinary windows can ignore the first click. Deliver actual
/// AppKit click sequences without taking keyboard focus from the user.
final class OutlineTestPanel: NSPanel {
  init(content: NSView) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 540, height: 600),
      styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    contentView = content
    alphaValue = 0
    orderBack(nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  func click(_ outline: NSOutlineView, row: Int, count: Int) throws {
    let rect = outline.rect(ofRow: row)
    let point = outline.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(
        NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber,
          context: nil, eventNumber: count, clickCount: count,
          pressure: type == .leftMouseDown ? 1 : 0))
      sendEvent(event)
    }
  }
}
