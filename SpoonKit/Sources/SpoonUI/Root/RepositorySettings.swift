import AppKit
import SpoonCore

extension RepositoryContext {
  func repositorySettings() {
    let form = FormSheet(
      "Settings for \(model.repository.name)",
      detail:
        "Changes are saved in this repository’s .git/config. Empty fields use the inherited setting.",
      action: "Save", width: 550)
    var settings: RepositorySettings?
    form.load("Reading settings…") { [model] in
      try await model.repositoryConfig()
    } display: { [model] sheet, config in
      let editor = RepositorySettings(config, form: sheet, model: model)
      sheet.add(VerticalScroll(editor.stack, inset: 8).sized(height: 410))
      settings = editor
    }
    form.show(on: window) { [self] in
      settings?.changes.isEmpty == false && !busy
    } submit: { [model] sheet in
      guard let edits = settings?.changes else { return }
      sheet.finish()
      Task { await model.saveRepositoryConfig(edits) }
    }
  }
}

/// Track local edits independently from the inherited placeholders. Preserve
/// values set outside Spoon, including non-standard boolean spellings.
@MainActor
final class RepositorySettings {
  let stack = column(spacing: 10)
  private let config: RepositoryConfig
  private var draft: [RepositorySetting: String] = [:]
  private weak var form: FormSheet?

  init(_ config: RepositoryConfig, form: FormSheet, model: RepositoryModel) {
    self.config = config
    self.form = form
    for key in RepositorySetting.allCases { draft[key] = config.localValue(key) }
    stack.addArrangedSubview(label("Identity", .headline))
    input(.userName, "Name")
    input(.userEmail, "Email")
    section("Pull and Push")
    choice(
      .pullRebase, "Pull strategy",
      [("false", "Merge"), ("true", "Rebase"), ("merges", "Rebase, keeping merges")])
    choice(
      .pullFastForward, "Fast-forward",
      [("only", "Only fast-forward"), ("true", "When possible"), ("false", "Never")])
    choice(.fetchPrune, "Prune deleted remote branches on fetch")
    choice(.pushAutoSetupRemote, "Set an upstream on first push")
    section("Signing")
    choice(.commitSign, "Sign commits")
    choice(.tagSign, "Sign annotated tags")
    choice(.signingFormat, "Format", [("openpgp", "GPG"), ("ssh", "SSH"), ("x509", "X.509")])
    input(.signingKey, "Signing key", prompt: "Key ID or path to an SSH public key")
    section("Conflicts")
    choice(.rerereEnabled, "Remember resolutions (rerere)")
    choice(.rerereAutoUpdate, "Stage files resolved from a recording")
    let forget = ActionButton("Forget All Recorded Resolutions…", enabled: !model.isBusy) {
      [weak form] in
      form?.confirm(
        "Forget every recorded conflict resolution?",
        "You will need to resolve these conflicts by hand if they occur again.",
        action: "Forget All"
      ) {
        Task { await model.forgetAllRecordedResolutions() }
      }
    }
    stack.addArrangedSubview(row([spacer(), forget]))
    section("Blame")
    input(
      .blameIgnoreRevsFile, "Ignore commits listed in",
      prompt: BlameOptions.conventionalIgnoreRevsFile)
  }

  var changes: [RepositorySetting: String?] {
    var edits: [RepositorySetting: String?] = [:]
    for key in RepositorySetting.allCases {
      let previous = config.localValue(key)
      guard previous != draft[key] else { continue }
      let edited = draft[key]?.nonEmpty
      if edited != previous { edits[key] = .some(edited) }
    }
    return edits
  }

  private func section(_ name: String) {
    stack.addArrangedSubview(divider())
    stack.addArrangedSubview(label(name, .headline))
  }

  private func line(_ title: String, _ view: NSView) {
    let name = label(title, wrap: true).sized(width: 192)
    name.alignment = .right
    stack.addArrangedSubview(row([name, view]))
  }

  private func input(_ key: RepositorySetting, _ title: String, prompt: String? = nil) {
    let inherited = config.inheritedValue(key).map { "\($0.value) (\($0.scope))" }
    let field = InputField(title, value: draft[key] ?? "", prompt: inherited ?? prompt ?? "Not set")
    field.onChange = { [weak self, weak field] in
      self?.draft[key] = field?.stringValue
      self?.form?.refreshForm()
    }
    line(title, field)
  }

  private func choice(
    _ key: RepositorySetting, _ title: String,
    _ options: [(String, String)] = [("true", "On"), ("false", "Off")]
  ) {
    func normalize(_ value: String) -> String {
      switch value.lowercased() {
      case "yes", "on", "1": "true"
      case "no", "off", "0": "false"
      default: value.lowercased()
      }
    }
    let inherited = config.inheritedValue(key).map { entry in
      let title = options.first { $0.0 == normalize(entry.value) }?.1 ?? entry.value
      return "Default (\(title), from \(entry.scope))"
    }
    var items: [(String?, String)] = [(nil, inherited ?? "Default")] + options.map { ($0.0, $0.1) }
    if let value = draft[key], !items.contains(where: { $0.0 == normalize(value) }) {
      items.append((value, value))
    }
    let selected = items.firstIndex { $0.0 == draft[key].map(normalize) || $0.0 == draft[key] } ?? 0
    let field = Choice(title, items.map(\.1), selected: selected)
    field.changed = { [weak self, weak field] in
      guard let index = field?.indexOfSelectedItem, items.indices.contains(index) else { return }
      self?.draft[key] = items[index].0
      self?.form?.refreshForm()
    }
    line(title, field)
  }
}
