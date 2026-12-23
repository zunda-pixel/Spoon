public import Foundation

extension SystemGitClient {

  public func repositoryPaths() async throws -> GitRepositoryPaths {
    let parsed: GitRepositoryPaths?
    if await capabilities().supportsRepoInfoPaths {
      let result = try await run(
        [
          "repo", "info", "-z",
          GitRepositoryPathsParser.gitDirectoryKey,
          GitRepositoryPathsParser.commonDirectoryKey,
        ],
        timeout: .seconds(10)
      )
      parsed = GitRepositoryPathsParser.parseRepoInfo(result.standardOutput)
    } else {
      let result = try await run(
        ["rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir"],
        timeout: .seconds(10)
      )
      parsed = GitRepositoryPathsParser.parseRevParse(result.standardOutputText)
    }
    guard let parsed else { throw GitRepositoryPathsError.unrecognizedOutput }
    return parsed
  }

  public func status() async throws -> WorkingTreeStatus {
    // `all` lists each file of a new folder instead of one `folder/` entry,
    // so every untracked file can be diffed, staged, and discarded on its own.
    let result = try await run([
      "status", "--porcelain=v2", "--branch", "--show-stash", "--untracked-files=all", "-z",
    ])
    return try GitStatusParser.parse(result.standardOutput)
  }

  public func diffWorkingTree(
    paths: [String], staged: Bool, options: DiffOptions
  ) async throws -> [FileDiff] {
    var arguments = ["diff"]
    if staged {
      arguments.append("--cached")
    }
    arguments.append("--patch")
    arguments.append("--find-renames")
    arguments.append(contentsOf: options.arguments)
    arguments.append("--")
    arguments.append(contentsOf: paths)
    let result = try await runWithLiteralPaths(arguments)
    return try GitDiffParser.parse(result.standardOutput)
  }

  public func untrackedFileDiff(path: String) async throws -> FileDiff {
    // An extra byte distinguishes a complete file from a preview.
    let data = try workingTreeData(path: path, limit: UntrackedDiffBuilder.maximumBytes + 1)
    var diff = UntrackedDiffBuilder.make(path: path, data: data)
    // Staging some of its lines creates the index entry, which needs the mode.
    let url = repositoryRoot.appending(path: path)
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    let executable = ((attributes[.posixPermissions] as? Int) ?? 0) & 0o100 != 0
    diff.newMode =
      attributes[.type] as? FileAttributeType == .typeSymbolicLink
      ? "120000" : executable ? "100755" : "100644"
    return diff
  }

  public func fileContents(path: String, at version: FileVersion) async throws -> Data {
    guard let objectName = version.objectName(path: path) else {
      return try workingTreeData(path: path)
    }
    return try await run(["cat-file", "blob", objectName]).standardOutput
  }

  /// Git stores a symlink's destination path as its blob. Following the
  /// link would display unrelated contents and fail for dangling links.
  private func workingTreeData(path: String, limit: Int? = nil) throws -> Data {
    let url = repositoryRoot.appending(path: path)
    let manager = FileManager.default
    let attributes = try manager.attributesOfItem(atPath: url.path)
    switch attributes[.type] as? FileAttributeType {
    case .typeSymbolicLink:
      return try Data(manager.destinationOfSymbolicLink(atPath: url.path).utf8)
    case .typeDirectory:
      // Even with --untracked-files=all, Git lists a nested repository as one folder.
      throw UntrackedDiffError.nestedRepository(path: path)
    case .typeRegular:
      guard let limit else { return try Data(contentsOf: url) }
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      return try file.read(upToCount: limit) ?? Data()
    default:
      throw UntrackedDiffError.unsupportedFile(path: path)
    }
  }

  // MARK: - Mutations

  public func stage(paths: [String]) async throws {
    guard !paths.isEmpty else { return }
    try await runWithLiteralPaths(["add", "--"] + paths)
  }

  public func markResolved(paths: [String]) async throws {
    guard !paths.isEmpty else { return }
    if await capabilities().supportsAddResolved {
      try await runWithLiteralPaths(["add", "--resolved", "--"] + paths)
    } else {
      try await runWithLiteralPaths(["add", "--"] + paths)
    }
  }

  public func resolveConflict(
    path: String,
    using side: FileStatusEntry.ConflictSide,
    sideHasFile: Bool
  ) async throws {
    if sideHasFile {
      try await runWithLiteralPaths(["checkout", "--\(side.rawValue)", "--", path])
      try await runWithLiteralPaths(["add", "--", path])
    } else {
      try await runWithLiteralPaths(["rm", "--quiet", "--", path])
    }
  }

  public func conflictMarkerSize(path: String) async throws -> Int {
    let result = try await run(["check-attr", "-z", "conflict-marker-size", "--", path])
    let fields = result.standardOutputText.split(separator: "\0", omittingEmptySubsequences: false)
    guard fields.count >= 3, let size = Int(fields[2]), size > 0 else { return 7 }
    return size
  }

  public func restoreConflictMarkers(path: String) async throws {
    try await runWithLiteralPaths(["checkout", "--merge", "--", path])
  }

  public func rerereRemaining() async throws -> Set<String>? {
    // MERGE_RR records the conflicts rerere is tracking; without it,
    // `rerere remaining` prints nothing and means nothing.
    let paths = try await repositoryPaths()
    let mergeRR = paths.gitDirectory.appending(path: "MERGE_RR")
    guard FileManager.default.fileExists(atPath: mergeRR.path) else { return nil }
    let result = try await run(["rerere", "remaining"])
    return Set(result.standardOutputText.split(whereSeparator: \.isNewline).map(String.init))
  }

  public func forgetRecordedResolution(path: String) async throws {
    try await runWithLiteralPaths(["rerere", "forget", "--", path])
  }

  public func forgetAllRecordedResolutions() async throws {
    let paths = try await repositoryPaths()
    let cache = paths.commonDirectory.appending(path: "rr-cache", directoryHint: .isDirectory)
    guard FileManager.default.fileExists(atPath: cache.path) else { return }
    try FileManager.default.removeItem(at: cache)
  }

  public func restoreFile(path: String, from revision: ObjectID) async throws {
    try await runWithLiteralPaths([
      "restore", "--source=\(revision.rawValue)", "--worktree", "--", path,
    ])
  }

  public func unstage(paths: [String]) async throws {
    guard !paths.isEmpty else { return }
    // The path form of reset also works before the first commit. Never
    // turn an unrelated index error into a request to remove tracked files.
    try await runWithLiteralPaths(["reset", "--quiet", "--"] + paths)
  }

  public func applyPatch(_ patch: String, reverse: Bool, toIndex: Bool) async throws {
    var arguments = ["apply", "--whitespace=nowarn"]
    if toIndex {
      arguments.append("--cached")
    }
    if reverse {
      arguments.append("-R")
    }
    arguments.append("-")
    try await runVoid(arguments, standardInput: Data(patch.utf8))
  }

  public func discardWorkingTree(paths: [String]) async throws {
    guard !paths.isEmpty else { return }
    try await runWithLiteralPaths(["restore", "--"] + paths)
  }

  public func deleteUntracked(paths: [String]) async throws {
    guard !paths.isEmpty else { return }
    try await runWithLiteralPaths(["clean", "-f", "--"] + paths)
  }

  public func ignoredPaths() async throws -> [String] {
    let result = try await run(
      ["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"],
      timeout: .seconds(60)
    )
    return result.standardOutputText.split(separator: "\0").map(String.init)
  }

  public func ignoreRules(for paths: [String]) async throws -> [String: IgnoreRule?] {
    guard !paths.isEmpty else { return [:] }
    var command = GitCommand.make(
      git: git,
      repository: repositoryRoot,
      arguments: ["check-ignore", "--stdin", "-z", "--verbose", "--non-matching"],
      timeout: .seconds(60)
    )
    command.standardInput = Data(paths.map { $0 + "\0" }.joined().utf8)
    let result = try await runner.run(command)
    // Exit 1 means no path matched a pattern; the records still list them.
    if result.exitCode != 1 { _ = try result.checkSuccess(of: command) }
    return IgnoreRule.parse(result.standardOutputText)
  }

  public func deleteIgnored(paths: [String]) async throws {
    // Build folders can be large; give the delete time.
    try await runWithLiteralPaths(
      ["clean", "-f", "-d", "-X", "--"] + paths, timeout: .seconds(300))
  }

  public func skipWorktreePaths() async throws -> [String] {
    let result = try await run(["ls-files", "-v", "-z"], timeout: .seconds(60))
    let root = repositoryRoot
    return result.standardOutputText.split(separator: "\0").compactMap { record in
      // `S <path>`: S marks the skip-worktree bit (lowercase s would be
      // assume-unchanged as well).
      guard record.hasPrefix("S ") || record.hasPrefix("s ") else { return nil }
      let path = String(record.dropFirst(2))
      return FileManager.default.fileExists(atPath: root.appending(path: path).path) ? path : nil
    }.sorted()
  }

  public func setSkipWorktree(paths: [String], skip: Bool) async throws {
    guard !paths.isEmpty else { return }
    try await runVoid(
      ["update-index", skip ? "--skip-worktree" : "--no-skip-worktree", "--"] + paths)
    guard skip else { return }
    // With sparse checkout on, git keeps the bit to its own rules and
    // silently leaves it off; say so rather than appear to have worked.
    let result = try await runWithLiteralPaths(["ls-files", "-v", "-z", "--"] + paths)
    let unset = result.standardOutputText.split(separator: "\0").filter {
      !($0.hasPrefix("S ") || $0.hasPrefix("s "))
    }
    if !unset.isEmpty { throw SkipWorktreeError.managedBySparseCheckout }
  }

  public func isTracked(path: String) async throws -> Bool {
    let result = try await runWithLiteralPaths(["ls-files", "-z", "--", path])
    return !result.standardOutput.isEmpty
  }

  public func commitFixup(for oid: ObjectID) async throws {
    try await runVoid(
      ["commit", "--fixup=\(oid.rawValue)"],
      extraEnvironment: ["GIT_EDITOR": "true"],
      timeout: .seconds(120)
    )
  }

  public func commit(message: String, options: CommitOptions) async throws {
    // Generous timeout: user hooks may run, and a signing agent may ask
    // for a passphrase.
    try await runVoid(
      ["commit", "-F", "-"] + options.arguments,
      standardInput: Data(message.utf8),
      timeout: .seconds(120)
    )
  }

  public func repositoryConfig() async throws -> RepositoryConfig {
    let command = GitCommand.make(
      git: git,
      repository: repositoryRoot,
      arguments: ["config", "--null", "--show-scope", "--get-regexp", RepositorySetting.pattern],
      timeout: .seconds(10)
    )
    let result = try await runner.run(command)
    // `git config --get-regexp` exits 1 when nothing matches.
    if result.exitCode == 1 { return RepositoryConfig() }
    return RepositoryConfig(
      entries: GitConfigEntry.parse(try result.checkSuccess(of: command).standardOutputText))
  }

  public func setRepositoryConfig(_ setting: RepositorySetting, to value: String?) async throws {
    guard let value else {
      let command = GitCommand.make(
        git: git,
        repository: repositoryRoot,
        arguments: ["config", "--local", "--unset-all", setting.rawValue],
        timeout: .seconds(10)
      )
      let result = try await runner.run(command)
      // Exit 5: nothing to unset, which is the state asked for.
      if result.exitCode != 5 { _ = try result.checkSuccess(of: command) }
      return
    }
    try await runVoid(["config", "--local", "--replace-all", setting.rawValue, value])
  }

  public func commitSigningConfiguration() async throws -> CommitSigningConfiguration {
    let command = GitCommand.make(
      git: git,
      repository: repositoryRoot,
      arguments: [
        "config", "--get-regexp", #"^(commit\.gpgsign|tag\.gpgsign|gpg\.format|user\.signingkey)$"#,
      ],
      timeout: .seconds(10)
    )
    let result = try await runner.run(command)
    // `git config --get-regexp` exits 1 when nothing matches.
    if result.exitCode == 1 { return CommitSigningConfiguration() }
    return CommitSigningConfiguration.parse(
      try result.checkSuccess(of: command).standardOutputText)
  }

  public func commitTemplate() async throws -> CommitTemplate? {
    guard let path = try await configValue("commit.template", path: true) else { return nil }
    // git reads a relative path from the directory it runs in, the root here.
    let url = path.hasPrefix("/") ? URL(filePath: path) : repositoryRoot.appending(path: path)
    let text = try await Task.detached { try String(contentsOf: url, encoding: .utf8) }.value
    // core.commentChar can be "auto"; git then picks a character per message.
    let commentCharacter =
      try await configValue("core.commentChar", path: false)
      .flatMap { $0.count == 1 ? $0.first : nil } ?? "#"
    return CommitTemplate.parse(text, path: path, commentCharacter: commentCharacter)
  }

  /// One config value, `nil` when unset (`git config --get` exits 1).
  private func configValue(_ key: String, path: Bool) async throws -> String? {
    let command = GitCommand.make(
      git: git,
      repository: repositoryRoot,
      arguments: ["config"] + (path ? ["--path"] : []) + ["--get", key],
      timeout: .seconds(10)
    )
    let result = try await runner.run(command)
    if result.exitCode == 1 { return nil }
    let value = try result.checkSuccess(of: command).standardOutputText
      .trimmingCharacters(in: .newlines)
    return value.isEmpty ? nil : value
  }

  public func reset(to target: ObjectID, mode: ResetMode) async throws {
    try await runVoid(["reset", "--\(mode.rawValue)", target.rawValue])
  }
}
