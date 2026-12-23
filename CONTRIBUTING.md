# Contributing to Spoon

## Prerequisites

- macOS 27 or later
- Xcode 27.1 or later with Swift 6.4
- System `git`
- Optional `gh`, `claude`, and `codex` CLIs for their integrations

## Development workflow

1. Create a focused branch and keep changes scoped to one concern.
2. Open `Spoon.xcodeproj` for app work. Package code lives in `SpoonKit`.
3. Preserve the separation between `SpoonCore` domain/process code and
   `SpoonUI` presentation code.
4. Add deterministic tests for parsers, command construction, model state,
   and bug fixes. Use live tests only when behavior requires a real repository.
5. Run the checks below before opening a pull request.

```sh
cd SpoonKit
swift build
swift test
cd ..
git diff --check
```

The package treats Swift compiler warnings as errors. If `swift-format` is
installed, lint changed Swift files without rewriting unrelated code:

```sh
swift format lint --recursive Spoon SpoonKit/Sources SpoonKit/Tests
```

## Code and UI expectations

- Use Swift concurrency and isolation explicitly; `RepositoryModel` and UI
  state are main-actor isolated, while `SystemGitClient` serializes git access.
- Keep public API additions intentional. Prefer internal access for app-only
  implementation details and document public domain contracts.
- Use semantic AppKit fonts, colors, and materials. Follow the
  [AppKit layout notes](docs/appkit-layout.md) for update and selection behavior.
- Every icon-only action needs a useful VoiceOver label and hint. State must not
  be communicated by color alone, and pointer actions need a menu or keyboard
  equivalent.
- Use destructive roles and confirmation where an operation cannot be undone.
- Do not include debug logging, generated build products, credentials, or
  unresolved TODOs in a pull request.

See [docs/architecture.md](docs/architecture.md) and
[docs/testing.md](docs/testing.md) for more detail.
