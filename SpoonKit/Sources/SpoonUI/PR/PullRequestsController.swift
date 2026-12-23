import AppKit
import SpoonCore

extension PullRequest {
  var reviewLabel: String {
    switch reviewDecision {
    case .approved: "Approved"
    case .changesRequested: "Changes requested"
    case .reviewRequired: "Review required"
    case nil: "No reviews"
    }
  }

  var checksLabel: String {
    guard let checksState else { return "No checks" }
    return checksState.isFailure
      ? "Checks failing" : checksState.isRunning ? "Checks running" : "Checks passing"
  }

  @MainActor
  func open() {
    if let url = URL(string: url) { NSWorkspace.shared.open(url) }
  }

  @MainActor
  func badge() -> NSView {
    let status = checksState.map {
      $0.isFailure ? "xmark.circle.fill" : $0.isRunning ? "hourglass" : "checkmark.circle.fill"
    }
    let button = ActionButton("#\(number)", symbol: status) { open() }
    button.isBordered = false
    button.controlSize = .small
    button.imageHugsTitle = true
    button.font = .preferredFont(forTextStyle: .caption1)
    button.contentTintColor =
      checksState?.isFailure == true
      ? .systemRed
      : checksState?.isRunning == true
        ? .systemOrange : checksState == nil ? .labelColor : .systemGreen
    let help =
      "\(isDraft ? "Draft" : "Open") pull request #\(number) · \(title)\n\(checksLabel) · \(reviewLabel)"
    button.setAccessibilityLabel(help)
    let result = row([button], spacing: 2)
    if reviewDecision == .approved || reviewDecision == .changesRequested {
      let approved = reviewDecision == .approved
      result.addArrangedSubview(
        icon(
          approved ? "checkmark.seal.fill" : "exclamationmark.bubble.fill",
          color: approved ? .systemGreen : .systemOrange, style: .caption1))
    }
    return result.help(help)
  }
}

final class PullRequestsController: RepositoryController {
  private let list = ListPane("Open pull requests", height: 50)
  private var requests: [PullRequest] = []

  override func loadView() {
    let refresh = iconButton("Sync pull requests", "arrow.clockwise") { [model] in
      Task { await model.syncPullRequests(force: true) }
    }
    let host = ContentHost()
    view = column(
      [row([label("Pull Requests", .headline), spacer(), refresh]).inset(10), divider(), host],
      spacing: 0)
    list.cell = { [weak self] index in
      guard let pr = self?.requests[index] else { return NSView() }
      let title = (pr.isDraft ? "Draft · " : "") + pr.title
      let subtitle = [pr.authorLogin, "\(pr.baseRefName) ← \(pr.headRefName)"].compactMap { $0 }
        .joined(separator: " · ")
      return row([listCell(title, subtitle).flexible(), pr.badge()])
    }
    list.selected = { [weak self] indexes in
      guard let self else { return }
      navigation.selectedPRNumber = indexes.first.map { requests[$0].number }
    }
    list.activate = { [weak self] in self?.requests[$0].open() }
    list.context = { [weak self] index, menu in
      guard let pr = self?.requests[index] else { return }
      menu.command("Open on GitHub") { pr.open() }
      menu.command("Copy URL") { copyText(pr.url) }
    }
    trackUI { [weak self, weak host, weak refresh] in
      guard let self, let host else { return }
      self.requests = self.model.openPullRequests
      refresh?.isEnabled = self.model.prSyncState != .syncing
      switch self.model.prSyncState {
      case .unauthenticated:
        host.content = placeholder(
          "Not Signed In to GitHub",
          "Run gh auth login in Terminal, or add a token in Settings → GitHub.",
          symbol: "person.crop.circle.badge.questionmark")
      case .noGitHubRemote:
        host.content = placeholder(
          "No GitHub Remote", "This repository has no GitHub remote.", symbol: "network.slash")
      case .rateLimited:
        host.content = placeholder(
          "PR Data Paused", "GitHub rate limit reached. Syncing resumes automatically.",
          symbol: "hourglass")
      case .failed(let message):
        host.content = placeholder(
          "Could Not Load Pull Requests", message, symbol: "exclamationmark.triangle")
      case .syncing where self.requests.isEmpty:
        host.content = centered(spinner())
      default:
        host.content = self.list
        let selected = self.navigation.selectedPRNumber
        let index = self.requests.firstIndex { $0.number == selected }
        self.list.reload(
          self.requests.count, selection: index.map { [$0] } ?? [], empty: "No open pull requests")
      }
    }
  }
}

final class PullRequestController: RepositoryController {
  private let pullRequest: PullRequest

  init(_ context: RepositoryContext, pullRequest: PullRequest) {
    self.pullRequest = pullRequest
    super.init(context)
  }

  override func loadView() {
    let pr = pullRequest
    let title = label(pr.title, .title2, wrap: true)
    title.isSelectable = true
    let header = row([
      icon("arrow.triangle.pull", color: .systemGreen), label("#\(pr.number)", .headline),
      label(pr.isDraft ? "Draft" : "Open", color: .secondaryLabelColor), spacer(),
    ])
    let stack = column(
      [header, title, note("\(pr.baseRefName) ← \(pr.headRefName)"), divider()], spacing: 14)
    func value(_ key: String, _ text: String) {
      stack.addArrangedSubview(
        row([label(key, color: .secondaryLabelColor).sized(width: 80), label(text).flexible()]))
    }
    if let author = pr.authorLogin { value("Author", author) }
    value("Review", pr.reviewLabel)
    value("Checks", pr.checksLabel)
    if let date = pr.updatedAt { value("Updated", date.formatted(.relative(presentation: .named))) }
    stack.addArrangedSubview(divider())
    stack.addArrangedSubview(
      row([ActionButton("Open on GitHub", symbol: "safari") { pr.open() }, spacer()]))
    stack.addArrangedSubview(spacer())
    view = stack.inset(20)
  }
}
