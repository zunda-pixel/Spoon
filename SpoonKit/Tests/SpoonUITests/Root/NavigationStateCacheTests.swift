import Testing

@testable import SpoonUI

@MainActor
@Suite("Navigation state cache")
struct NavigationStateCacheTests {
  @Test func linkedWorktreeDoubleClickRestoresThePrecedingLocation() {
    let state = RepositoryNavigationState()
    state.select(.branch("feature"))
    state.sidebarSelections = [.branch("feature"), .branch("other")]
    state.selectedCommitID = "bbbb"
    state.selectedCommitIDs = ["aaaa", "bbbb"]
    let origin = state.location
    state.select(.branch("linked"))
    state.selectedCommitID = "cccc"
    state.location = origin
    #expect(state.sidebarSelection == .branch("feature"))
    #expect(state.sidebarSelections == [.branch("feature"), .branch("other")])
    #expect(state.selectedCommitID == "bbbb")
    #expect(state.selectedCommitIDs == ["aaaa", "bbbb"])
  }

  @Test func eachRepositoryKeepsItsOwnStateUntilRemoved() {
    let cache = NavigationStateCache()
    let main = cache.state(for: "/repo")
    main.select(.history)
    main.selectedCommitID = "abc"
    let worktree = cache.state(for: "/repo-worktree")

    #expect(worktree !== main)
    #expect(worktree.sidebarSelection == .changes)
    #expect(cache.state(for: "/repo") === main)
    #expect(cache.state(for: "/repo").selectedCommitID == "abc")

    cache.remove("/repo")
    #expect(cache.state(for: "/repo") !== main)
    #expect(cache.state(for: "/repo").selectedCommitID == nil)
  }
}
