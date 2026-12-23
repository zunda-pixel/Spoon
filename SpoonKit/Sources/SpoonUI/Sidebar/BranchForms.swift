import AppKit
import SpoonCore

extension RepositoryContext {
  func availableBranchName(_ field: InputField) -> Bool {
    field.validateReference(.branch, among: model.branches.lazy.map(\.name))
  }

  func newBranch(from start: String?) {
    let form = FormSheet(
      start.map { "New Branch from “\($0)”" } ?? "New Branch", action: "Create and Switch")
    let name = form.input("Branch name")
    let checkout = form.toggle("Switch to new branch", true)
    form.changed = { [weak form] in
      form?.primary.title = checkout.checked ? "Create and Switch" : "Create"
    }
    form.show(on: window) { [self] in
      canMutate && availableBranchName(name)
    } submit: { [model] sheet in
      let branchName = name.value
      let shouldSwitch = checkout.checked
      sheet.finish()
      Task { await model.createBranch(name: branchName, from: start, switchToBranch: shouldSwitch) }
    }
  }

  func renameBranch(_ branch: Branch) {
    let form = FormSheet("Rename Branch “\(branch.name)”", action: "Rename")
    let name = form.input("Branch name", value: branch.name)
    let remote = model.existingRemoteUpstream(of: branch).map {
      form.toggle("Also rename remote branch “\($0)”")
    }
    if remote != nil {
      form.add(
        note(
          "Renaming both branches requires several Git operations. Some may succeed even if a later one fails."
        ))
    }
    form.show(on: window) { [self] in
      if name.value == branch.name {
        name.validationError = nil
        return false
      }
      return canMutate && availableBranchName(name)
    } submit: { [model] sheet in
      let newName = name.value
      let upstream = remote?.checked == true ? model.existingRemoteUpstream(of: branch) : nil
      sheet.finish()
      Task {
        await model.renameBranch(from: branch.name, to: newName, renameRemoteUpstream: upstream)
      }
    }
  }

  func renameRemoteBranch(_ selection: RemoteBranchSelection) {
    let form = FormSheet(
      "Rename Remote Branch “\(selection.fullName)”",
      detail:
        "The new branch is pushed before the old branch is deleted. If deletion fails, both branches will remain.",
      action: "Rename")
    let name = form.input("Branch name", value: selection.localName)
    let remote = selection.remote.name
    form.show(on: window) { [model] in
      let value = name.value
      return name.validateReference(.branch) && value != selection.localName
        && ReferenceName.available(
          "\(remote)/\(value)", among: (model.remoteBranchesByRemote[remote] ?? []).lazy.map(\.name)
        )
    } submit: { [model] sheet in
      let newName = name.value
      sheet.finish()
      Task {
        await model.renameRemoteBranch(remoteName: remote, from: selection.localName, to: newName)
      }
    }
  }

  func addRemote() {
    let form = FormSheet("Add Remote", action: "Add")
    let name = form.input("Name", value: model.remotes.isEmpty ? "origin" : "", prompt: "origin")
    let url = form.input("URL", prompt: "https://github.com/owner/repo.git")
    form.show(on: window) { [model] in
      name.validateReference(.remote) && !url.value.isEmpty && !url.value.hasPrefix("-")
        && !model.remotes.contains { $0.name == name.value }
    } submit: { [model] sheet in
      let remote = name.value
      let address = url.value
      sheet.finish()
      Task { await model.addRemote(name: remote, url: address) }
    }
  }

  func addSubmodule() {
    let form = FormSheet(
      "Add Submodule",
      detail: "The repository is cloned into the folder and staged as a submodule.", action: "Add")
    let url = form.input("URL", prompt: "https://github.com/owner/repo.git")
    let path = form.input("Folder", prompt: "Modules/Kit")
    var edited = false
    path.onChange = { [weak form] in
      edited = true
      form?.refreshForm()
    }
    url.onChange = { [weak form, weak url] in
      if !edited { path.stringValue = RepositoryCreation.suggestedName(url?.value ?? "") }
      form?.refreshForm()
    }
    form.show(on: window) { [model] in
      let folder = path.value
      return !url.value.isEmpty && !url.value.hasPrefix("-") && !folder.isEmpty
        && !folder.hasPrefix("/")
        && !folder.hasPrefix("-") && !folder.split(separator: "/").contains("..")
        && !model.submodules.contains { $0.path == folder }
    } submit: { [model] sheet in
      let folder = path.value
      let address = url.value
      sheet.finish()
      Task { await model.addSubmodule(url: address, path: folder) }
    }
  }

  func addWorktree(_ branch: Branch, remote: RemoteBranchSelection? = nil) {
    let root = model.repository.rootURL
    let form = FormSheet("Create Worktree for “\(branch.name)”", action: "Create and Switch")
    let local = remote.map { form.input("Local branch", value: $0.localName) }
    let parent = form.folder(value: root.deletingLastPathComponent().path(percentEncoded: false))
    let suffix = (remote?.localName ?? branch.name).replacingOccurrences(of: "/", with: "-")
    let folder = form.input("Folder name", value: "\(root.lastPathComponent)-\(suffix)")
    let path = label("", .caption1, color: .secondaryLabelColor)
    path.lineBreakMode = .byTruncatingMiddle
    form.add(path)
    let checkout = form.toggle("Switch to new worktree", true)
    func destination() -> URL? {
      RepositoryCreation.destination(parent: parent.value, name: folder.value)
    }
    form.changed = { [weak form] in
      path.stringValue = destination()?.path(percentEncoded: false) ?? ""
      form?.primary.title = checkout.checked ? "Create and Switch" : "Create"
    }
    form.show(on: window) { [self] in
      let available = RepositoryCreation.validateDestination(parent: parent, name: folder)
      if let local, !availableBranchName(local) { return false }
      return canMutate && available
    } submit: { [self] sheet in
      guard let url = destination() else { return }
      let shouldSwitch = checkout.checked
      let name = local?.value
      sheet.finish()
      Task {
        let created: Bool
        if let name, let remote {
          created = await model.addWorktree(
            path: url, remoteBranch: remote.fullName, localBranch: name)
        } else {
          created = await model.addWorktree(path: url, branch: branch.name)
        }
        if created && shouldSwitch { openWorktree(url) }
      }
    }
  }

  func lockWorktree(_ worktree: Worktree) {
    let form = FormSheet(
      "Lock Worktree “\(worktree.name)”",
      detail:
        "Git keeps a locked worktree even when its drive is disconnected. Unlock it before moving or deleting it.",
      action: "Lock")
    let reason = form.input("Reason", prompt: "Optional")
    form.show(on: window) { [model] sheet in
      let text = reason.value
      sheet.finish()
      Task { await model.lockWorktree(worktree, reason: text) }
    }
  }
}
