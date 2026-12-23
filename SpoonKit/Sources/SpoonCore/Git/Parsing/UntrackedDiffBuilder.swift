import Foundation

enum UntrackedDiffBuilder {
  static let maximumBytes = 2 * 1024 * 1024
  static let maximumLines = 50_000

  static func make(path: String, data: Data) -> FileDiff {
    if data.prefix(8192).contains(0) {
      return FileDiff(path: path, kind: .added, isBinary: true)
    }

    guard !data.isEmpty else { return FileDiff(path: path, kind: .added) }
    // Git splits on LF bytes. Splitting String would treat CRLF as a
    // single Character and coalesce consecutive lines.
    let bytes = data.prefix(maximumBytes)
    let lf = UInt8(ascii: "\n")
    var lines = bytes.split(
      separator: lf, maxSplits: maximumLines, omittingEmptySubsequences: false)
    if lines.last?.isEmpty == true { lines.removeLast() }
    let truncated = data.count > maximumBytes || lines.count > maximumLines
    if lines.count > maximumLines { lines.removeLast() }

    var diffLines = lines.enumerated().map { index, line in
      DiffLine(kind: .addition, text: String(decoding: line, as: UTF8.self), newLine: index + 1)
    }
    if !truncated, bytes.last != lf {
      diffLines.append(DiffLine(kind: .noNewlineMarker, text: "\\ No newline at end of file"))
    }
    let hunk = Hunk(
      header: "@@ -0,0 +1,\(lines.count) @@",
      oldStart: 0,
      oldCount: 0,
      newStart: 1,
      newCount: lines.count,
      lines: diffLines
    )
    return FileDiff(path: path, kind: .added, isTruncated: truncated, hunks: [hunk])
  }
}
