# Architecture

Spoon is a macOS AppKit app backed by the `SpoonKit` Swift package. The package
separates repository behavior (`SpoonCore`), App Intents (`SpoonIntent`), and
presentation (`SpoonUI`). The app target starts `NSApplication` and retains the app delegate.

## Git domain and process boundary

`GitClient.swift` divides repository behavior into focused, `Sendable`
protocols:

- `GitCapabilityClient`
- `GitWorkingTreeClient`
- `GitHistoryClient`
- `GitBranchClient`
- `GitRemoteClient`
- `GitTagClient`
- `GitWorktreeClient`
- `GitSparseCheckoutClient`
- `GitSequencerClient`
- `GitReviewClient`
- `GitStashClient`

`GitClient` remains the aggregate protocol used by the current model, services,
and test doubles. `GitRepositoryLifecycle` handles discovery, initialization,
and clone operations that do not require an already-open repository client.

`SystemGitClient` is one actor per repository. It owns the git executable,
repository root and command runner. Git reads can overlap across suspension
points. The repository model guards against starting another mutation while
one is running. Shared execution helpers stay in
`SystemGitClient.swift`, while domain conformances are split into
`SystemGitClient+WorkingTree.swift`, `+History`, `+Branch`, `+Remote`, `+Tag`,
`+Worktree`, `+SparseCheckout`, `+Sequencer`, `+Review`, and `+Stash`.
Lifecycle convenience APIs are in `+Lifecycle`.

Commands that act on selected filenames use `runWithLiteralPaths` so Git
does not expand a name such as `*.txt`. Code search still accepts patterns.
A staged rename includes both paths when previewed or unstaged. Stash rows
are identified by commit ID. Pop, drop and branch check the current stack
position against that ID before removing an entry.

Parsers convert machine-oriented Git output into domain models. Patch
parsing and construction preserve quoted paths and CRLF line endings.
Conflict parsing reads each file’s `conflict-marker-size` attribute.
The model checks for unresolved blocks before staging. Binary conflicts
and deletions have explicit whole-file choices.

## Repository state and stores

`RepositoryModel` is the main-actor facade for one repository or linked worktree. Its
extensions group refresh, history, diffs, mutations, sequencer, PR, AI, and
watching behavior instead of growing one monolithic type.

`RepositoryGitSnapshot` loads independent git reads concurrently, then applies
the complete snapshot atomically. A failed read does not leave the model with a
partially updated combination of status, branches, remotes, stashes, tags,
worktrees, and sequencer state. Applying a snapshot also rebuilds the cached
Changes directory trees.

Longer-lived feature state is delegated to focused stores:

- `HistoryStore` owns history pagination, graph rows, and history errors.
- `PullRequestStore` owns GitHub synchronization, cached snapshots, and
  branch-to-PR linking. GitHub failures do not replace local git state.
- `AIStore` owns provider registration, activity, and coding-agent errors.

`RepositoryModel` exposes the UI-facing values and operations while preserving
store ownership. `RepoWatcher` feeds filesystem changes back into `refresh`.
The watcher skips events during mutations. Refresh requests that arrive
during a read share a subsequent pass.

## Windows and navigation

`SpoonAppDelegate` owns the app model, the main menu, and one
`RepositoryWindowController` per window or native tab. It queues folders
delivered to `application(_:open:)` before launch finishes. Finder opens,
command-line paths and App Intents all reach the same repository opener.

`RepositoryWindowController` attaches a `WorkspaceController` after loading
local Git state. Its cache holds at most six repository models and their
navigation states. A worktree switch retains the draft and selection for
each worktree, shares sidebar expansion, and moves file watching to the
active model. Closing the window stops its watchers.

Each `RepositoryContext` joins a model to a `RepositoryNavigationState`
and refers weakly to its window controller. The native split view has
three columns.

1. `SidebarController` shows the workspace, branches, stashes, remotes,
   submodules and tags in an `NSOutlineView`.
2. The content column owns operation banners and the selected list or
   workspace. Remotes and stashes use the full remaining width.
3. The detail column shows selected changes, a commit or a pull request.

`RepositorySheets.swift` routes presentation requests to document-modal
AppKit panels. `RepositoryToolbar` owns common actions. `SpoonCommands`
resolves and validates menu actions against the key window at invocation
time. Read the [AppKit layout notes](appkit-layout.md) for observation,
selection and scrolling behavior.

## Dependency direction

`SpoonUI` depends on `SpoonCore`; `SpoonCore` does not import `SpoonUI`.
Infrastructure implementations conform to domain protocols, and tests inject
fake command runners or fake git clients. App-only navigation and presentation
types remain internal unless another target genuinely needs them.
