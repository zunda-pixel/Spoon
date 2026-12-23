import AppKit
import AsyncOperations
import SpoonCore

extension RepositoryContext {
  func deleteBranches(_ branches: [Branch]) {
    let eligible = branches.filter { !$0.isCurrent && model.worktree(for: $0) == nil }
    let title =
      branches.count == 1
      ? "Delete Branch “\(branches[0].name)”" : "Delete \(eligible.count) Branches"
    let form = FormSheet(title, action: "Delete", destructive: true)
    let list = ListPane("Branches to delete")
    form.add(list.sized(height: min(224, 32 * CGFloat(branches.count) + 10)))
    var safety: [String: RepositoryModel.BranchDeletionSafety] = [:]
    list.cell = { [model] index in
      let branch = branches[index]
      let status: String
      if branch.isCurrent {
        status = "Current branch · skipped"
      } else if model.worktree(for: branch) != nil {
        status = "In a worktree · skipped"
      } else {
        status =
          switch safety[branch.name] {
          case .unmerged: "Unmerged"
          case .contentMerged(let target): "Changes already in \(target)"
          case .merged: "Merged"
          case nil: "Checking…"
          }
      }
      return listCell(branch.name, symbol: "arrow.trianglehead.branch", trailing: status)
    }
    list.reload(branches.count)
    let remotes = eligible.compactMap(model.existingRemoteUpstream)
    let remote =
      remotes.isEmpty
      ? nil
      : form.toggle(
        remotes.count == 1
          ? "Also delete remote branch “\(remotes[0])”"
          : "Also delete the corresponding remote branches")
    if remote != nil {
      form.add(
        note(
          "Each deletion takes effect immediately. If one fails, earlier deletions remain in effect."
        ))
    }
    var force: ActionButton?
    func targets() -> [RepositoryModel.BranchDeletion] {
      eligible.compactMap { branch in
        guard let check = safety[branch.name], check != .unmerged || force?.checked == true,
          let current = model.branches.first(where: { $0.name == branch.name }),
          current.tip == branch.tip, !current.isCurrent, model.worktree(for: current) == nil
        else { return nil }
        return RepositoryModel.BranchDeletion(
          name: branch.name, force: check.requiresForce,
          remoteUpstream: remote?.checked == true ? model.existingRemoteUpstream(of: branch) : nil)
      }
    }
    form.report("Checking for unmerged commits…", busy: true)
    form.operation = Task { [weak form, model] in
      let results = await eligible.asyncMap(numberOfConcurrentTasks: concurrentGitReads) {
        ($0.name, await model.deletionSafety(of: $0))
      }
      guard let form, !Task.isCancelled else { return }
      safety = Dictionary(uniqueKeysWithValues: results)
      let count = safety.values.count { $0 == .unmerged }
      if count > 0 {
        force = form.toggle(
          "Force delete \(count) unmerged \(count == 1 ? "branch" : "branches") and discard their commits"
        )
        form.add(note("Unmerged branches are kept unless you select force delete."))
      }
      list.reload(branches.count)
      form.report()
    }
    form.show(on: window) { [self] in
      !busy && !targets().isEmpty
    } submit: { [model] sheet in
      let deletions = targets()
      sheet.finish()
      Task { await model.deleteBranches(deletions) }
    }
  }

  func deleteMergedBranches() {
    let form = FormSheet(
      "Delete Merged Branches",
      detail:
        "Git keeps checked-out branches, branches used as a base and branches that push to their own upstream.",
      action: "Delete", destructive: true)
    let list = ListPane("Branches fully merged into their upstream")
    form.add(list.sized(height: 180))
    var names: [String] = []
    list.cell = { listCell(names[$0], symbol: "arrow.trianglehead.branch") }
    form.report("Finding merged branches…", busy: true)
    form.operation = Task { [weak form, model] in
      do {
        let found = try await model.mergedBranchesToDelete()
        guard !Task.isCancelled, let form else { return }
        names = found
        list.reload(found.count, empty: "No merged branches to delete.")
        form.primary.title =
          found.isEmpty
          ? "Delete" : "Delete \(found.count) \(found.count == 1 ? "Branch" : "Branches")"
        form.report()
      } catch {
        form?.report(error.localizedDescription, error: true)
      }
    }
    form.show(on: window) { [self] in
      !names.isEmpty && !busy
    } submit: { [model] sheet in
      sheet.finish()
      Task { await model.deleteMergedBranches(names) }
    }
  }

  func deleteWorktree(_ tree: Worktree) {
    let form = FormSheet(
      "Delete Worktree “\(tree.name)”",
      detail: "The worktree folder at \(tree.path.path(percentEncoded: false)) will be deleted.",
      action: "Delete", destructive: true)
    let force = form.toggle("Force delete the worktree and discard local changes")
    let branch = model.branches.first { $0.name == tree.branch }
    var safety: RepositoryModel.BranchDeletionSafety?
    let local = branch.map { form.toggle("Also delete branch “\($0.name)”") }
    let upstream = branch.flatMap(model.existingRemoteUpstream)
    let remote = upstream.map { form.toggle("Also delete remote branch “\($0)”") }
    var discard: ActionButton?
    if let branch {
      form.add(
        note(
          "Branch deletion runs after worktree removal. If deletion fails, the worktree will still be gone."
        ))
      form.operation = Task { [weak form, model] in
        let check = await model.deletionSafety(of: branch)
        guard let form, !Task.isCancelled else { return }
        safety = check
        if check == .unmerged {
          discard = form.toggle("Force delete the branch and discard unmerged commits")
        }
        form.refreshForm()
      }
    }
    form.changed = {
      remote?.isEnabled = local?.checked == true
      discard?.isEnabled = local?.checked == true
      if local?.checked != true {
        remote?.checked = false
        discard?.checked = false
      }
    }
    form.show(on: window) { [self] in
      guard !busy else { return false }
      if local?.checked != true { return true }
      return safety != nil && (safety != .unmerged || discard?.checked == true)
        && model.branches.first(where: { $0.name == branch?.name })?.tip == branch?.tip
    } submit: { [model] sheet in
      let name = local?.checked == true ? branch?.name : nil
      let deleteRemote = name != nil && remote?.checked == true ? upstream : nil
      let remove = force.checked
      let delete = safety?.requiresForce == true
      sheet.finish()
      Task {
        await model.removeWorktree(
          path: tree.path, force: remove, deleteBranch: name,
          forceDeleteBranch: delete, deleteRemoteUpstream: deleteRemote)
      }
    }
  }
}
