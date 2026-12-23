# Spoon

A native AppKit Git client for macOS 27 or later, with optional AI commit messages.

![Spoon](docs/screenshot.png)

## Features

- **Changes** — files shown as a directory tree (collapsible, single-child
  chains folded). Stage / unstage whole files, hunks, or individually
  selected lines — in both directions (line-level unstage on staged diffs).
  Select files with ⌘ or ⇧ and press Return, double-click, or drag between
  Staged and Modified. If the selection spans both areas, Return asks which
  group to move. Click the diff gutter to select lines. Shift extends the
  selection and Command toggles individual changes.
- **History** — commit graph with infinite scroll; commit details show the
  full patch. Search by message, author or code, inspect the reflog, compare
  branch versions, or follow a line from blame to its history.
- **Interactive rebase** — pick / squash / drop / edit with drag-to-reorder,
  from a commit's context menu, plus cherry-pick and revert. Conflicts and
  edit stops show a banner with Continue / Skip / Abort.
- **Branches** — create (from HEAD or any branch), delete, rename, and check
  out branches (or any commit, detached); merge or squash-merge a branch
  into the current one; check out a remote branch as a local tracking
  branch; link a branch to its own worktree (add / switch in the current
  window / remove).
- **Tags** — list in the sidebar, tag any commit (lightweight or annotated),
  push to remotes, and delete locally or remotely.
- **Stashes** — save (including untracked files), browse a stash's diff,
  apply, pop, or drop it.
- **Clone** — clone over https / ssh from the Welcome screen with live
  progress, or create a new repository in a new folder.
- **Remotes and storage** — add, edit, and remove remotes; fetch partial-clone
  objects when supported, manage submodules, and configure sparse checkout.
- **Pull requests** — branches display their open GitHub PR with review and
  CI status; a PR list and detail view come from the GitHub GraphQL API.
- **AI** — generate commit messages with Claude Code or Codex, running the
  CLIs you already have installed.
- **Shortcuts** — App Intents for “Open Repository” and “Stash Changes”.
- **Conflict resolution** — inspect both versions and the common ancestor
  when present. Keep either side or both for each conflict, review the file,
  then mark it resolved.
- **Windows and tabs** — open repositories from Finder or the File menu.
  Switching linked worktrees keeps a separate draft and selection for each.
  Changes on disk refresh automatically via FSEvents.
- **Repository settings** — configure identity, signing, pull strategy,
  recorded resolutions and blame defaults for the current repository.

## Spoon vs Fork

How Spoon compares to [Fork](https://git-fork.com) (“—” means not
available, to our knowledge).

| Feature | Fork | Spoon |
|---|:-:|:-:|
| Fetch / pull / push | ✅ | ✅ |
| Commit & amend | ✅ | ✅ |
| Stage / unstage line-by-line | ✅ | ✅ |
| Discard selected lines | ✅ | ✅ |
| Commit graph / history | ✅ | ✅ |
| Clone / add / recent repositories | ✅ | ✅ |
| Branches: create / delete | ✅ | ✅ |
| Branch rename / branch from branch | ✅ | ✅ |
| Switch branch or revision | ✅ | ✅ |
| Tags | ✅ | ✅ |
| Worktrees linked to branches | ✅ | ✅ |
| Interactive rebase | ✅ | ✅ |
| Cherry-pick / revert | ✅ | ✅ |
| Merge | ✅ | ✅ |
| Merge conflict resolving | ✅ built-in resolver | ✅ (per-conflict choices and whole-file resolution) |
| Stashes | ✅ | ✅ (incl. diff browsing) |
| Submodules | ✅ | ✅ |
| Git-flow | ✅ | — |
| Git LFS | ✅ | — |
| GPG signing | ✅ | ✅ |
| Blame / file history | ✅ | ✅ |
| Reflog | ✅ | ✅ |
| Image diffs / side-by-side diff | ✅ | Image previews, unified text patches |
| GitHub integration | Notifications | PR badges on branches, PR list & details (CI + reviews) |
| AI commit messages (Claude Code / Codex) | ✅ | ✅ |
| AI branch review (Claude Code / Codex) | ✅ | — |
| Shortcuts / App Intents | — | ✅ |

## Using Spoon

Open a folder from Finder, drag it onto Spoon in the Dock, or run
`open -a Spoon /path/to/repository`. Use ⌘1 for Changes, ⌘2 for History,
⌘3 for Reflog and ⌘4 for Pull Requests when available. ⌘T opens a new
tab and ⌃⌘S toggles the sidebar. ⌘Return commits the staged changes.

Spoon uses the installed Git executable. Some commands, such as history
rewriting, branch replay and storage maintenance, depend on its version.
Text diffs use a unified view. Git LFS management, Git-flow helpers, and
a hooks editor are outside the current feature set.

## Requirements

- macOS 27 or later
- `git` (Xcode Command Line Tools are enough)
- To build from source: Xcode 27.1 or later with Swift 6.4
- Optional, for the matching features:
  - [`gh`](https://cli.github.com) — GitHub authentication for PR sync
  - [`claude`](https://claude.com/claude-code) and/or `codex` — AI commit
    messages

## Building

Open `Spoon.xcodeproj` with Xcode 27.1 or later and run the **Spoon** scheme.

SpoonUI uses the `AppKitPrivate` product from
[ApplePrivateAPI](https://github.com/zunda-pixel/ApplePrivateAPI) to position
the progress indicator below the toolbar and tab bar. These private classes
can change or disappear between macOS releases. Spoon falls back to AppKit’s
public content layout rectangle. Private APIs can affect App Store review.

Run the same package checks as CI with the following commands.

```sh
cd SpoonKit
swift build
swift test
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the contribution workflow,
[docs/architecture.md](docs/architecture.md) for the code structure, and
[docs/testing.md](docs/testing.md) for test categories and manual smoke checks.

## License

[Apache License 2.0](LICENSE)
