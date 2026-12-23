import AppKit
import SpoonCore

final class RemoteController: RepositoryController {
  private let name: String

  init(_ context: RepositoryContext, name: String) {
    self.name = name
    super.init(context)
  }

  override func loadView() {
    let stack = column(spacing: 12)
    view = stack.inset(16)
    trackUI { [weak self, weak stack] in
      guard let self, let stack,
        let remote = self.model.remotes.first(where: { $0.name == self.name })
      else { return }
      let count = self.model.remoteBranchesByRemote[self.name]?.count ?? 0
      var fields: [NSView] = [
        row([icon("network"), label(self.name, .title2), spacer()]), divider(),
      ]
      for (title, url) in [("Fetch URL", remote.fetchURL), ("Push URL", remote.pushURL)] {
        guard let url else { continue }
        let value = label(url, .callout, wrap: true)
        value.isSelectable = true
        fields.append(column([label(title, .headline), value], spacing: 4))
      }
      fields.append(note("\(count) remote \(count == 1 ? "branch" : "branches")"))
      var actions = [
        ActionButton("Edit URLs…", symbol: "pencil", enabled: !self.context.busy) { [weak self] in
          self?.context.editRemote(remote)
        }
      ]
      if let ref = RemoteURLParser.gitHubRepo(from: remote.fetchURL),
        let url = URL(string: "https://github.com/\(ref.slug)")
      {
        actions.append(
          ActionButton("Open on GitHub", symbol: "safari") { NSWorkspace.shared.open(url) })
      }
      stack.replace(with: fields + [WrappingLayout(actions), spacer()])
    }
  }
}

extension RepositoryContext {
  func editRemote(_ remote: Remote) {
    let form = FormSheet("Edit Remote “\(remote.name)”", action: "Save")
    let fetch = form.input("Fetch URL", value: remote.fetchURL)
    let push = form.input("Push URL", value: remote.pushURL ?? "", prompt: "Same as fetch URL")
    form.show(on: window) {
      !fetch.value.isEmpty && !fetch.value.hasPrefix("-")
    } submit: { [model] sheet in
      sheet.finish()
      Task {
        await model.setRemoteURL(
          name: remote.name, fetchURL: fetch.value, pushURL: push.value.nonEmpty)
      }
    }
  }
}
