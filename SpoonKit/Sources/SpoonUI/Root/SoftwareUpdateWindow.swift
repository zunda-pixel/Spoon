import AppKit
import SpoonCore

/// Reopens the app after it quits, so a replaced bundle starts fresh.
@MainActor
enum AppRelauncher {
  static func relaunch(_ appURL: URL) {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    // Wait for this process to exit, then open the new bundle.
    process.arguments = [
      "-c", #"while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open "$2""#,
      "spoon-relaunch", String(ProcessInfo.processInfo.processIdentifier), appURL.path,
    ]
    do {
      try process.run()
      NSApp.terminate(nil)
    } catch {
      NSWorkspace.shared.open(appURL)
    }
  }
}

final class SoftwareUpdateWindow: NSWindowController {
  private let updater: AppUpdater
  private let heading = label("", .title3, wrap: true)
  private let subtitle = note("")
  private let content = ContentHost()
  private let actions = ContentHost()

  init(updater: AppUpdater) {
    self.updater = updater
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 650, height: 450),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Software Update"
    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.center()
    super.init(window: window)
    let logo = NSImageView(image: NSApp.applicationIconImage)
    logo.imageScaling = .scaleProportionallyUpOrDown
    logo.sized(width: 64, height: 64)
    let header = row([logo, column([heading, subtitle], spacing: 4).flexible()], spacing: 14)
    window.contentView = column([header, content.flexible(.vertical), actions], spacing: 14).inset(
      20)
    trackUI { [weak self] in self?.refresh() }
  }

  required init?(coder: NSCoder) { fatalError() }

  private func refresh() {
    var state = updater.state
    if case .idle = state, let release = updater.availableRelease { state = .available(release) }
    let version = updater.currentVersion?.description ?? "a development build"
    let ok = ActionButton("OK") { [weak self] in
      self?.updater.dismiss()
      self?.close()
    }
    ok.keyEquivalent = "\r"
    content.content = nil
    actions.content = row([spacer(), ok])
    switch state {
    case .idle:
      heading.stringValue = "Software Update"
      subtitle.stringValue = "You have \(version)."
    case .upToDate:
      heading.stringValue = "Spoon Is Up to Date"
      subtitle.stringValue = "You have \(version), the newest release."
    case .failed(let error):
      heading.stringValue = "Update Failed"
      subtitle.stringValue = error
      actions.content = row([
        spacer(),
        ActionButton("Try Again") { [updater] in
          Task { await updater.checkForUpdates() }
        }, ok,
      ])
    case .checking, .installing:
      let checking = state == .checking
      heading.stringValue = checking ? "Checking for Updates" : "Downloading and Installing"
      subtitle.stringValue =
        checking
        ? "Looking for a newer release on GitHub."
        : "Spoon will relaunch when the new version is in place."
      content.content = centered(spinner())
      actions.content = nil
    case .readyToRelaunch(let release):
      heading.stringValue = "Spoon \(release.version) Is Installed"
      subtitle.stringValue = "Relaunch Spoon to start using the new version."
      actions.content = row([
        spacer(),
        ActionButton("Relaunch Now") { [updater] in
          AppRelauncher.relaunch(updater.appURL)
        },
      ])
    case .available(let release):
      heading.stringValue = "Spoon \(release.version) Is Available"
      subtitle.stringValue = "You have \(version). Install the new version now?"
      content.content = releaseNotes(release)
      let skip = ActionButton("Skip This Version") { [weak self] in
        self?.updater.skip(release)
        self?.close()
      }
      let later = ActionButton("Remind Me Later") { [weak self] in
        self?.updater.dismiss()
        self?.close()
      }
      later.keyEquivalent = "\u{1b}"
      let install = ActionButton("Install and Relaunch") { [updater] in
        Task {
          await updater.install(release)
          if case .readyToRelaunch = updater.state { AppRelauncher.relaunch(updater.appURL) }
        }
      }
      install.keyEquivalent = "\r"
      actions.content = WrappingLayout(
        [
          WrappingLayout([
            skip, ActionButton("View on GitHub") { NSWorkspace.shared.open(release.pageURL) },
          ]),
          WrappingLayout([later, install]),
        ], alignsLastGroup: true)
    }
  }

  private func releaseNotes(_ release: AppRelease) -> NSView {
    let pane = TextPane("Release notes")
    let notes = NSMutableAttributedString()
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .inlineOnlyPreservingWhitespace)
    for block in ReleaseNotes.blocks(from: release.notes) {
      let text: String
      let style: NSFont.TextStyle
      switch block {
      case .heading(let level, let title):
        text = title
        style = level <= 2 ? .headline : .subheadline
      case .bullet(let line):
        text = "• \(line)"
        style = .body
      case .paragraph(let paragraph):
        text = paragraph
        style = .body
      }
      let value =
        (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
      let line = NSMutableAttributedString(attributedString: NSAttributedString(value))
      line.append(NSAttributedString(string: "\n\n"))
      line.addAttributes(
        [.font: NSFont.preferredFont(forTextStyle: style), .foregroundColor: NSColor.labelColor],
        range: NSRange(location: 0, length: line.length))
      notes.append(line)
    }
    if notes.length == 0 {
      pane.text = "No release notes."
    } else {
      unsafe pane.editor.textStorage?.setAttributedString(notes)
    }
    return pane
  }
}
