import SpoonCore

/// Which sidebar sections, remotes, and branch folders are expanded.
/// Worktrees of one repository share its branches, remotes, and tags, so
/// the window keeps this across worktree switches while the rest of the
/// sidebar's state starts over.
@MainActor
final class SidebarExpansionState {
  var workspace = true
  var branches = true
  var branchFolderPaths: Set<String> = []
  var stashes = true
  var remotes = true
  var remoteNames: Set<String> = []
  var remoteFolderPaths: Set<String> = []
  var submodules = true
  var tags = false

  /// Expands the folders holding `branchName`, leaving every other folder
  /// as the user left it.
  func revealBranch(named branchName: String) {
    branchFolderPaths.formUnion(BranchTreeNode.folderPaths(in: branchName))
  }
}

extension SidebarExpansionState {
  private func key(for section: SidebarEntry.Section) -> ReferenceWritableKeyPath<
    SidebarExpansionState, Bool
  > {
    switch section {
    case .workspace: \.workspace
    case .branches: \.branches
    case .remotes: \.remotes
    case .stashes: \.stashes
    case .submodules: \.submodules
    case .tags: \.tags
    }
  }

  func isExpanded(_ entry: SidebarEntry) -> Bool {
    switch entry {
    case .group(let section): self[keyPath: key(for: section)]
    case .remote(let remote): remoteNames.contains(remote.name)
    case .folder(_, let path, let remote?):
      remoteFolderPaths.contains(remote + "/" + path)
    case .folder(_, let path, nil): branchFolderPaths.contains(path)
    default: false
    }
  }

  func setExpanded(_ value: Bool, for entry: SidebarEntry) {
    func update(_ set: inout Set<String>, _ path: String) {
      if value { set.insert(path) } else { set.remove(path) }
    }
    switch entry {
    case .group(let section): self[keyPath: key(for: section)] = value
    case .remote(let remote): update(&remoteNames, remote.name)
    case .folder(_, let path, let remote?): update(&remoteFolderPaths, remote + "/" + path)
    case .folder(_, let path, nil): update(&branchFolderPaths, path)
    default: break
    }
  }
}
