/// Git uses C-style quoting for paths containing control characters,
/// double quotes or backslashes, even with core.quotePath disabled.
enum GitDiffPath {
  /// Binary patches, empty files and mode changes have no ---/+++ lines.
  /// Unless a rename/copy follows, the two names are identical with equal
  /// length prefixes. Splitting in the middle also handles " b/" in a name.
  static func fromHeader(_ pair: Substring) -> String? {
    let bytes = pair.utf8
    guard bytes.count % 2 == 1 else { return nil }
    let split = bytes.index(bytes.startIndex, offsetBy: bytes.count / 2)
    guard bytes[split] == UInt8(ascii: " ") else { return nil }
    let old = decode(String(decoding: bytes[..<split], as: UTF8.self))
    let new = decode(String(decoding: bytes[bytes.index(after: split)...], as: UTF8.self))
    if old == new { return new }  // diff.noPrefix
    guard old.dropFirst().first == "/", new.dropFirst().first == "/",
      old.dropFirst(2) == new.dropFirst(2)
    else { return nil }
    return String(new.dropFirst(2))
  }

  /// Git appends a tab separator to unquoted ---/+++ paths containing spaces.
  static func file(_ value: String, prefix: String) -> String {
    let path = decode(value.hasSuffix("\t") ? String(value.dropLast()) : value)
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
  }

  static func decode(_ value: String) -> String {
    guard value.first == "\"", value.last == "\"" else { return value }
    var result = [UInt8]()
    var bytes = value.utf8.dropFirst().dropLast().makeIterator()
    while let byte = bytes.next() {
      guard byte == 92 else {
        result.append(byte)
        continue
      }
      guard let escaped = bytes.next() else { return value }
      switch escaped {
      case 34, 92: result.append(escaped)
      case 97: result.append(7)
      case 98: result.append(8)
      case 116: result.append(9)
      case 110: result.append(10)
      case 118: result.append(11)
      case 102: result.append(12)
      case 114: result.append(13)
      case 48...51:
        guard let a = bytes.next(), let b = bytes.next(), (48...55).contains(a),
          (48...55).contains(b)
        else { return value }
        result.append((escaped - 48) * 64 + (a - 48) * 8 + (b - 48))
      default: return value
      }
    }
    return String(decoding: result, as: UTF8.self)
  }

  /// Quote both sides of a generated patch so that a tab or newline in a
  /// selected filename cannot be interpreted as part of the patch itself.
  ///
  /// An added file's patch creates it unless `creatingFile` is false, for a
  /// patch that edits the file where it already exists.
  static func patchHeader(for file: FileDiff, creatingFile: Bool = true) -> String {
    let new = encode("b/" + file.path)
    if file.kind == .added {
      let old = encode("a/" + file.path)
      guard creatingFile else { return "diff --git \(old) \(new)\n--- \(old)\n+++ \(new)\n" }
      let mode = file.newMode ?? "100644"
      return "diff --git \(old) \(new)\nnew file mode \(mode)\n--- /dev/null\n+++ \(new)\n"
    }
    let old = encode("a/" + (file.oldPath ?? file.path))
    return "diff --git \(old) \(new)\n--- \(old)\n+++ \(new)\n"
  }

  private static func encode(_ path: String) -> String {
    guard path.utf8.contains(where: { $0 <= 32 || $0 == 34 || $0 == 92 || $0 == 127 }) else {
      return path
    }
    var result = "\""
    for scalar in path.unicodeScalars {
      switch scalar.value {
      case 34, 92:
        result += "\\"
        result.unicodeScalars.append(scalar)
      case 0...31, 127:
        let octal = String(scalar.value, radix: 8)
        result += "\\" + String(repeating: "0", count: 3 - octal.count) + octal
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    return result + "\""
  }
}
