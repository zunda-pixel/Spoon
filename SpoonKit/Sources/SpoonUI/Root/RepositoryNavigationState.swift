import Observation
import SpoonCore

enum SidebarItem: Hashable {
  case changes
  case history
  case reflog
  case branch(String)
  case remoteBranch(remote: String, branch: String)
  case tag(String)
  case pullRequests
  case remote(String)
  // Stack positions change whenever another window saves or drops a stash.
  case stash(ObjectID)
}

extension SidebarItem {
  /// A stable order for picking a primary row out of a multi-selection.
  fileprivate var sortKey: String {
    switch self {
    case .changes: "0"
    case .history: "1"
    case .reflog: "2"
    case .branch(let name): "3" + name
    case .remoteBranch(let remote, let branch): "4" + remote + "/" + branch
    case .tag(let name): "5" + name
    case .pullRequests: "6"
    case .remote(let name): "7" + name
    case .stash(let target): "8" + target.rawValue
    }
  }
}

struct HistoryFocus: Hashable {
  let tip: ObjectID
  let reference: HistoryReferenceIdentity

  var name: String { reference.name }
}

@MainActor
@Observable
final class RepositoryNavigationState {
  enum ActiveSheet: Hashable {
    case newBranch(startPoint: String?)
    case sparseCheckout
    case stashChanges(paths: [String])
    case stashBranch(Stash)
    case dropLargeBlobs
    case backfill
    case fetchHistory
    case maintenance
    case bisectRun
    case fileHistory(path: String)
    case blame(path: String)
    case lineHistory(path: String, lines: ClosedRange<Int>)
    case codeSearch
    case ignoredFiles
    case contributors
    case repositorySettings
    case addRemote
    case addSubmodule
    case addWorktree(Branch)
    case addRemoteWorktree(RemoteBranchSelection)
    case renameBranch(Branch)
    case deleteBranch(Branch)
    case deleteMergedBranches
    case deleteWorktree(Worktree)
    case lockWorktree(Worktree)
    case renameRemoteBranch(RemoteBranchSelection)
    case mergeBranch(Branch)
    case compareBranchVersions(Branch)
    case replayBranch(Branch)
    case rebase(Commit)
    case autosquash
    case startBisect(Commit)
    case dropCommit(Commit)
    case fixupCommit(Commit)
    case rewordCommit(Commit)
    case moveBranch(Branch, to: Commit)
    case tag(Commit)
    case reset(target: ObjectID, description: String)
    case deleteBranches([Branch])
  }

  /// A double click visits the row on its first click. When the second
  /// click opens another worktree, keep the location from before the visit.
  struct Location: Equatable {
    let primary: SidebarItem?
    let sidebar: Set<SidebarItem>
    let commit: String?
    let commits: Set<String>
    let focus: HistoryFocus?
  }

  var location: Location {
    get {
      Location(
        primary: primarySidebarSelection, sidebar: storedSidebarSelections,
        commit: primaryCommitID, commits: storedCommitIDs, focus: historyFocus)
    }
    set {
      primarySidebarSelection = newValue.primary
      storedSidebarSelections = newValue.sidebar
      primaryCommitID = newValue.commit
      storedCommitIDs = newValue.commits
      historyFocus = newValue.focus
    }
  }

  /// The sidebar row whose content the window shows.
  var sidebarSelection: SidebarItem? {
    get { primarySidebarSelection }
    set {
      primarySidebarSelection = newValue
      storedSidebarSelections = newValue.map { [$0] } ?? []
    }
  }

  /// Every selected sidebar row; more than one after ⌘- or ⇧-clicking.
  /// The content column keeps showing the primary selection.
  var sidebarSelections: Set<SidebarItem> {
    get { storedSidebarSelections }
    set {
      storedSidebarSelections = newValue
      if let primary = primarySidebarSelection, newValue.contains(primary) { return }
      primarySidebarSelection = newValue.min { $0.sortKey < $1.sortKey }
    }
  }

  /// Names of the local branches in the sidebar selection.
  var selectedBranchNames: Set<String> {
    var names: Set<String> = []
    for case .branch(let name) in storedSidebarSelections {
      names.insert(name)
    }
    return names
  }

  private var primarySidebarSelection: SidebarItem? = .changes
  private var storedSidebarSelections: Set<SidebarItem> = [.changes]
  /// The history commit whose details are shown.
  var selectedCommitID: String? {
    get { primaryCommitID }
    set {
      primaryCommitID = newValue
      storedCommitIDs = newValue.map { [$0] } ?? []
    }
  }

  /// Every selected history commit; more than one after ⌘- or ⇧-clicking.
  var selectedCommitIDs: Set<String> {
    get { storedCommitIDs }
    set {
      storedCommitIDs = newValue
      if let primary = primaryCommitID, newValue.contains(primary) { return }
      primaryCommitID = newValue.min()
    }
  }

  private var primaryCommitID: String?
  private var storedCommitIDs: Set<String> = []
  var selectedReflogSelector: String?
  var selectedReflogOID: ObjectID?
  var fileSelections: Set<RepositoryModel.FileSelection> = []
  var selectedPRNumber: Int?
  var historyFocus: HistoryFocus?
  var commitToReveal: ObjectID?

  func revealInHistory(_ oid: ObjectID) {
    select(.history)
    selectedCommitID = oid.rawValue
    commitToReveal = oid
  }
  @ObservationIgnored var showSheet: ((ActiveSheet) -> Void)?
  var commitDraft = ""
  var amending = false

  func present(_ sheet: ActiveSheet) {
    showSheet?(sheet)
  }

  func select(_ item: SidebarItem) {
    sidebarSelection = item
    if item == .history {
      historyFocus = nil
    }
  }

  func focusHistory(on branch: Branch) {
    historyFocus = HistoryFocus(
      tip: branch.tip,
      reference: .localBranch(branch.name)
    )
    sidebarSelection = .branch(branch.name)
  }

  func focusHistory(on branch: Branch, remoteName: String) {
    historyFocus = HistoryFocus(
      tip: branch.tip,
      reference: .remoteBranch(remote: remoteName, name: branch.name)
    )
    sidebarSelection = .remoteBranch(remote: remoteName, branch: branch.name)
  }

  func focusHistory(on tag: Tag) {
    historyFocus = HistoryFocus(
      tip: tag.target,
      reference: .tag(tag.name)
    )
    sidebarSelection = .tag(tag.name)
  }
}
