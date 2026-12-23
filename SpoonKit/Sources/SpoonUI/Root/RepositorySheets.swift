import AppKit
import SpoonCore

extension RepositoryContext {
  /// Each sheet is attached to the window that initiated the operation, even
  /// if another repository becomes the key window during an asynchronous read.
  func present(_ sheet: RepositoryNavigationState.ActiveSheet) {
    switch sheet {
    case .newBranch(let start): newBranch(from: start)
    case .sparseCheckout: sparseCheckout()
    case .stashChanges(let paths): stashChanges(paths)
    case .stashBranch(let stash): stashBranch(stash)
    case .dropLargeBlobs: dropLargeBlobs()
    case .backfill: backfill()
    case .fetchHistory: fetchHistory()
    case .maintenance: maintenance()
    case .bisectRun: bisectRun()
    case .fileHistory(let path): fileHistory(path)
    case .blame(let path): blame(path)
    case .lineHistory(let path, let lines): lineHistory(path, lines: lines)
    case .repositorySettings: repositorySettings()
    case .ignoredFiles: ignoredFiles()
    case .contributors: contributors()
    case .codeSearch: codeSearch()
    case .addRemote: addRemote()
    case .addSubmodule: addSubmodule()
    case .addWorktree(let branch): addWorktree(branch)
    case .addRemoteWorktree(let selection): addWorktree(selection.branch, remote: selection)
    case .renameBranch(let branch): renameBranch(branch)
    case .deleteBranch(let branch): deleteBranches([branch])
    case .deleteBranches(let branches): deleteBranches(branches)
    case .deleteMergedBranches: deleteMergedBranches()
    case .deleteWorktree(let tree): deleteWorktree(tree)
    case .lockWorktree(let tree): lockWorktree(tree)
    case .renameRemoteBranch(let selection): renameRemoteBranch(selection)
    case .mergeBranch(let branch): mergeBranch(branch)
    case .compareBranchVersions(let branch): compareBranchVersions(branch)
    case .replayBranch(let branch): replayBranch(branch)
    case .rebase(let commit): rebase(from: commit)
    case .autosquash: autosquash()
    case .startBisect(let commit): startBisect(good: commit)
    case .moveBranch(let branch, let commit): moveBranch(branch, to: commit)
    case .dropCommit(let commit): rewrite(commit, fixup: false)
    case .fixupCommit(let commit): rewrite(commit, fixup: true)
    case .rewordCommit(let commit): reword(commit)
    case .tag(let commit): tag(commit)
    case .reset(let target, let description): reset(target, description: description)
    }
  }
}
