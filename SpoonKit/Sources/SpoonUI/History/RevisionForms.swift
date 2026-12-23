import AppKit
import SpoonCore

extension RepositoryContext {
  func tag(_ commit: Commit) {
    let form = FormSheet(
      "Tag \(commit.oid.shortened)", detail: commit.subject, action: "Create Tag")
    let name = form.input("Tag name", prompt: "v1.0.0")
    let message = form.input("Message", prompt: "Optional, creates an annotated tag")
    let sign = form.toggle("Sign tag")
    sign.isEnabled = false
    let push = form.toggle("Push to all remotes")
    push.isEnabled = !model.remotes.isEmpty
    var defaultSigning = false
    var canSign = true
    form.changed = {
      sign.isEnabled = sign.checked || canSign
      message.placeholderString =
        sign.checked ? "Defaults to the tag name" : "Optional, creates an annotated tag"
    }
    form.load("Checking signing settings…") { [model] in
      await model.commitSigningConfiguration()
    } display: { _, config in
      defaultSigning = config?.signsTagsByDefault ?? false
      canSign = config?.canSign ?? true
      sign.checked = defaultSigning
      if let config {
        sign.toolTip =
          config.canSign
          ? "Sign the tag with your \(config.format.displayName) key \(config.key ?? "")"
          : "Set user.signingKey to sign tags with \(config.format.displayName)."
      }
    }
    form.show(on: window) { [self] in
      !busy && name.validateReference(.tag, among: model.tags.lazy.map(\.name))
    } submit: { [model] sheet in
      let signing: TagSigning =
        sign.checked == defaultSigning ? .configured : (sign.checked ? .sign : .doNotSign)
      let tag = name.value
      let text = message.value.nonEmpty
      let publish = push.checked
      sheet.finish()
      Task {
        await model.createTag(
          name: tag, at: commit.oid, message: text, signing: signing, pushToRemotes: publish)
      }
    }
  }

  func fetchHistory() {
    let form = FormSheet(
      "Fetch More History",
      detail: "This shallow clone is missing commits older than its current boundary.",
      action: "Fetch")
    let kind = form.choice("Fetch", ["Older commits", "Commits since a date", "The full history"])
    let count = form.input("Commit count", value: "100")
    let date = NSDatePicker()
    date.datePickerStyle = .textFieldAndStepper
    date.datePickerElements = .yearMonthDay
    date.dateValue = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
    date.maxDate = .now
    date.setAccessibilityLabel("Since")
    form.line("Since", date)
    form.changed = {
      count.isEnabled = kind.indexOfSelectedItem == 0
      date.isEnabled = kind.indexOfSelectedItem == 1
    }
    form.show(on: window) {
      kind.indexOfSelectedItem != 0 || (Int(count.value) ?? 0) > 0
    } submit: { [model] sheet in
      let depth: HistoryDepth =
        switch kind.indexOfSelectedItem {
        case 0: .commits(Int(count.value) ?? 100)
        case 1: .since(date.dateValue)
        default: .full
        }
      sheet.finish()
      Task { await model.deepenHistory(depth) }
    }
  }

  func startBisect(good commit: Commit) {
    let form = FormSheet("Find the Commit That Introduced a Problem", action: "Start Bisect")
    let branch = model.currentBranch?.name ?? "HEAD"
    let head = model.status?.headOID.map { "\(branch) at \($0.shortened)" } ?? branch
    form.line("Bad", label(head))
    form.line("Good", label("\(commit.oid.shortened)  \(commit.subject)", wrap: true))
    form.add(note("Git checks out commits for you to test, halving the range with each mark."))
    if model.gitCapabilities.supportsBisectResetWhenFound {
      form.add(note("The original checkout is restored when the first bad commit is found."))
    }
    if model.status?.isClean == false { form.add(note("Commit or stash your changes first.")) }
    form.show(on: window) { [self] in
      canMutate && model.status?.isClean != false
    } submit: { [model] sheet in
      sheet.finish()
      Task { await model.startBisect(good: commit.oid) }
    }
  }

  func bisectRun() {
    let form = FormSheet(
      "Run Bisect Automatically",
      detail:
        "Git runs this command in the repository for each commit. Exit status 0 means good, 125 skips the commit, and any other status up to 127 means bad.",
      action: "Run", width: 520)
    let command = form.input(
      "Command", value: model.lastBisectRunCommand, prompt: "swift test --filter ParserTests")
    command.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    form.add(
      note(
        "The command runs in a login shell with your usual PATH. Local changes can prevent Git from checking out a commit."
      ))
    form.show(on: window) {
      !command.value.isEmpty
    } submit: { [model] sheet in
      let text = command.value
      sheet.finish()
      Task { await model.runBisect(command: text) }
    }
  }
}
