import AppKit
import SpoonCore

extension RepositoryContext {
  func mergeBranch(_ branch: Branch) {
    let form = FormSheet(
      "Merge “\(branch.name)” into \(model.currentBranch?.name ?? "HEAD")", action: "Merge")
    let mode = form.choice(
      "Commit behavior",
      ["Automatic", "Fast-forward only", "Always create merge commit", "Squash changes"])
    let strategy = form.choice(
      "Strategy",
      MergeOptions.Strategy.allCases.map { $0 == .automatic ? "Automatic" : $0.rawValue })
    let preference = form.choice("Conflicts", ["Ask on conflicts", "Prefer ours", "Prefer theirs"])
    let explanation = note("")
    form.add(explanation)
    func options() -> MergeOptions {
      let behavior = MergeOptions.CommitMode.allCases[mode.indexOfSelectedItem]
      let algorithm =
        behavior == .fastForwardOnly
        ? .automatic : MergeOptions.Strategy.allCases[strategy.indexOfSelectedItem]
      let conflict =
        behavior == .fastForwardOnly || algorithm == .ours
        ? .automatic
        : MergeOptions.ConflictPreference.allCases[preference.indexOfSelectedItem]
      return MergeOptions(commitMode: behavior, strategy: algorithm, conflictPreference: conflict)
    }
    form.changed = {
      let value = options()
      strategy.isEnabled = value.commitMode != .fastForwardOnly
      preference.isEnabled = strategy.isEnabled && value.strategy != .ours
      explanation.stringValue =
        if value.commitMode == .fastForwardOnly {
          "The merge will fail without changing the repository if a fast-forward is impossible."
        } else if value.strategy == .ours {
          "The “ours” strategy keeps the current tree and ignores all changes from the merged branch."
        } else if value.conflictPreference != .automatic {
          "Only conflicting hunks use this preference. Other changes from both branches remain."
        } else if value.commitMode == .squash {
          "Changes are staged together without creating a commit."
        } else {
          "Automatic uses Git’s default strategy and fast-forward behavior."
        }
    }
    form.load("Checking for conflicts…") { [model] in
      try await model.mergePreview(branch: branch.name)
    } display: { sheet, preview in
      if preview.isClean {
        sheet.add(
          row([
            icon("checkmark.circle", color: .systemGreen),
            note("Merges cleanly with Git’s default strategy.").flexible(),
          ]))
      } else {
        let paths = preview.conflictedPaths
        let list = ListPane("Files with conflicts")
        list.cell = {
          listCell(paths[$0], symbol: "exclamationmark.triangle", color: .systemOrange)
        }
        list.reload(paths.count)
        sheet.add(label("Conflicts with Git’s default strategy (\(paths.count))", .headline))
        sheet.add(list.sized(height: min(146, CGFloat(paths.count) * 32 + 8)))
        sheet.add(note("The options above may change the result."))
      }
    }
    form.show(on: window) { [self] in
      canMutate
    } submit: { [model] sheet in
      let configuration = options()
      sheet.finish()
      Task { await model.merge(branch: branch.name, options: configuration) }
    }
  }

  func replayBranch(_ branch: Branch) {
    let target = model.currentBranch?.name ?? "HEAD"
    let form = FormSheet(
      "Rebase “\(branch.name)” onto \(target)",
      detail:
        "The branch is rewritten in place. Files and worktrees stay unchanged. If any commit conflicts, Git leaves the branch as it was.",
      action: "Rebase")
    var linearize: ActionButton?
    var hasCommits = false
    form.load("Finding commits to replay…") { [model] in
      try await model.commitsToReplay(branch)
    } display: { sheet, page in
      guard !page.commits.isEmpty else {
        sheet.add(note("All commits are already in \(target)."))
        return
      }
      hasCommits = true
      let count = page.commits.count
      sheet.add(
        label(
          "\(page.hasMore ? "More than " : "")\(count) \(count == 1 ? "commit" : "commits") will be replayed."
        ))
      let merges = page.commits.count(where: \.isMerge)
      if merges > 0 {
        linearize = sheet.toggle("Linearize history")
        sheet.add(
          note(
            "The range includes \(merges) merge \(merges == 1 ? "commit" : "commits"). Linearizing drops the merge commits and replays their changes one commit at a time."
          ))
      }
    }
    form.show(on: window) { [self] in
      hasCommits && canMutate && linearize?.checked != false
    } submit: { [model] sheet in
      let flatten = linearize?.checked == true
      sheet.finish()
      Task { await model.replayBranchOntoHead(branch, linearize: flatten) }
    }
  }

  func stashChanges(_ paths: [String]) {
    let summary = paths.count == 1 ? paths[0] : "\(paths.count) files"
    let form = FormSheet(
      paths.isEmpty ? "Stash Changes" : "Stash Selected Files",
      detail: paths.isEmpty ? "" : summary, action: "Stash")
    if !paths.isEmpty, let entries = model.status?.stagedEntries {
      if entries.contains(where: { $0.staged == .renamed && paths.contains($0.path) }) {
        form.add(
          note(
            "Stashing a renamed file by its new name leaves the old path’s deletion staged. Stash all changes to keep both sides together."
          ))
      }
      if entries.contains(where: { !paths.contains($0.path) }) {
        form.add(
          note("Git may also record other staged changes in this stash. They stay in the index."))
      }
    }
    let message = form.input("Message", prompt: "Optional")
    let scope = form.choice(
      "Stash", ["All changes", "Staged changes only", "All changes, keeping staged ones"])
    let untrackedPaths = Set(model.status?.untrackedEntries.map(\.path) ?? [])
    let untracked = form.toggle(
      "Include untracked files", paths.isEmpty || paths.contains(where: untrackedPaths.contains))
    let description = note("")
    form.add(description)
    form.changed = {
      untracked.isEnabled = scope.indexOfSelectedItem != 1
      description.stringValue =
        switch scope.indexOfSelectedItem {
        case 1: "Only staged changes are saved. Unstaged edits stay in the working tree."
        case 2:
          "Everything is saved. Staged changes also stay in place so you can test or commit them."
        default: "Staged and unstaged changes are saved and removed from the working tree."
        }
    }
    form.show(on: window) { [self] in
      canMutate
    } submit: { [model] sheet in
      let kinds: [StashSaveOptions.Scope] = [.allChanges, .stagedOnly, .keepingIndex]
      let options = StashSaveOptions(
        message: message.value.nonEmpty, scope: kinds[scope.indexOfSelectedItem],
        includeUntracked: untracked.isEnabled && untracked.checked, paths: paths)
      sheet.finish()
      Task { await model.saveStash(options) }
    }
  }

  func stashBranch(_ stash: Stash) {
    let form = FormSheet(
      "New Branch from \(stash.reference)",
      detail:
        "The branch starts at the original commit. Spoon switches to it, applies the stash, then drops it if successful.",
      action: "Create and Switch")
    form.add(note(stash.message))
    let name = form.input("Branch name", value: StashBranchSheet.suggestedName(for: stash.message))
    form.show(on: window) { [self] in
      canMutate && availableBranchName(name)
    } submit: { [model] sheet in
      let value = name.value
      sheet.finish()
      Task { await model.branchFromStash(stash, name: value) }
    }
  }
}
