import SpoonCore

/// Navigation state per repository, kept while its model is cached, so
/// switching worktrees comes back to where each one was left.
@MainActor
final class NavigationStateCache {
  private var states: [Repository.ID: RepositoryNavigationState] = [:]

  func state(for id: Repository.ID) -> RepositoryNavigationState {
    if let state = states[id] { return state }
    let state = RepositoryNavigationState()
    states[id] = state
    return state
  }

  func remove(_ id: Repository.ID) {
    states[id] = nil
  }
}
