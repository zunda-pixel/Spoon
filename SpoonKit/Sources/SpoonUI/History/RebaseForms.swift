import AppKit
import SpoonCore

extension RepositoryContext {
  func rebase(from commit: Commit) {
    let form = FormSheet(
      "Interactive Rebase",
      detail: "Drag rows or use the arrows to reorder commits. The oldest commit is first.",
      action: "Start Rebase", width: 630)
    var editor: RebaseEditor?
    form.load("Preparing rebase…") { [model] in
      try await model.rebasePlan(from: commit)
    } display: { sheet, plan in
      let content = RebaseEditor(plan)
      content.onChange = { [weak sheet] in sheet?.refreshForm() }
      sheet.add(content)
      editor = content
    }
    form.show(on: window) { [self] in
      editor != nil && editor?.plan.validationError == nil && canMutate
    } submit: { [model] sheet in
      guard let plan = editor?.plan, plan.validationError == nil else { return }
      sheet.finish()
      Task { await model.interactiveRebase(plan) }
    }
  }

  func autosquash() {
    let form = FormSheet("Autosquash Fixup Commits", action: "Autosquash")
    var plan: AutosquashPlan?
    form.load("Finding fixup commits…") { [model] in
      try await model.autosquashPlan()
    } display: { [model] sheet, value in
      let commits = value.fixups
      guard !commits.isEmpty else {
        sheet.add(
          note(
            "No fixup!, squash!, or amend! commits since this branch left \(value.baseReference)."))
        return
      }
      plan = value
      sheet.add(
        note(
          "Every commit after \(value.base.shortened) on \(value.baseReference) will be rewritten. The rebase pauses if a commit conflicts."
        ))
      let list = ListPane("Fixup commits", height: 42)
      list.cell = { commits[$0].summaryCell() }
      list.reload(commits.count)
      sheet.add(list.sized(height: min(250, CGFloat(commits.count) * 46 + 10)))
      if !value.stackedBranches.isEmpty {
        sheet.add(
          stackedBranchesControl(value.stackedBranches, moves: value.updatesStackedBranches) {
            plan?.updatesStackedBranches = $0
          })
      }
      if model.status?.isClean == false { sheet.add(note("Commit or stash your changes first.")) }
    }
    form.show(on: window) { [self] in
      plan != nil && canMutate && model.status?.isClean != false
    } submit: { [model] sheet in
      guard let value = plan else { return }
      sheet.finish()
      Task { await model.autosquash(value) }
    }
  }
}

@MainActor
private func stackedBranchesControl(
  _ branches: [StackedBranch], moves: Bool,
  changed: @escaping (Bool) -> Void
) -> NSView {
  let names = branches.map(\.name).formatted(.list(type: .and))
  let summary = note(names).help(names)
  summary.maximumNumberOfLines = 2
  let toggle = check("Also move stacked branches to the rewritten commits", moves, action: changed)
  return column([row([toggle, spacer()]), summary], spacing: 3)
}

/// Each popup edits the plan directly. The reword field lives outside the
/// table so virtualization and reordering cannot destroy an edit in progress.
final class RebaseEditor: NSView {
  private(set) var plan: RebasePlan
  var onChange: () -> Void = {}
  private let list = ListPane("Rebase steps", height: 36)
  private let message = InputField("New commit message")
  private let detail = note("")
  private let up = iconButton("Move Up", "arrow.up") {}
  private let down = iconButton("Move Down", "arrow.down") {}

  init(_ plan: RebasePlan) {
    self.plan = plan
    super.init(frame: .zero)
    list.sized(height: max(100, min(290, CGFloat(plan.steps.count) * 40 + 10)))
    list.cell = { [weak self] index in self?.cell(index) ?? NSView() }
    list.selected = { [weak self] _ in self?.refreshSelection() }
    list.reorder = { [weak self] in self?.move($0, to: $1) }
    message.onChange = { [weak self] in
      guard let self, self.plan.steps.indices.contains(self.list.table.selectedRow) else { return }
      self.plan.steps[self.list.table.selectedRow].newMessage = self.message.stringValue
      self.validate()
    }
    up.onPress = { [weak self] in self?.moveSelection(by: -1) }
    down.onPress = { [weak self] in self?.moveSelection(by: 1) }
    let summary = label(
      "\(plan.steps.count) commits onto \(plan.baseOID?.shortened ?? "root")", .callout)
    let stack = column([list, row([up, down, summary, spacer()]), message])
    if !plan.stackedBranches.isEmpty {
      stack.addArrangedSubview(
        stackedBranchesControl(plan.stackedBranches, moves: plan.updatesStackedBranches) {
          [weak self] moves in self?.plan.updatesStackedBranches = moves
        })
    }
    detail.textColor = .systemOrange
    stack.addArrangedSubview(detail)
    stack.pin(to: self)
    list.reload(plan.steps.count, selection: IndexSet(integer: 0))
    refreshSelection()
  }

  required init?(coder: NSCoder) { fatalError() }

  private func cell(_ index: Int) -> NSView {
    let step = plan.steps[index]
    let actions = RebaseAction.allCases
    let picker = Choice(
      "Action for \(step.commit.oid.shortened)", actions.map { $0.rawValue.capitalized },
      selected: actions.firstIndex(of: step.action) ?? 0)
    picker.sized(width: 110)
    picker.changed = { [weak self, weak picker] in
      guard let self, let picker, self.plan.steps.indices.contains(index) else { return }
      let action = actions[picker.indexOfSelectedItem]
      self.plan.steps[index].action = action
      if action == .reword && self.plan.steps[index].newMessage?.nonEmpty == nil {
        self.plan.steps[index].newMessage = step.commit.subject
      }
      self.list.select(IndexSet(integer: index))
      self.refreshSelection()
      if action == .reword { self.hostWindow?.makeFirstResponder(self.message) }
    }
    let branches = plan.stackedBranches.filter { $0.tip == step.commit.oid }.map(\.name)
    let names = branches.isEmpty ? nil : branches.joined(separator: ", ")
    let title = listCell("\(step.commit.oid.shortened)   \(step.commit.subject)", trailing: names)
    return row([picker, title.flexible()])
  }

  private func moveSelection(by offset: Int) {
    let selected = list.table.selectedRow
    move(selected, to: selected + offset)
  }

  func move(_ source: Int, to target: Int) {
    guard plan.steps.indices.contains(source), plan.steps.indices.contains(target), source != target
    else { return }
    let item = plan.steps.remove(at: source)
    plan.steps.insert(item, at: target)
    list.reload(plan.steps.count, selection: IndexSet(integer: target))
    list.table.scrollRowToVisible(target)
    refreshSelection()
  }

  private func refreshSelection() {
    let index = list.table.selectedRow
    let selected = plan.steps.indices.contains(index)
    up.isEnabled = selected && index > 0
    down.isEnabled = selected && index + 1 < plan.steps.count
    message.isHidden = !selected || plan.steps[index].action != .reword
    message.stringValue = selected ? plan.steps[index].newMessage ?? "" : ""
    validate()
  }

  private func validate() {
    detail.stringValue =
      switch plan.validationError {
      case .empty: "Keep at least one commit."
      case .squashWithoutTarget: "Squash and fixup need an earlier kept commit to fold into."
      case .rewordMessageEmpty: "Enter a replacement message for every reword step."
      case nil: ""
      }
    detail.isHidden = detail.stringValue.isEmpty
    onChange()
  }
}
