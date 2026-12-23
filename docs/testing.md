# Testing

## Automated test categories

`SpoonCoreTests` uses Swift Testing and is organized by responsibility:

- **Parsing and pure domain logic** — status, diff, log, ref, reflog, tag, and
  worktree parsers; file trees; diff patch construction; clone and rebase
  options; commit graph layout.
- **Command construction** — `SystemGitClientTests` and clone tests verify
  arguments, environment, stdin, timeouts, and error handling with
  `FakeCommandRunner`.
- **Repository integration** — `LiveGitTests`, `LiveRepositoryTests`, and
  `LiveSequencerTests` create temporary repositories through
  `LiveRepoFixture` and exercise the installed git executable.
- **Session behavior** — `RepositoryModelTests` verifies snapshot application,
  mutation refreshes, stores, and observable state transitions with fakes.
- **Services** — GitHub, AI provider, process runner, and repository watcher
  tests cover their isolated boundaries.

`SpoonUITests` builds AppKit controls on the main actor. `WorkspaceTests`
creates isolated repositories, exercises staging and conflict resolution
through the actual view controllers, then compares the Git index with the
working files. Cases include unstaging a rename, custom conflict marker
widths, binary conflicts, deletions and symbolic links. Other suites cover
keyboard and pointer selection, patch virtualization, list updates,
navigation, layouts, forms and rebase ordering.

`SpoonIntentTests` covers App Intent parameters and model behavior. Live AI
and live intent tests are opt-in and remain disabled during normal CI runs.

## Required local and CI checks

Run the same package checks as `.github/workflows/ci.yml`:

```sh
cd SpoonKit
swift build
swift test
cd ..
git diff --check
```

`Package.swift` enables strict memory safety, current concurrency features, and
treats all compiler warnings as errors. This compiler pass is the required
lint. When `swift-format` is available, run its lint mode as an additional
style check:

```sh
swift format lint --recursive Spoon SpoonKit/Sources SpoonKit/Tests
```

Tests that use a real repository must create it under a temporary directory,
set deterministic local git identity/configuration, and clean it up. They must
not read or modify the contributor's working repository.

## Manual smoke test

Use a disposable repository to verify desktop interactions, VoiceOver output
and external integrations before a release.

1. Use `open -a Spoon /path/to/repo` both before and after launching Spoon.
   Confirm that each folder reaches the intended window. Initialize and clone
   repositories, then check recent items and repository titles.
2. Stage and unstage files, hunks, and lines with pointer, Return, context
   menus, and drag and drop. Include a partially staged file selected on
   both sides of the index. Verify the result with `git diff` and
   `git diff --cached`. Check that cancelling discard leaves both intact.
   Include paths containing spaces, non-ASCII characters and literal
   wildcards. Verify that unrelated paths keep their contents.
3. Commit and amend; fetch, pull, push, and force-push-with-lease confirmation.
4. Browse history, file history, reflog, commit details, branches, tags,
   stashes, remotes, sparse checkout, and linked worktrees. Double-click
   between linked worktrees with different drafts and selections. Check
   sidebar visibility and column widths when returning to each tree.
5. Start a merge or interactive rebase that pauses. Verify conflict state and
   Continue, Skip, and Abort from both the banner and Repository menu.
   Resolve one text block and compare the working file and index before
   marking it resolved. For a modify/delete conflict check both choices.
6. Verify Repository and View menu shortcuts in more than one repository
   window. Disabled items must follow the focused window and busy/sequencer
   state.
7. With VoiceOver enabled, traverse the toolbar, Changes tree, diff headers and
   selectable lines, commit graph, sequencer banner, and sidebar. Confirm
   labels, status values, grouping, and reading order; no state may rely on
   color alone.
8. Check light and dark appearances, Increased Contrast, Reduce Transparency,
   and keyboard-only navigation.
9. If configured, sync GitHub PRs and run Claude Code/Codex commit generation.
   Confirm failures do not block local git workflows.
