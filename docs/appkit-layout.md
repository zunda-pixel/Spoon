# AppKit layout and updates

## Windows and columns

Each repository tab has a native toolbar and an `NSSplitViewController`.
The source list can extend behind the title bar. Its interactive controls
and both content columns use the safe area. When restoring divider positions,
lay out the sidebar before positioning the second divider. The positions are
in the split view’s coordinate system, which can differ from those of a
column’s wrapped view.

`WindowChrome` uses the optional toolbar and tab bar classes supplied by
[ApplePrivateAPI](https://github.com/zunda-pixel/ApplePrivateAPI). It reads
visible frame geometry to keep the progress bar below the native controls.
It never changes the views that AppKit owns. If a class or the frame view
is unavailable, the public `NSWindow.contentLayoutRect` bounds the result.

`column` and `row` configure `NSStackView`. A column uses leading alignment
and optional equal-width constraints so child controls can truncate while
scroll views fill their column. AppKit aligns controls by their alignment
rectangles. A label’s frame can extend beyond its alignment rectangle.
`WrappingLayout` measures control groups and moves whole groups to the next
line when space runs out.

## Observation and selection

`trackUI` records observable properties accessed during an update. Observation
notifies before a write, so the helper refreshes on the next main-actor turn
and records the next set of dependencies. Capture the owner weakly. Keep
structural refreshes separate from selection updates and field editing.

`WorkspaceController` replaces a child controller only when its destination
changes. `ListPane` and `OutlinePane` suppress selection callbacks while
restoring rows after a reload. Controllers map stable file, revision, and
reference identities to the current rows. The same path can appear twice
in Changes, so its identity includes the side of the index.

`OutlinePane` uses `NSTableCellView` for expandable rows so AppKit centers
the disclosure image at each row’s actual height. Group headings scroll
with the files. When a commit’s tags arrive, the detail view adds them
to the existing metadata row to preserve any selection in the commit ID.

`FormSheet` attaches to the window that started the action. It rechecks
validation on submission and cancels a previous read when a new one starts.
A cancelled read cannot install stale results, even if its Git subprocess
already finished. Destructive actions have no Return shortcut.

## History and patches

History uses a view-based `NSTableView`. The last row requests another page.
Each graph row draws its own edges and node with `NSBezierPath`. Rows share
a lane spacing so adjacent edges meet even in wide histories.

`PatchScrollView` stores block heights and a file-header index. A binary
search locates the first visible block. Only nearby hunks have text views.
A file header remains visible until the next file reaches it. Large patches
start with their hunks collapsed. Untracked text previews stop at 2 MiB
or 50,000 lines and indicate when staging will include more content.
Symbolic links show the path stored by Git, including links whose targets
are missing.

Each `HunkView` draws a gutter next to selectable TextKit content. Gutter
selection uses a file ID, hunk ID, anchor and offsets. Shift extends across
changed lines and Command toggles them. With the gutter focused, arrow keys
move between changes, Space selects, Return applies the selection in that
hunk and Escape clears it. Hunks with missing-newline markers support
whole-hunk staging only. Word highlighting runs away from the main actor
and is cancelled when the hunk disappears.
