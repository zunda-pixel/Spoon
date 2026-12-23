import AppKit
import SpoonCore

extension RepositoryContext {
  private func banner(
    _ title: String, _ detail: String, symbol: String, color: NSColor,
    actions: [ActionButton]
  ) -> NSView {
    let heading = row([icon(symbol, color: color), label(title, .headline, wrap: true).flexible()])
    let content = column([heading, note(detail), WrappingLayout(actions)])
    content.setAccessibilityLabel(title)
    return column([content.inset(12), divider()], spacing: 0)
  }

  func sequencerBanner(_ state: SequencerState) -> NSView {
    var title =
      state.kind == .rebase
      ? "Rebasing \(state.branchName ?? "")" : "\(state.kind.title) in progress"
    if let step = state.stepNumber, let count = state.stepCount {
      title += " · \(step) of \(count)"
    }
    let conflicts = model.status?.conflictedEntries.isEmpty == false
    let subtitle: String
    if conflicts {
      subtitle = "Resolve conflicts in Changes, stage the files, then continue."
    } else if let oid = state.stoppedOID, state.kind == .rebase {
      subtitle = "Paused for edit at \(oid.shortened). Amend in Changes, then continue."
    } else {
      subtitle = "Continue when ready, or abort to restore the previous state."
    }
    var actions = [
      ActionButton("Continue", enabled: !busy && !conflicts) { [model] in
        Task { await model.continueSequencer() }
      }.help(conflicts ? "Resolve and stage all conflicts first" : "Resume the paused operation")
    ]
    if state.kind != .merge {
      actions.append(
        ActionButton("Skip", enabled: !busy) { [model] in Task { await model.skipSequencer() } })
    }
    actions.append(ActionButton("Abort…", enabled: !busy) { [weak self] in self?.confirmAbort() })
    return banner(
      title, subtitle, symbol: "exclamationmark.triangle.fill", color: .systemOrange,
      actions: actions)
  }

  func bisectBanner(_ state: BisectState) -> NSView {
    let found = model.bisectResult
    var actions: [ActionButton] = []
    var title = "Bisecting"
    var detail =
      "Test the checked-out commit \(model.status?.headOID?.shortened ?? ""), then mark it good or bad."
    if let found {
      title = "First bad commit · \(found.shortened)"
      detail = "End the bisect to return to the commit you started from."
    } else {
      if let count = state.remainingCount { title += " · \(count) remaining" }
      if let steps = state.estimatedStepsLeft { title += " (roughly \(steps) steps)" }
      for (name, mark) in [("Good", BisectMark.good), ("Bad", .bad), ("Skip", .skip)] {
        actions.append(
          ActionButton(name, enabled: !busy && (mark == .bad || state.badOID != nil)) { [model] in
            Task { await model.markBisect(mark) }
          })
      }
      actions.append(
        ActionButton("Run…", enabled: !busy && state.badOID != nil && !state.goodOIDs.isEmpty) {
          [navigation] in navigation.present(.bisectRun)
        })
    }
    actions.append(
      ActionButton(found == nil ? "End Bisect…" : "End Bisect", enabled: !busy) {
        [weak self, model] in
        if found == nil {
          self?.window?.confirm(
            "End bisect?", "Discard the marks and restore your previous checkout.",
            action: "End Bisect"
          ) { Task { await model.resetBisect() } }
        } else {
          Task {
            await model.resetBisect()
            model.dismissBisectResult()
          }
        }
      })
    return banner(title, detail, symbol: "scope", color: .controlAccentColor, actions: actions)
  }
}
