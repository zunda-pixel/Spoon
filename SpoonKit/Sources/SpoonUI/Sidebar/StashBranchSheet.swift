import Foundation

enum StashBranchSheet {
  /// "On main: Try a longer greeting" → "try-a-longer-greeting". git's own
  /// "WIP on main: 4ae2b1b subject" names suggest nothing, since the
  /// subject is the commit's, not the stash's.
  static func suggestedName(for message: String) -> String {
    guard message.hasPrefix("On "), let colon = message.firstIndex(of: ":") else { return "" }
    let words = message[message.index(after: colon)...].lowercased()
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    return words.prefix(6).joined(separator: "-")
  }

}
