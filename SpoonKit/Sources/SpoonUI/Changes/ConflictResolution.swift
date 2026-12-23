import SpoonCore

extension FileStatusEntry.ConflictSide {
  /// What this side means for the operation in progress. During a rebase,
  /// git's "ours" is the branch being rebased onto and "theirs" is the
  /// commit being replayed, the reverse of a merge.
  func displayName(during kind: SequencerState.Kind?) -> String {
    switch (self, kind) {
    case (.ours, .rebase): "Upstream Version (Ours)"
    case (.theirs, .rebase): "Your Commit’s Version (Theirs)"
    case (.ours, _): "Current Branch Version (Ours)"
    case (.theirs, _): "Incoming Version (Theirs)"
    }
  }

  /// A short name for buttons that pick this side.
  func shortName(during kind: SequencerState.Kind?) -> String {
    switch (self, kind) {
    case (.ours, .rebase): "Upstream"
    case (.theirs, .rebase): "Your Commit"
    case (.ours, _): "Current"
    case (.theirs, _): "Incoming"
    }
  }
}
