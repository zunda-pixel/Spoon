import AppKit

/// Fast feedback while typing. Git still validates the reference when it
/// performs the operation, including filesystem-specific conflicts.
enum ReferenceName {
  enum Kind { case branch, tag, remote }

  static func error(for name: String, kind: Kind) -> String? {
    if name.isEmpty { return "Enter a name." }
    if kind == .branch && name == "HEAD" { return "Git reserves HEAD for the current checkout." }
    if name.hasPrefix("-") { return "A name can’t start with a dash." }
    if name.hasSuffix(".") { return "A name can’t end in a period." }
    if name.contains("..") || name.contains("@{") { return "A name can’t contain “..” or “@{”." }
    if name.utf8.contains(where: { $0 <= 32 || $0 == 127 || "~^:?*[\\".utf8.contains($0) }) {
      return "Remove spaces, control characters or any of ~ ^ : ? * [ \\"
    }
    for component in name.split(separator: "/", omittingEmptySubsequences: false) {
      if component.isEmpty { return "Use a single slash between name components." }
      if component.hasPrefix(".") { return "A name component can’t start with a period." }
      if component.hasSuffix(".lock") { return "A name component can’t end in “.lock”." }
    }
    return nil
  }

  static func available(_ name: String, among existing: some Sequence<String>) -> Bool {
    !existing.contains { $0 == name || $0.hasPrefix(name + "/") || name.hasPrefix($0 + "/") }
  }
}

extension InputField {
  /// Keep the message attached to the offending control for VoiceOver.
  func validateReference(
    _ kind: ReferenceName.Kind, among existing: some Sequence<String> = [String]()
  ) -> Bool {
    if let error = ReferenceName.error(for: value, kind: kind) {
      validationError = error
    } else if !ReferenceName.available(value, among: existing) {
      validationError = "This name conflicts with an existing name or folder."
    } else {
      validationError = nil
    }
    return validationError == nil
  }
}
