import Foundation

extension SystemGitClient {

  // MARK: - Stashes

  public func stashes() async throws -> [Stash] {
    let result = try await run([
      "stash", "list", "-z", "--format=%H%x1f%P%x1f%gd%x1f%gs",
    ])
    return GitStashParser.parse(result.standardOutput)
  }

  public func saveStash(_ options: StashSaveOptions) async throws {
    let arguments = ["stash", "push"] + options.arguments
    if options.paths.isEmpty {
      // The all-files form uses Git's own pathspec to clean untracked
      // files. Literal mode would leave them in the working tree.
      try await runVoid(arguments)
    } else {
      try await runWithLiteralPaths(arguments)
    }
  }

  public func applyStash(_ stash: Stash, pop: Bool) async throws {
    if pop {
      try await verifyPosition(of: stash)
      try await runVoid(["stash", "pop", stash.reference])
    } else {
      try await runVoid(["stash", "apply", stash.target.rawValue])
    }
  }

  public func dropStash(_ stash: Stash) async throws {
    try await verifyPosition(of: stash)
    try await runVoid(["stash", "drop", stash.reference])
  }

  public func branchFromStash(_ stash: Stash, name: String) async throws {
    try await verifyPosition(of: stash)
    try await runVoid(["stash", "branch", name, stash.reference])
  }

  /// Pop, drop and branch must address a stack position to remove it. The
  /// position can be stale after another Git client pushes a new stash
  /// while a menu or confirmation is open.
  private func verifyPosition(of stash: Stash) async throws {
    let result = try await run(["rev-parse", "--verify", stash.reference])
    guard result.standardOutputText.trimmingCharacters(in: .newlines) == stash.target.rawValue
    else {
      throw StashMoved()
    }
  }

  private struct StashMoved: LocalizedError {
    var errorDescription: String? {
      "The stash list changed. Review the selected stash and try again."
    }
  }

  public func stashDiffs(_ stash: Stash) async throws -> [FileDiff] {
    // `stash show` emits a regular unified diff; --include-untracked also
    // surfaces the untracked-files commit our saveStash records.
    let result = try await run([
      "stash", "show", "--include-untracked", "--patch", "--find-renames", stash.target.rawValue,
    ])
    return try GitDiffParser.parse(result.standardOutput)
  }
}
