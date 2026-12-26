import AppKit
import Defaults
import SpoonCore

enum RepositoryCreation {
  static func suggestedName(_ url: String) -> String {
    let tail =
      url.trimmed.split(whereSeparator: { $0 == "/" || $0 == ":" }).last.map(String.init) ?? ""
    return tail.hasSuffix(".git") ? String(tail.dropLast(4)) : tail
  }

  static func destination(parent: String, name: String) -> URL? {
    guard !parent.trimmed.isEmpty, !name.trimmed.isEmpty, name != ".", name != "..",
      !name.contains("/")
    else {
      return nil
    }
    let path = (parent as NSString).expandingTildeInPath
    return URL(filePath: path, directoryHint: .isDirectory).appending(
      component: name, directoryHint: .isDirectory)
  }

  /// The last used folder while it still exists, otherwise `~/Developer` or
  /// `~/Documents`.
  static func defaultLocation(lastUsed: String?) -> String {
    var isDirectory: ObjCBool = false
    if let lastUsed,
      unsafe FileManager.default.fileExists(atPath: lastUsed, isDirectory: &isDirectory),
      isDirectory.boolValue
    {
      return lastUsed
    }
    let home = FileManager.default.homeDirectoryForCurrentUser
    let developer = home.appending(path: "Developer")
    let location =
      FileManager.default.fileExists(atPath: developer.path)
      ? developer : home.appending(path: "Documents")
    return location.path(percentEncoded: false)
  }

  @MainActor
  static func validateDestination(parent: InputField, name: InputField) -> Bool {
    name.validationError = nil
    guard !parent.value.isEmpty, !name.value.isEmpty else { return false }
    guard let url = destination(parent: parent.value, name: name.value) else {
      name.validationError = "Enter a single folder name without slashes, other than . or .."
      return false
    }
    guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
      name.validationError = "A file or folder with this name already exists at this location."
      return false
    }
    return true
  }

  @MainActor
  static func show(
    clone: Bool, app: AppModel, on window: NSWindow?, opened: @escaping (Repository) -> Void
  ) {
    let action = clone ? "Clone" : "Create"
    let form = FormSheet("\(action) Repository", action: action)
    let remote = clone ? form.input("URL", prompt: "https://github.com/owner/repo.git") : nil
    let location = defaultLocation(lastUsed: clone ? Defaults[.lastCloneLocation] : nil)
    let parent = form.folder(value: location)
    let name = form.input("Folder name")
    let branch = form.input(
      clone ? "Branch" : "Initial branch", value: clone ? "" : "main", prompt: "Default branch")
    var edited = false
    name.onChange = { [weak form] in
      edited = true
      form?.refreshForm()
    }
    remote?.onChange = { [weak remote, weak form] in
      if !edited { name.stringValue = suggestedName(remote?.value ?? "") }
      form?.refreshForm()
    }

    let partial = clone ? form.toggle("Partial clone (download file contents as needed)") : nil
    let shallow = clone ? form.toggle("Shallow clone") : nil
    let depth = clone ? form.input("Depth", value: "1") : nil
    let single = clone ? form.toggle("Single branch only") : nil
    let recurse = clone ? form.toggle("Initialize and update submodules") : nil
    form.changed = { depth?.isEnabled = shallow?.checked == true }
    form.show(on: window) {
      let available = validateDestination(parent: parent, name: name)
      if let remote {
        remote.validationError =
          remote.value.hasPrefix("-") ? "The URL can’t start with a dash." : nil
        let validDepth =
          shallow?.checked != true || (1...10_000).contains(Int(depth?.value ?? "") ?? 0)
        depth?.validationError = validDepth ? nil : "Enter a depth between 1 and 10,000."
        return available && !remote.value.isEmpty && remote.validationError == nil && validDepth
      }
      return branch.validateReference(.branch) && available
    } submit: { sheet in
      guard let destination = destination(parent: parent.value, name: name.value) else { return }
      let url = remote?.value
      let branchName = branch.value
      let options = CloneOptions(
        filterBlobNone: partial?.checked == true,
        depth: shallow?.checked == true ? Int(depth?.value ?? "") : nil,
        singleBranch: single?.checked == true, branch: branchName,
        recurseSubmodules: recurse?.checked == true)
      sheet.report(clone ? "Starting clone…" : "Creating repository…", busy: true)
      sheet.operation = Task { [weak sheet] in
        do {
          let repo: Repository
          if let url {
            repo = try await app.cloneRepository(from: url, to: destination, options: options) {
              [weak sheet] line in
              Task { @MainActor in sheet?.report(line, busy: true) }
            }
            Defaults[.lastCloneLocation] = destination.deletingLastPathComponent().path
          } else {
            repo = try await app.createRepository(at: destination, initialBranch: branchName)
          }
          guard !Task.isCancelled else { return }
          sheet?.finish()
          opened(repo)
        } catch {
          guard !Task.isCancelled else { return }
          // Git may have created the destination. Never remove a folder we
          // cannot prove is ours (for example, after a concurrent creation).
          sheet?.report(error.localizedDescription, error: true)
        }
      }
    }
  }
}
