import SpoonCore

@MainActor
struct ResetBranchTarget: Hashable, Identifiable {
  let name: String
  let tip: ObjectID

  var id: String { name }
  var targetDescription: String { "branch \"\(name)\"" }
  var resetSheet: RepositoryNavigationState.ActiveSheet {
    .reset(target: tip, description: targetDescription)
  }

  init(branch: Branch) {
    self.name = branch.name
    self.tip = branch.tip
  }

  static func isAvailable(for branch: Branch) -> Bool {
    !branch.isCurrent
  }
}
