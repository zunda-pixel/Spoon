import AppKit
import SpoonCore

extension RepositoryContext {
  func contributors() {
    let form = FormSheet("Contributors", width: 540)
    let scope = form.choice(
      "History", [model.currentBranch?.name ?? "HEAD", "All Branches and Tags"])
    let list = ListPane("Contributors", height: 42)
    let summary = note("")
    form.add(list.sized(height: 360))
    form.add(summary)
    scope.changed = { [weak form, weak scope, model] in
      let all = scope?.indexOfSelectedItem == 1
      list.reload(0)
      summary.stringValue = ""
      form?.load("Loading contributors…") {
        try await model.contributors(allReferences: all)
      } display: { _, contributors in
        let total = contributors.reduce(0) { $0 + $1.commitCount }
        list.cell = { index in
          let author = contributors[index]
          let fraction = Double(author.commitCount) / Double(max(total, 1))
          let share = fraction.formatted(.percent.precision(.fractionLength(0)))
          return listCell(
            author.name, author.email.nonEmpty,
            trailing: "\(author.commitCount.formatted())   \(share)")
        }
        list.context = { index, menu in
          menu.command("Copy Name and Email") { copyText(contributors[index].id) }
        }
        list.reload(contributors.count, empty: "Contributors appear once there are commits.")
        summary.stringValue =
          "\(contributors.count) contributors, \(total.formatted()) commits. Names and emails follow the repository’s .mailmap."
      }
    }
    scope.changed()
    form.show(on: window)
  }

  func compareBranchVersions(_ branch: Branch) {
    let form = FormSheet("Compare Versions of “\(branch.name)”", width: 710)
    let upstream = model.existingRemoteUpstream(of: branch)
    let baseline = form.choice(
      "Compare with", ["Previous position"] + (upstream.map { [$0] } ?? []))
    let summary = note("")
    let list = ListPane("Changes between versions", height: 42)
    let patch = TextPane("Patch comparison", code: true, height: 200)
    form.add(summary)
    form.add(list.sized(height: 175))
    form.add(patch)
    baseline.changed = { [weak baseline, weak form, model] in
      let compare: BranchVersionBaseline =
        baseline?.indexOfSelectedItem == 1 ? .upstream : .previousPosition
      list.reload(0)
      patch.text = ""
      summary.stringValue = ""
      form?.load("Comparing versions…") {
        try await model.compareBranchVersions(branch, with: compare)
      } display: { _, entries in
        let counts = [
          (entries.count { $0.relation == .unchanged }, "unchanged"),
          (entries.count { $0.relation == .changed }, "changed"),
          (entries.count { $0.relation == .added }, "added"),
          (entries.count { $0.relation == .removed }, "removed"),
        ]
        summary.stringValue = counts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(
          separator: " · ")
        list.cell = { entries[$0].comparisonCell() }
        list.selected = { indexes in
          if let index = indexes.first {
            entries[index].showPatch(in: patch)
          } else {
            patch.text = ""
          }
        }
        let initial = entries.firstIndex { $0.relation == .changed } ?? 0
        list.reload(
          entries.count, selection: IndexSet(integer: initial),
          empty: "Neither version has commits of its own.")
        if !entries.isEmpty {
          list.table.scrollRowToVisible(initial)
          entries[initial].showPatch(in: patch)
        }
      }
    }
    baseline.changed()
    form.show(on: window)
  }
}

extension RangeDiffEntry {
  @MainActor
  fileprivate func comparisonCell() -> NSView {
    let info: (String, String, NSColor) =
      switch relation {
      case .unchanged: ("Unchanged", "equal.circle", .secondaryLabelColor)
      case .changed: ("Changed", "exclamationmark.circle", .systemOrange)
      case .added: ("Added", "plus.circle", .systemGreen)
      case .removed: ("Removed", "minus.circle", .systemRed)
      }
    return listCell(
      subject, "\(oldOID ?? "—") → \(newOID ?? "—")", symbol: info.1, color: info.2,
      trailing: info.0)
  }

  @MainActor
  fileprivate func showPatch(in pane: TextPane) {
    let text = NSMutableAttributedString()
    for line in patchDiff {
      let color: NSColor =
        if line.hasPrefix("+") { .systemGreen } else if line.hasPrefix("-") {
          .systemRed
        } else if line.hasPrefix("@@") || line.hasPrefix("##") { .secondaryLabelColor } else {
          .labelColor
        }
      text.append(
        NSAttributedString(
          string: line + "\n",
          attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: color,
          ]))
    }
    unsafe pane.editor.textStorage?.setAttributedString(text)
    pane.editor.scrollToBeginningOfDocument(nil)
  }
}
