import AppKit
import SpoonCore

final class CommitController: RepositoryController {
  let oid: ObjectID
  private let embedded: Bool
  private let host = ContentHost()
  private var operation: Task<Void, Never>?

  init(_ context: RepositoryContext, oid: ObjectID, embedded: Bool = false) {
    self.oid = oid
    self.embedded = embedded
    super.init(context)
  }

  deinit { operation?.cancel() }

  override func loadView() {
    view = host
    trackUI { [weak self] in
      guard let self else { return }
      _ = self.model.diffOptions
      self.reload()
    }
  }

  private func reload() {
    operation?.cancel()
    host.content = centered(spinner())
    operation = Task { [weak self, model, oid] in
      do {
        let detail = try await model.commitDetail(oid)
        guard !Task.isCancelled, let metadata = self?.display(detail) else { return }
        let position = await model.describe(oid)
        guard !Task.isCancelled else { return }
        let tags = await model.verifiedTags(at: oid)
        guard !Task.isCancelled else { return }
        self?.appendReferences(to: metadata, position: position, tags: tags)
      } catch {
        guard !Task.isCancelled else { return }
        self?.host.content = placeholder(
          "Could Not Load Commit", error.localizedDescription, symbol: "exclamationmark.triangle")
      }
    }
  }

  private func display(_ detail: CommitDetail) -> WrappingLayout {
    let commit = detail.commit
    let viewer = DiffPane(context)
    viewer.patch.fileActions = { [weak self] menu, file in self?.actions(menu, file, commit: commit)
    }
    viewer.show(
      detail.diffs,
      loader: .revisions(model: model, old: commit.parents.first?.rawValue, new: commit.id))
    let subject = label(commit.subject, .headline, wrap: true)
    subject.maximumNumberOfLines = 3
    subject.isSelectable = true
    subject.toolTip = detail.fullMessage
    let copy = iconButton("Copy Commit ID", "doc.on.doc") { copyText(commit.id) }
    copy.controlSize = .small
    let metadata = makeMetadata(detail)
    let header = column([row([subject.flexible(), copy]), metadata], spacing: 5)
    let message = String(detail.fullMessage.dropFirst(commit.subject.count)).trimmed
    if !message.isEmpty {
      let body = note(message)
      body.maximumNumberOfLines = 8
      body.isSelectable = true
      body.toolTip = message
      header.addArrangedSubview(body)
    }
    host.content = column([header.inset(12), divider(), viewer.flexible(.vertical)], spacing: 0)
    return metadata
  }

  private func item(_ value: String) -> NSTextField {
    label(value, .caption1, color: .secondaryLabelColor)
  }

  private func makeMetadata(_ detail: CommitDetail) -> WrappingLayout {
    let commit = detail.commit
    let hash = item(commit.oid.shortened).help(commit.id)
    hash.isSelectable = true
    hash.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    var info: [NSView] = [
      hash, item(commit.authorName).help(commit.authorEmail), item(commit.committedAt.formatted()),
    ]
    if commit.isMerge {
      info.append(row([icon("arrow.triangle.merge"), item("Merge")], spacing: 3))
    }
    if let signature = detail.signature { info.append(signature.badge()) }
    return WrappingLayout(info)
  }

  // Keep the hash field and its text selection intact when tag lookups finish.
  private func appendReferences(
    to metadata: WrappingLayout, position: CommitDescription?,
    tags: [(tag: Tag, signature: CommitSignature)]
  ) {
    var info: [NSView] = []
    if let position {
      if let tag = position.nearestTag {
        let text = position.commitsSinceTag == 0 ? tag : "\(tag) + \(position.commitsSinceTag)"
        info.append(row([icon("tag", style: .caption1), item(text)], spacing: 3))
      }
      if let released = position.firstContainingTag,
        released != position.nearestTag || position.commitsSinceTag != 0
      {
        info.append(
          row([icon("shippingbox", style: .caption1), item("In \(released)")], spacing: 3))
      }
    }
    for (tag, signature) in tags { info.append(signature.badge(subject: "Tag \(tag.name)")) }
    guard !info.isEmpty else { return }
    for view in info { metadata.addSubview(view) }
    metadata.invalidateIntrinsicContentSize()
    metadata.needsLayout = true
  }

  private func actions(_ menu: NSMenu, _ file: FileDiff, commit: Commit) {
    if !embedded {
      menu.command("Show File History…") { [navigation] in
        navigation.present(.fileHistory(path: file.path))
      }
      if FileManager.default.fileExists(
        atPath: model.repository.rootURL.appending(path: file.path).path(percentEncoded: false))
      {
        menu.command("Blame…") { [navigation] in navigation.present(.blame(path: file.path)) }
      }
      menu.separate()
    }
    func restore(_ path: String, from revision: ObjectID, deleting: Bool, before: Bool) {
      let operation = deleting ? "Delete from Working Tree, as" : "Restore Version from"
      let source = before ? "Before This Commit" : (deleting ? "in This Commit" : "This Commit")
      menu.command("\(operation) \(source)…", enabled: context.canMutate) { [weak self] in
        guard let self else { return }
        let title =
          deleting
          ? "Delete \(path) from the working tree?" : "Restore \(path) from \(revision.shortened)?"
        self.view.hostWindow?.confirm(
          title,
          "Uncommitted changes to \(path) will be replaced. The index is unchanged, so the result appears as an unstaged change.",
          action: deleting ? "Delete File" : "Restore File"
        ) { [model = self.model] in
          Task { await model.restoreFile(path: path, from: revision) }
        }
      }
    }
    restore(file.path, from: commit.oid, deleting: file.kind == .deleted, before: false)
    if let parent = commit.parents.first {
      restore(file.oldPath ?? file.path, from: parent, deleting: file.kind == .added, before: true)
    }
  }
}

extension CommitSignature {
  @MainActor
  func badge(subject: String? = nil) -> NSView {
    let title =
      switch status {
      case .good: "Verified"
      case .goodUntrusted: "Signed (unknown trust)"
      case .expiredSignature: "Signature expired"
      case .expiredKey: "Signed with expired key"
      case .revokedKey: "Signed with revoked key"
      case .bad: "Bad signature"
      case .unverifiable: "Signed (can’t verify)"
      }
    let symbol: String
    let color: NSColor
    switch status {
    case .good:
      symbol = "checkmark.seal.fill"
      color = .systemGreen
    case .goodUntrusted, .expiredSignature, .expiredKey:
      symbol = "checkmark.seal"
      color = .secondaryLabelColor
    case .unverifiable:
      symbol = "questionmark.diamond"
      color = .secondaryLabelColor
    case .revokedKey, .bad:
      symbol = "xmark.seal.fill"
      color = .systemRed
    }
    var details = [signer.map { "Signer: \($0)" }, key.map { "Key: \($0)" }].compactMap { $0 }
    if status == .unverifiable {
      details.append("Git could not check this signature. For SSH, set gpg.ssh.allowedSignersFile.")
    }
    let text = subject.map { "\($0) · \(title)" } ?? title
    let badge = row(
      [icon(symbol, color: color, style: .caption1), label(text, .caption1, color: color)],
      spacing: 3)
    return badge.help(details.isEmpty ? text : details.joined(separator: "\n"))
  }
}
