import Testing

@testable import SpoonUI

struct ReferenceNameTests {
  @Test func rejectMalformedBranchAndTagNames() {
    let invalid = [
      "", "-force", "topic with spaces", "feature//empty", "/missing", "unfinished/", "a\tb",
      ".hidden", "one/.hidden", "topic.lock", "topic.lock/child", "foo..bar", "foo.",
      "a@{b", "a:b", "name?", "a~b", "a*b", "a[b", "a\\b", "a^b", "control\u{7f}",
    ]
    for value in invalid {
      #expect(ReferenceName.error(for: value, kind: .branch) != nil)
      #expect(ReferenceName.error(for: value, kind: .tag) != nil)
    }
    #expect(ReferenceName.error(for: "HEAD", kind: .branch) != nil)
    #expect(ReferenceName.error(for: "feature/日本語", kind: .branch) == nil)
    #expect(ReferenceName.error(for: "v2.0-beta.1", kind: .tag) == nil)
  }

  @Test func branchNamesAndDirectoryNamesCannotCollide() {
    let existing = ["main", "feature/ui"]
    #expect(!ReferenceName.available("main", among: existing))
    #expect(!ReferenceName.available("main/ui", among: existing))
    #expect(!ReferenceName.available("feature", among: existing))
    #expect(ReferenceName.available("maint", among: existing))
    #expect(ReferenceName.available("feature/ui2", among: existing))
  }
}
