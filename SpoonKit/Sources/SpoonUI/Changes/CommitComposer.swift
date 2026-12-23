import AppKit
import SpoonCore

final class CommitComposer: RepositoryController {
  private let editor = TextPane("Commit message", editable: true, height: 100)
  private let hint = column(spacing: 4)
  private let authors = column(spacing: 4)
  private let commit = ActionButton("Commit")
  private let sign = check("Sign")
  private let signOff = check("Sign Off")
  private let amend = check("Amend")
  private var template: CommitTemplate?
  private var signing: CommitSigningConfiguration?
  private var recentAuthors: [CoAuthor] = []
  private var configTask: Task<Void, Never>?
  private lazy var generate = MenuButton("Generate", symbol: "sparkles") { [weak self] menu in
    for provider in AIProviderID.allCases {
      menu.command("Generate with \(provider.displayName)") { [weak self] in
        self?.generateMessage(provider)
      }
    }
  }

  isolated deinit { configTask?.cancel() }

  override func loadView() {
    let coauthors = MenuButton("Co-authors", symbol: "person.2") { [weak self] menu in
      self?.authorMenu(menu)
    }
    coauthors.toolTip = "Add Co-authored-by trailers to the next commit"
    editor.text = navigation.commitDraft
    editor.onChange = { [weak self] in self?.navigation.commitDraft = self?.editor.text ?? "" }
    amend.checked = navigation.amending
    amend.onPress = { [weak self] in self?.navigation.amending = self?.amend.checked == true }
    signOff.checked = model.commitSignsOff
    signOff.onPress = { [weak self] in self?.model.commitSignsOff = self?.signOff.checked == true }
    signOff.toolTip = "Add a Signed-off-by trailer. Remembered for this repository."
    sign.onPress = { [weak self] in self?.updateSigning() }
    commit.keyEquivalent = "\r"
    commit.keyEquivalentModifierMask = .command
    commit.toolTip = "Commit staged changes (⌘Return)"
    commit.onPress = { [weak self] in self?.performCommit() }
    generate.toolTip = "Generate a commit message from staged changes"
    for control in [amend, signOff, sign, coauthors, generate] as [NSControl] {
      control.controlSize = .small
    }
    let actions = WrappingLayout(
      [
        WrappingLayout([amend, signOff, sign, coauthors]),
        WrappingLayout([generate, commit]),
      ], alignsLastGroup: true)
    let title = label("Commit message", .subheadline, color: .secondaryLabelColor)
    view = column([title, editor, hint, authors, actions], spacing: 6).inset(12)
    trackUI { [weak self] in
      guard let self else { return }
      _ = self.model.configGeneration
      self.loadConfiguration()
    }
    trackUI { [weak self] in self?.refresh() }
    trackUI { [weak self] in self?.showAuthors() }
    Task { [weak self, model] in
      let authors = await model.recentAuthors()
      self?.recentAuthors = authors
    }
  }

  private func loadConfiguration() {
    configTask?.cancel()
    configTask = Task { [weak self, model] in
      let signing = await model.commitSigningConfiguration()
      let template = await model.commitTemplate()
      guard !Task.isCancelled, let self else { return }
      self.signing = signing
      self.sign.checked = signing?.signsByDefault ?? false
      updateSigning()
      if !navigation.amending
        && (navigation.commitDraft.isEmpty || navigation.commitDraft == self.template?.body)
      {
        navigation.commitDraft = template?.body ?? ""
      }
      self.template = template
      refresh()
    }
  }

  private func updateSigning() {
    sign.isEnabled = signing?.canSign != false || sign.checked
    let format = signing?.format.displayName ?? "configured"
    sign.toolTip =
      sign.isEnabled
      ? "Sign with your \(format) key \(signing?.key ?? "")"
      : "Set user.signingKey to sign with \(format)"
  }

  private var unchangedTemplate: Bool {
    guard let body = template?.body.nonEmpty else { return false }
    return navigation.commitDraft.trimmed == body
  }

  private func refresh() {
    let staged = model.status?.stagedEntries.isEmpty == false
    let conflicts = model.status?.conflictedEntries.isEmpty == false
    let generating = model.aiActivity != nil
    let draft = navigation.commitDraft
    editor.text = draft
    amend.checked = navigation.amending
    signOff.checked = model.commitSignsOff
    commit.isEnabled =
      !context.busy && !generating && !conflicts && !unchangedTemplate
      && !draft.trimmed.isEmpty && (staged || navigation.amending)
    generate.isEnabled = staged && !context.busy && !generating
    generate.item(at: 0)?.title = generating ? "Generating…" : "Generate"
    hint.isHidden = template == nil
    if let template {
      var lines = Array(template.comments.prefix(2))
      if unchangedTemplate { lines.insert("Fill in the template before committing.", at: 0) }
      let text = note(lines.joined(separator: "\n")).flexible()
      text.maximumNumberOfLines = 2
      let restore = ActionButton("Use Template") { [navigation] in
        navigation.commitDraft = template.body
      }
      restore.controlSize = .small
      restore.isHidden = template.body.isEmpty || draft == template.body
      hint.replace(with: [row([text, restore])])
      hint.toolTip = ([template.path] + template.comments).joined(separator: "\n")
    }
  }

  private func performCommit() {
    guard commit.isEnabled else { return }
    let defaultSign = signing?.signsByDefault ?? false
    let options = CommitOptions(
      amend: navigation.amending, signOff: model.commitSignsOff,
      signing: sign.checked == defaultSign ? .configured : sign.checked ? .sign : .doNotSign)
    let message = navigation.commitDraft
    let replacement = template?.body ?? ""
    Task { [weak self, navigation, model] in
      guard await model.commit(message: message, options: options) else { return }
      if navigation.commitDraft == message { navigation.commitDraft = replacement }
      navigation.amending = false
      self?.sign.checked = defaultSign
      self?.updateSigning()
    }
  }

  private func generateMessage(_ provider: AIProviderID) {
    let draft = navigation.commitDraft
    Task { [model, navigation, context] in
      guard let message = await model.generateCommitMessage(with: provider) else { return }
      if navigation.commitDraft == draft {
        navigation.commitDraft = message
      } else {
        context.window?.confirm(
          "Replace your edited message?", "The draft changed during generation.",
          action: "Use Generated Message"
        ) { navigation.commitDraft = message }
      }
    }
  }

  private func authorMenu(_ menu: NSMenu) {
    let remembered = model.rememberedCoAuthors
    func add(_ author: CoAuthor, to options: NSMenu) {
      let selected = model.commitCoAuthors.contains { $0.id == author.id }
      options.command(author.identity, checked: selected) { [model] in
        model.commitCoAuthors.removeAll { $0.id == author.id }
        if !selected { model.commitCoAuthors.append(author) }
      }
    }
    for author in remembered { add(author, to: menu) }
    let suggestions = recentAuthors.filter { author in !remembered.contains { $0.id == author.id } }
    if !suggestions.isEmpty {
      menu.group("Recent Authors") { options in
        for author in suggestions.prefix(20) { add(author, to: options) }
      }
    }
    menu.command("Add Co-author…") { [weak self] in self?.addAuthor() }
    if !remembered.isEmpty {
      menu.group("Forget") { options in
        for author in remembered {
          options.command(author.identity) { [model] in model.forget(author) }
        }
      }
    }
  }

  private func addAuthor() {
    let sheet = FormSheet(
      "Add Co-author", detail: "Use the email associated with their GitHub account.", action: "Add")
    let name = sheet.input("Name", prompt: "Ada Lovelace")
    let email = sheet.input("Email", prompt: "ada@example.com")
    func author() -> CoAuthor? { CoAuthor(identity: "\(name.value) <\(email.value)>") }
    sheet.show(on: context.window) {
      author() != nil
    } submit: { [model] sheet in
      guard let coauthor = author() else { return }
      model.remember([coauthor])
      model.commitCoAuthors.removeAll { $0.id == coauthor.id }
      model.commitCoAuthors.append(coauthor)
      sheet.finish()
    }
  }

  private func showAuthors() {
    let credits = model.commitCoAuthors.map { author in
      let button = ActionButton(author.name, symbol: "xmark.circle") { [model] in
        model.commitCoAuthors.removeAll { $0.id == author.id }
      }
      button.controlSize = .small
      button.setAccessibilityLabel("Remove \(author.name)")
      return button.help(author.trailer)
    }
    authors.isHidden = credits.isEmpty
    authors.replace(with: credits.isEmpty ? [] : [WrappingLayout(credits)])
  }
}
