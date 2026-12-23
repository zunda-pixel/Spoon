import AppKit
import SpoonCore

extension RepositoryContext {
  func moveBranch(_ branch: Branch, to commit: Commit) {
    let form = FormSheet(
      "Move Branch “\(branch.name)”",
      detail: "\(branch.tip.shortened) → \(commit.oid.shortened)  \(commit.subject)",
      action: "Move Branch", destructive: true)
    form.add(
      note(
        "The branch will point at this commit. Files stay unchanged. Commits only reachable from the old tip remain recoverable from the reflog."
      ))
    form.show(on: window) { [model] in
      model.branchesMovable(to: commit.oid).contains(branch)
    } submit: { [model] sheet in
      sheet.finish()
      Task { await model.moveBranch(branch, to: commit.oid) }
    }
  }

  func reset(_ target: ObjectID, description: String) {
    let form = FormSheet(
      "Reset Current Branch", detail: description, action: "Reset", destructive: true)
    let mode = form.choice(
      "Mode", ["Soft — keep index and files", "Mixed — unstage changes", "Hard — discard changes"],
      selected: 1)
    let explanation = note("")
    form.add(explanation)
    form.changed = {
      explanation.stringValue =
        switch mode.indexOfSelectedItem {
        case 0: "Moves the branch and keeps the index and working tree unchanged."
        case 1: "Moves the branch and resets the index, preserving working-tree files."
        default: "Permanently discards tracked changes. You will be asked to confirm."
        }
    }
    form.show(on: window) { [self] in
      canMutate
    } submit: { [model] sheet in
      let selected: ResetMode = [.soft, .mixed, .hard][mode.indexOfSelectedItem]
      @MainActor func run() {
        sheet.finish()
        Task { await model.reset(to: target, mode: selected) }
      }
      if selected == .hard {
        sheet.confirm(
          "Permanently discard tracked changes?",
          "\(description) (\(target.shortened))\n\nThis moves \(model.currentBranch?.name ?? "HEAD") to the target and discards tracked index and working-tree changes.",
          action: "Hard Reset to \(target.shortened)", perform: run)
      } else {
        run()
      }
    }
  }

  func rewrite(_ commit: Commit, fixup: Bool) {
    let action = fixup ? "Fixup Commit" : "Drop Commit"
    let form = FormSheet(
      "\(action) \(commit.oid.shortened)", detail: commit.subject, action: action, destructive: true
    )
    var canApply = false
    form.load("Checking which branches will change…") { [model] in
      if fixup { return try await model.previewFixupCommit(commit.oid) }
      return try await model.previewDropCommit(commit.oid)
    } display: { sheet, updates in
      guard !updates.isEmpty else {
        sheet.add(note("No branch contains this commit. Nothing would change."))
        return
      }
      canApply = true
      let text =
        fixup
        ? "The staged changes will be folded into this commit, keeping its message."
        : "This commit will be removed."
      sheet.add(
        note(
          "\(text) Git will replay all later commits and rewrite these branches. The previous commits remain reachable from the reflog."
        ))
      let list = ListPane("Branches to rewrite")
      list.cell = {
        listCell(
          updates[$0].branchName ?? updates[$0].reference, symbol: "arrow.trianglehead.branch")
      }
      list.reload(updates.count)
      sheet.add(list.sized(height: min(210, CGFloat(updates.count) * 32 + 12)))
    }
    form.show(on: window) { [self] in
      canApply && canMutate
    } submit: { [model] sheet in
      sheet.finish()
      Task {
        if fixup { await model.fixupCommit(commit.oid) } else { await model.dropCommit(commit.oid) }
      }
    }
  }

  func reword(_ commit: Commit) {
    let form = FormSheet(
      "Edit Message of \(commit.oid.shortened)",
      detail: "Later commits will be rewritten. The index and files stay unchanged.",
      action: "Save Message")
    let editor = form.editor("Commit message", height: 180)
    editor.editor.isEditable = false
    var original: String?
    form.load("Loading message…") { [model] in
      try await model.commitDetail(commit.oid).fullMessage
    } display: { sheet, text in
      original = text.trimmed
      editor.text = text
      editor.editor.isEditable = true
      sheet.makeFirstResponder(editor.editor)
    }
    form.show(on: window) { [self] in
      original != nil && canMutate && editor.text.nonEmpty != nil && editor.text.trimmed != original
    } submit: { [model] sheet in
      let message = editor.text.trimmed + "\n"
      sheet.finish()
      Task { await model.rewordCommit(commit.oid, message: message) }
    }
  }
}
