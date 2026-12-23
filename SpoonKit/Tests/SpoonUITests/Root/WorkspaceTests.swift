import AppKit
import SpoonCore
import Testing

@testable import SpoonUI

/// Exercise the actual index and the AppKit controllers without a visible
/// window, global Git configuration, network access, or the user's recent documents.
@MainActor
@Suite(.serialized)
struct WorkspaceTests {
  @Test func transfersRespectTheIndexAndRejectStalePaths() {
    let status = WorkingTreeStatus(entries: [
      .init(path: "both", staged: .modified, unstaged: .modified),
      .init(path: "conflict", conflict: .bothModified),
      .init(path: "new", isUntracked: true),
      .init(path: "index", staged: .added),
    ])
    let files: [FileSelection] = [
      .init(path: "both", area: .staged), .init(path: "both", area: .unstaged),
      .init(path: "conflict", area: .conflicted), .init(path: "new", area: .untracked),
      .init(path: "index", area: .unstaged), .init(path: "gone", area: .staged),
    ]
    let items = files.map(ChangeTransfer.init)
    #expect(
      ChangeTransfer.paths(items + items, into: .staged, status: status) == [
        "both", "conflict", "new",
      ])
    #expect(ChangeTransfer.paths(items, into: .unstaged, status: status) == ["both"])
    #expect(ChangeTransfer.paths([items[0]], into: .staged, status: status).isEmpty)
    #expect(ChangeTransfer.paths(items, into: .conflicted, status: status).isEmpty)
  }

  @Test func disclosureImagesFollowRowHeightAndHeadersScrollWithTheFiles() async throws {
    _ = NSApplication.shared
    let git = IsolatedGit()
    let manager = FileManager.default
    try manager.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    let folder = git.root.appending(path: ".github/workflows")
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(component: "ci.yml")
    try Data("old\n".utf8).write(to: file)
    try await git.invoke("add", ".")
    try await git.invoke(
      "-c", "user.name=Test", "-c", "user.email=test@example.org", "commit", "-qm", "Base")
    try await git.invoke("remote", "add", "origin", git.root.path)
    try await git.invoke("update-ref", "refs/remotes/origin/main", "HEAD")
    try Data("new\n".utf8).write(to: file)
    for index in 0..<24 {
      try Data().write(to: git.root.appending(component: "new-\(index).txt"))
    }
    try await git.invoke("add", "new-0.txt")
    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    await model.refreshGitState()
    let context = RepositoryContext(
      model: model, navigation: RepositoryNavigationState(), controller: nil)
    let changes = ChangesController(context)
    let sidebar = SidebarController(context, expansion: SidebarExpansionState())
    let panel = OutlineTestPanel(content: changes.view)
    let sourcePanel = OutlineTestPanel(content: sidebar.view)
    defer {
      panel.close()
      sourcePanel.close()
    }
    panel.layoutIfNeeded()
    sourcePanel.layoutIfNeeded()
    let outline = try #require(find(ActionOutline.self, in: changes.view))
    let source = try #require(find(ActionOutline.self, in: sidebar.view))
    @discardableResult
    func checkDisclosure(_ title: String, in view: NSOutlineView) throws -> Int {
      let field = try #require(
        find(NSTextField.self, in: view, matching: { $0.stringValue == title }))
      let index = view.row(for: field)
      let row = try #require(view.rowView(atRow: index, makeIfNecessary: false))
      let button = try #require(
        row.subviews.compactMap { $0 as? NSButton }.first {
          $0.identifier == NSOutlineView.disclosureButtonIdentifier
        })
      // The button can fill the entire row even if its image is off-center.
      let image = try #require(button.cell?.imageRect(forBounds: button.bounds))
      let center = button.convert(image, to: row).midY
      #expect(abs(center - row.bounds.midY) <= 0.5)
      #expect(abs(center - field.convert(field.bounds, to: row).midY) <= 0.5)
      return index
    }
    #expect(!outline.floatsGroupRows)
    #expect(!source.floatsGroupRows)
    try checkDisclosure("Modified", in: outline)
    let folderRow = try checkDisclosure(".github/workflows", in: outline)
    let originRow = try checkDisclosure("origin", in: source)
    let origin = try #require(source.item(atRow: originRow))
    source.expandItem(origin)
    #expect(source.isItemExpanded(origin))
    try checkDisclosure("origin", in: source)

    let plus = try #require(symbol("plus.circle.fill")?.tiffRepresentation)
    for name in ["new-0.txt", "new-1.txt"] {
      let field = try #require(
        find(NSTextField.self, in: outline, matching: { $0.stringValue == name }))
      let cell = try #require(
        outline.view(atColumn: 0, row: outline.row(for: field), makeIfNecessary: false))
      let icon = try #require(find(NSImageView.self, in: cell))
      #expect(icon.contentTintColor == .systemGreen)
      let showsPlus = icon.image?.tiffRepresentation == plus
      #expect(showsPlus, "Expected a plus for \(name)")
    }

    let before = outline.numberOfRows
    let folderItem = try #require(outline.item(atRow: folderRow))
    outline.collapseItem(folderItem)
    #expect(outline.numberOfRows == before - 1)
    try checkDisclosure(".github/workflows", in: outline)
    let header = try checkDisclosure("Untracked", in: outline)
    outline.scrollRowToVisible(outline.numberOfRows - 1)
    panel.layoutIfNeeded()
    #expect(outline.visibleRect.minY > outline.rect(ofRow: header).maxY)
    #expect(outline.rowView(atRow: header, makeIfNecessary: false)?.isFloating != true)
  }

  @Test func selectingCommitIDSurvivesLateTagInformation() async throws {
    _ = NSApplication.shared
    let gate = AsyncStream<Void>.makeStream()
    defer { gate.continuation.finish() }
    let git = IsolatedGit(describeGate: gate.stream)
    try FileManager.default.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    try await git.invoke(
      "-c", "user.name=Test", "-c", "user.email=test@example.org",
      "commit", "--allow-empty", "-qm", "Base")
    try await git.invoke("tag", "0.0.28")
    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    await model.refreshGitState()
    let head = try #require(model.status?.headOID)
    let context = RepositoryContext(
      model: model, navigation: RepositoryNavigationState(), controller: nil)
    let controller = CommitController(context, oid: head)
    let panel = OutlineTestPanel(content: controller.view)
    defer { panel.close() }
    func field(_ text: String) -> NSTextField? {
      find(NSTextField.self, in: controller.view, matching: { $0.stringValue == text })
    }
    try await eventually { field(head.shortened) != nil }
    panel.layoutIfNeeded()
    let hash = try #require(field(head.shortened))
    #expect(hash.isSelectable && !hash.isEditable)
    #expect(hash.toolTip == head.rawValue)
    #expect(field("0.0.28") == nil)
    hash.selectText(nil)
    let editor = try #require(hash.currentEditor() as? NSTextView)
    let range = NSRange(location: 1, length: 4)
    editor.setSelectedRange(range)

    gate.continuation.finish()
    try await eventually { field("0.0.28") != nil }
    panel.layoutIfNeeded()
    #expect(field(head.shortened) === hash)
    #expect(hash.currentEditor() === editor)
    #expect(editor.selectedRange() == range)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    #expect(editor.writeSelection(to: pasteboard, types: editor.writablePasteboardTypes))
    #expect(pasteboard.string(forType: .string) == String(head.shortened.dropFirst().prefix(4)))
  }

  @Test func stageOneLineAndNavigateBetweenChangesAndHistory() async throws {
    _ = NSApplication.shared
    let git = IsolatedGit()
    try FileManager.default.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    let path = "two lines.txt"
    let file = git.root.appending(component: path)
    try "base\n".write(to: file, atomically: true, encoding: .utf8)
    try await git.invoke("add", "--", path)
    try await git.invoke(
      "-c", "user.name=Test", "-c", "user.email=test@example.org", "commit", "-qm", "Base")
    try "base\nfirst\nlast\n".write(to: file, atomically: true, encoding: .utf8)
    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    await model.refreshGitState()
    let head = try #require(model.status?.headOID)
    let navigation = RepositoryNavigationState()
    let context = RepositoryContext(model: model, navigation: navigation, controller: nil)
    let workspace = WorkspaceController(context: context, expansion: SidebarExpansionState())
    let window = NSWindow(contentViewController: workspace)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    workspace.applyWidths(.init(sidebar: 262, content: 430), collapsed: false)
    workspace.start()
    workspace.view.layoutSubtreeIfNeeded()
    #expect(abs(workspace.columnWidths.sidebar - 262) <= 1)
    #expect(abs(workspace.columnWidths.content - 430) <= 1)

    let content = workspace.splitViewItems[1].viewController
    let detail = workspace.splitViewItems[2].viewController
    #expect(content.children.first is ChangesController)
    let outline = try #require(find(ActionOutline.self, in: content.view))
    let working = FileSelection(path: path, area: .unstaged)
    navigation.fileSelections = [working]
    try await eventually {
      workspace.view.layoutSubtreeIfNeeded()
      return self.find(HunkView.self, in: detail.view) != nil && outline.selectedRow >= 0
    }
    let hunk = try #require(find(HunkView.self, in: detail.view))
    #expect(hunk.acceptsFirstResponder)
    hunk.onSelect?(1, [])
    #expect(hunk.selected == [1])
    hunk.onApply?()
    try await eventually { !model.isRefreshing && model.status?.stagedEntries.count == 1 }
    let staged = try await git.invoke("show", ":\(path)")
    #expect(staged == "base\nfirst\n")
    #expect(try String(contentsOf: file, encoding: .utf8) == "base\nfirst\nlast\n")
    #expect(navigation.fileSelections == [working])

    navigation.commitDraft = "Preserve this draft"
    navigation.select(.history)
    navigation.selectedCommitID = head.rawValue
    try await eventually {
      content.children.first is HistoryController
        && (detail.children.first as? CommitController)?.oid == head
        && self.find(ActionTable.self, in: content.view)?.selectedRow == 0
    }
    let search = try #require(find(SearchField.self, in: content.view))
    search.stringValue = "nonexistent subject"
    search.submitted?()
    try await eventually {
      self.find(
        NSTextField.self, in: content.view, matching: { $0.stringValue == "No matching commits." })?
        .isHidden == false
        && detail.children.isEmpty && navigation.selectedCommitIDs.isEmpty
    }
    navigation.revealInHistory(head)
    try await eventually {
      search.stringValue.isEmpty && self.find(ActionTable.self, in: content.view)?.selectedRow == 0
        && (detail.children.first as? CommitController)?.oid == head
    }
    navigation.select(.changes)
    try await eventually {
      content.children.first is ChangesController
        && detail.children.first is ChangeDetailController
        && self.find(TextPane.self, in: content.view)?.text == "Preserve this draft"
    }
    let index = FileSelection(path: path, area: .staged)
    navigation.fileSelections = [index]
    try await eventually {
      workspace.view.layoutSubtreeIfNeeded()
      return self.find(HunkView.self, in: detail.view) != nil
        && self.find(ActionOutline.self, in: content.view)?.selectedRow == 1
    }
    find(ActionOutline.self, in: content.view)?.onReturn?()
    try await eventually {
      !model.isRefreshing && model.status?.stagedEntries.isEmpty == true
        && navigation.fileSelections.isEmpty
    }
    let unstaged = try await git.invoke("show", ":\(path)")
    #expect(unstaged == "base\n")
    #expect(try String(contentsOf: file, encoding: .utf8) == "base\nfirst\nlast\n")
    #expect(model.lastErrorMessage == nil)
  }

  @Test func activatingALinkedBranchKeepsThePreviousWorkspaceLocation() async throws {
    _ = NSApplication.shared
    let git = IsolatedGit()
    try FileManager.default.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    try await git.invoke(
      "-c", "user.name=Test", "-c", "user.email=test@example.org",
      "commit", "--allow-empty", "-qm", "Base")
    try await git.invoke("worktree", "add", "-qb", "linked", "second")
    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    await model.refreshGitState()
    let navigation = RepositoryNavigationState()
    navigation.commitDraft = "Draft in the main worktree"
    let context = RepositoryContext(model: model, navigation: navigation, controller: nil)
    let sidebar = SidebarController(context, expansion: SidebarExpansionState())
    let panel = OutlineTestPanel(content: sidebar.view)
    defer { panel.close() }
    panel.layoutIfNeeded()
    let outline = try #require(find(ActionOutline.self, in: sidebar.view))
    let row = try #require(
      (0..<outline.numberOfRows).first {
        (outline.item(atRow: $0) as? OutlineNode<SidebarEntry>)?.value.item == .branch("linked")
      })
    let previous = navigation.location
    #expect(navigation.sidebarSelection == .changes)
    try panel.click(outline, row: row, count: 1)
    #expect(navigation.sidebarSelection == .branch("linked"))
    try panel.click(outline, row: row, count: 2)
    #expect(navigation.location == previous)
    #expect(navigation.commitDraft == "Draft in the main worktree")
    #expect(try await git.invoke("branch", "--show-current") == "main\n")
  }

  @Test func doubleClickMovesOnlyTheSelectedSideOfTheIndex() async throws {
    _ = NSApplication.shared
    let git = IsolatedGit()
    try FileManager.default.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    let paths = ["a", "b", "partial", "unselected"]
    func write(_ text: String, to path: String) throws {
      try Data(text.utf8).write(to: git.root.appending(component: path))
    }
    for path in paths { try write("base", to: path) }
    try await git.invoke("add", ".")
    try await git.invoke(
      "-c", "user.name=Test", "-c", "user.email=test@example.org", "commit", "-qm", "Base")
    try write("staged", to: "partial")
    try await git.invoke("add", "--", "partial")
    for path in paths { try write("working", to: path) }
    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    await model.refreshGitState()
    let navigation = RepositoryNavigationState()
    let context = RepositoryContext(model: model, navigation: navigation, controller: nil)
    let changes = ChangesController(context)
    let panel = OutlineTestPanel(content: changes.view)
    defer { panel.close() }
    let outline = try #require(find(ActionOutline.self, in: changes.view))
    navigation.fileSelections = [
      .init(path: "partial", area: .staged),
      .init(path: "a", area: .unstaged), .init(path: "b", area: .unstaged),
    ]
    try await eventually {
      panel.layoutIfNeeded()
      return outline.selectedRowIndexes.count == 3
    }
    // The final selected row belongs to Modified. A first click may
    // collapse the selection before the second activates that row.
    let row = try #require(outline.selectedRowIndexes.last)
    try panel.click(outline, row: row, count: 1)
    try panel.click(outline, row: row, count: 2)
    try await eventually { !model.isRefreshing && model.status?.stagedEntries.count == 3 }
    #expect(try await git.invoke("show", ":a") == "working")
    #expect(try await git.invoke("show", ":b") == "working")
    #expect(try await git.invoke("show", ":partial") == "staged")
    #expect(try await git.invoke("show", ":unselected") == "base")
    #expect(model.status?.unstagedEntries.map(\.path) == ["partial", "unselected"])
  }

  @Test func unstagingARenameRestoresBothIndexPathsAndKeepsTheWorktree() async throws {
    let git = IsolatedGit()
    try FileManager.default.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    let old = "before file"
    let new = "after file"
    let other = "other"
    func write(_ path: String, _ content: String) throws {
      try Data(content.utf8).write(to: git.root.appending(component: path))
    }
    try write(old, "base\n")
    try write(other, "keep\n")
    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    await model.stage(paths: [old, other])
    await model.unstage(paths: [old])
    #expect(model.status?.stagedEntries.map(\.path) == [other])
    #expect(model.status?.untrackedEntries.map(\.path) == [old])
    try await git.invoke("add", "--", old)
    try await git.invoke(
      "-c", "user.name=Test", "-c", "user.email=test@example.org", "commit", "-qm", "Base")
    try await git.invoke("mv", "--", old, new)
    try write(new, "edited after rename\n")
    try write(other, "independent staged change\n")
    try await git.invoke("add", "--", other)
    await model.refreshGitState()
    let selection = FileSelection(path: new, area: .staged)
    let diff = try #require(try await model.diff(for: selection).first)
    #expect(diff.kind == .renamed)
    #expect(diff.oldPath == old)
    #expect(diff.path == new)
    let context = RepositoryContext(
      model: model, navigation: RepositoryNavigationState(), controller: nil)
    context.move([selection])
    try await eventually {
      !model.isRefreshing && model.status?.stagedEntries.map(\.path) == [other]
    }
    #expect(model.status?.unstagedEntries.map(\.path) == [old])
    #expect(model.status?.untrackedEntries.map(\.path) == [new])
    #expect(try await git.invoke("show", ":\(old)") == "base\n")
    #expect(try await git.invoke("show", ":\(other)") == "independent staged change\n")
    #expect(
      try String(contentsOf: git.root.appending(component: new), encoding: .utf8)
        == "edited after rename\n")
  }

  @Test(arguments: [7, 12])
  func resolvingOneConflictNeedsExplicitStaging(markerSize: Int) async throws {
    _ = NSApplication.shared
    let git = IsolatedGit()
    try FileManager.default.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    try await git.invoke("config", "user.name", "Test")
    try await git.invoke("config", "user.email", "test@example.org")
    try await git.invoke("config", "merge.conflictStyle", "diff3")
    let path = "colors.txt"
    if markerSize != 7 {
      try "\(path) conflict-marker-size=\(markerSize)\n".write(
        to: git.root.appending(component: ".gitattributes"), atomically: true, encoding: .utf8)
      try await git.invoke("add", ".gitattributes")
    }
    let file = git.root.appending(component: path)
    func commit(_ color: String) async throws {
      try "header\n\(color)\nfooter\n".write(to: file, atomically: true, encoding: .utf8)
      try await git.invoke("add", "--", path)
      try await git.invoke("commit", "-qm", color)
    }
    try await commit("aqua")
    try await git.invoke("switch", "-qc", "alternate")
    try await commit("indigo")
    try await git.invoke("switch", "-q", "main")
    try await commit("blue")
    let merge = try await git.run(
      Command(
        executable: git.executable, arguments: ["merge", "--no-edit", "alternate"],
        workingDirectory: git.root))
    try #require(merge.exitCode == 1)

    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    await model.refreshGitState()
    // The file-list shortcut goes through stage() too. A plain git add
    // would mark a file with unresolved diff3 markers as resolved.
    await model.stage(paths: [path])
    #expect(model.status?.conflictedEntries.map(\.path) == [path])
    #expect(model.lastErrorMessage != nil)
    model.clearError()
    let navigation = RepositoryNavigationState()
    let context = RepositoryContext(model: model, navigation: navigation, controller: nil)
    navigation.fileSelections = [.init(path: path, area: .conflicted)]
    let workspace = WorkspaceController(context: context, expansion: SidebarExpansionState())
    let window = NSWindow(contentViewController: workspace)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    workspace.start()
    func button(_ title: String) -> ActionButton? {
      find(ActionButton.self, in: workspace.view, matching: { $0.title == title })
    }
    try await eventually { button("Use Incoming")?.isEnabled == true }
    #expect(button("Continue")?.isEnabled == false)
    #expect(button("Mark Resolved") == nil)
    button("Use Incoming")?.performClick(nil)
    try await eventually { button("Mark Resolved")?.isEnabled == true && !model.isRefreshing }
    #expect(try String(contentsOf: file, encoding: .utf8) == "header\nindigo\nfooter\n")
    #expect(model.status?.conflictedEntries.map(\.path) == [path])
    #expect(button("Continue")?.isEnabled == false)
    button("Mark Resolved")?.performClick(nil)
    try await eventually { button("Continue")?.isEnabled == true && !model.isRefreshing }
    #expect(model.status?.conflictedEntries.isEmpty == true)
    #expect(navigation.fileSelections.isEmpty)
    let contents = try await git.invoke("show", ":\(path)")
    #expect(contents == "header\nindigo\nfooter\n")
  }

  @Test(arguments: [false, true])
  func wholeFileConflictsOfferBothSides(incomingDeletes: Bool) async throws {
    _ = NSApplication.shared
    let git = IsolatedGit()
    let manager = FileManager.default
    try manager.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    try await git.invoke("config", "user.name", "Test")
    try await git.invoke("config", "user.email", "test@example.org")
    let path = "one file.data"
    let file = git.root.appending(component: path)
    func commit(_ value: String) async throws {
      let prefix = incomingDeletes ? "" : "\0"
      try Data((prefix + value).utf8).write(to: file)
      try await git.invoke("add", "--", path)
      try await git.invoke("commit", "-qm", value)
    }
    try await commit("base")
    try await git.invoke("switch", "-qc", "alternate")
    if incomingDeletes {
      try await git.invoke("rm", "--", path)
      try await git.invoke("commit", "-qm", "delete")
    } else {
      try await commit("incoming")
    }
    try await git.invoke("switch", "-q", "main")
    try await commit("current")
    let merge = try await git.run(
      Command(
        executable: git.executable, arguments: ["merge", "--no-edit", "alternate"],
        workingDirectory: git.root))
    try #require(merge.exitCode == 1)
    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    await model.refreshGitState()
    let entry = try #require(model.status?.conflictedEntries.first)
    #expect(entry.conflict == (incomingDeletes ? .deletedByThem : .bothModified))
    let navigation = RepositoryNavigationState()
    let context = RepositoryContext(model: model, navigation: navigation, controller: nil)
    navigation.fileSelections = [.init(path: path, area: .conflicted)]
    let workspace = WorkspaceController(context: context, expansion: SidebarExpansionState())
    let window = NSWindow(contentViewController: workspace)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    workspace.start()
    func button(_ title: String) -> ActionButton? {
      find(ActionButton.self, in: workspace.view, matching: { $0.title == title })
    }
    let incoming = incomingDeletes ? "Accept Incoming Deletion…" : "Use Incoming…"
    try await eventually { button(incoming)?.isEnabled == true }
    #expect(button(incoming)?.hasDestructiveAction == incomingDeletes)
    #expect(button("Use Current…")?.isEnabled == true)
    #expect(button("Mark Resolved")?.isEnabled == true)
    #expect(button("Continue")?.isEnabled == false)
    #expect(
      find(NSTextField.self, in: workspace.view, matching: { $0.stringValue == "No Changes" })
        == nil)
    await model.resolveConflict(entry, using: .theirs)
    try await eventually { button("Continue")?.isEnabled == true }
    #expect(model.lastErrorMessage == nil)
    #expect(try await git.invoke("ls-files", "-u").isEmpty)
    if incomingDeletes {
      #expect(!manager.fileExists(atPath: file.path))
      #expect(try await git.invoke("ls-files", "--", path).isEmpty)
    } else {
      #expect(try Data(contentsOf: file) == Data("\0incoming".utf8))
      #expect(try await git.invoke("show", ":\(path)") == "\0incoming")
    }
  }

  @Test func resolvingASymlinkCannotEditItsDestination() async throws {
    let git = IsolatedGit()
    let manager = FileManager.default
    try manager.createDirectory(at: git.root, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: git.root) }
    try await git.invoke("init", "-q", "--initial-branch=main")
    let text = "<<<<<<< HEAD\none\n=======\ntwo\n>>>>>>> alternate\n"
    let destination = git.root.appending(component: "destination")
    try Data(text.utf8).write(to: destination)
    let link = "link"
    try manager.createSymbolicLink(
      at: git.root.appending(component: link), withDestinationURL: destination)
    let model = RepositoryModel(
      repository: Repository(rootURL: git.root),
      gitClient: SystemGitClient(repositoryRoot: git.root, git: git.executable, runner: git))
    let block = try #require(ConflictDocument(text: text).blocks.first)
    #expect(await model.resolveConflictBlock(block, in: link, using: .ours) == false)
    #expect(model.lastErrorMessage != nil)
    #expect(try String(contentsOf: destination, encoding: .utf8) == text)
  }

  private func find<T: NSView>(
    _ type: T.Type, in view: NSView, matching: (T) -> Bool = { _ in true }
  ) -> T? {
    if let match = view as? T, matching(match) { return match }
    for child in view.subviews {
      if let match = find(type, in: child, matching: matching) { return match }
    }
    return nil
  }

  private func eventually(
    sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !condition() && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(condition(), sourceLocation: sourceLocation)
  }
}

private struct IsolatedGit: CommandRunning {
  let root = FileManager.default.temporaryDirectory.appending(component: "SpoonUI-\(UUID())")
  let executable = URL(filePath: "/usr/bin/git")
  private let runner = SubprocessCommandRunner()
  var describeGate: AsyncStream<Void>?

  @discardableResult
  func invoke(_ arguments: String...) async throws -> String {
    let command = Command(executable: executable, arguments: arguments, workingDirectory: root)
    return try await run(command).checkSuccess(of: command).standardOutputText
  }

  private func isolated(_ command: Command) -> Command {
    var command = command
    command.inheritsEnvironment = false
    command.environment["HOME"] = root.path(percentEncoded: false)
    command.environment["PATH"] = "/usr/bin:/bin"
    command.environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
    command.environment["GIT_CONFIG_SYSTEM"] = "/dev/null"
    command.environment["GIT_TERMINAL_PROMPT"] = "0"
    return command
  }

  func run(_ command: Command) async throws -> CommandResult {
    if let describeGate, command.arguments.contains("describe"),
      command.arguments.contains("--long")
    {
      for await _ in describeGate { break }
    }
    return try await runner.run(isolated(command))
  }

  func events(_ command: Command) -> AsyncThrowingStream<CommandEvent, any Error> {
    runner.events(isolated(command))
  }
}
