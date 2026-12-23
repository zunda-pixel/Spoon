import AppKit
import SpoonCore
import UniformTypeIdentifiers

/// Reads both sides of a binary file diff so images can be shown instead of
/// "Binary file".
@MainActor
struct DiffImageLoader {
  /// The versions to try for each side, in order; empty when that side has
  /// no file (e.g. the old side of an added file).
  struct Versions {
    var old: [FileVersion]
    var new: [FileVersion]
  }

  let model: RepositoryModel
  let versions: (FileDiff) -> Versions

  /// Whether `diff` is a binary file the preview can try to show.
  static func isImage(_ diff: FileDiff) -> Bool {
    guard diff.isBinary else { return false }
    let fileExtension = (diff.path as NSString).pathExtension
    return UTType(filenameExtension: fileExtension)?.conforms(to: .image) == true
  }

  /// Versions for a diff between two revisions; the old revision is `nil`
  /// for a root commit.
  static func revisions(
    model: RepositoryModel, old: String?, new: String
  ) -> DiffImageLoader {
    DiffImageLoader(model: model) { diff in
      Versions(
        old: diff.kind == .added ? [] : old.map { [.revision($0)] } ?? [],
        new: diff.kind == .deleted ? [] : [.revision(new)]
      )
    }
  }

  func load(_ diff: FileDiff) async -> ImageDiffSides {
    let versions = versions(diff)
    async let old = image(path: diff.oldPath ?? diff.path, candidates: versions.old)
    async let new = image(path: diff.path, candidates: versions.new)
    return await ImageDiffSides(old: old, new: new)
  }

  private func image(path: String, candidates: [FileVersion]) async -> ImageDiffSide? {
    guard !candidates.isEmpty else { return nil }
    for version in candidates {
      guard !Task.isCancelled else { return nil }
      guard let data = try? await model.fileContents(path: path, at: version) else { continue }
      guard !Task.isCancelled else { return nil }
      guard let image = NSImage(data: data), image.isValid else { return .unreadable }
      return .image(image, byteCount: data.count)
    }
    return .unreadable
  }
}

enum ImageDiffSide {
  case image(NSImage, byteCount: Int)
  /// The file exists on this side but could not be read or decoded.
  case unreadable
}

struct ImageDiffSides {
  var old: ImageDiffSide?
  var new: ImageDiffSide?
}
