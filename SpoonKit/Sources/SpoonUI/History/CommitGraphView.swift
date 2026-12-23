import AppKit
import SpoonCore

/// Flipped to match NSTableView. Line ends touch both edges of each cell,
/// including on Retina displays, so lanes continue through adjacent rows.
final class CommitGraphView: NSView {
  private let graph: GraphRow
  private let laneSpacing: CGFloat
  private static let palette: [NSColor] = [
    .systemBlue, .systemPurple, .systemGreen, .systemOrange, .systemPink, .systemTeal,
    .systemIndigo, .systemBrown,
  ]

  // Use one scale for the whole walk, including rows whose lanes fan
  // out or merge. Keep both edge dots inside the available drawing area.
  static func spacing(lanes: Int) -> CGFloat {
    min(12, 108 / CGFloat(max(1, lanes - 1)))
  }

  init(_ graph: GraphRow, laneSpacing: CGFloat) {
    self.graph = graph
    self.laneSpacing = laneSpacing
    super.init(frame: .zero)
    setAccessibilityElement(false)
    sized(width: ceil(12 + CGFloat(max(graph.laneCount - 1, 0)) * laneSpacing), height: 42)
  }

  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    func point(_ lane: Int, _ y: CGFloat) -> NSPoint {
      NSPoint(x: 6 + CGFloat(lane) * laneSpacing, y: y)
    }
    func color(_ lane: Int) -> NSColor { Self.palette[lane % Self.palette.count] }
    let dot = point(graph.lane, bounds.midY)
    for edge in graph.edges {
      let path = NSBezierPath()
      let lane: Int
      switch edge {
      case .pass(let from, let to):
        path.move(to: point(from, 0))
        path.line(to: point(to, bounds.height))
        lane = from
      case .intoCommit(let from):
        path.move(to: point(from, 0))
        path.line(to: dot)
        lane = from
      case .outOfCommit(let to):
        path.move(to: dot)
        path.line(to: point(to, bounds.height))
        lane = to
      }
      color(lane).setStroke()
      path.lineWidth = 1.5
      path.stroke()
    }
    color(graph.lane).setFill()
    NSBezierPath(ovalIn: NSRect(x: dot.x - 3.5, y: dot.y - 3.5, width: 7, height: 7)).fill()
  }
}

extension HistoryReferenceLabel {
  var descriptionText: String {
    let kindName =
      switch kind {
      case .localBranch: isCheckedOutInWorktree ? "Worktree branch" : "Branch"
      case .remoteBranch: "Remote branch"
      case .worktree: "Worktree"
      case .tag: "Tag"
      case .stash: "Stash"
      }
    return "\(isCurrent ? "Current " : "")\(kindName) \(name)"
      + (syncedUpstream.map { ", same as \($0)" } ?? "")
  }

  var symbolName: String {
    switch kind {
    case .localBranch: isCheckedOutInWorktree ? "folder" : "arrow.trianglehead.branch"
    case .remoteBranch: "network"
    case .worktree: "folder"
    case .tag: "tag"
    case .stash: "tray.full"
    }
  }
}
