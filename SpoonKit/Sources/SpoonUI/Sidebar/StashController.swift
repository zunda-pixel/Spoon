import AppKit
import SpoonCore

final class StashController: RepositoryController {
  private let stash: Stash
  private var load: Task<Void, Never>?

  init(_ context: RepositoryContext, stash: Stash) {
    self.stash = stash
    super.init(context)
  }

  isolated deinit { load?.cancel() }

  override func loadView() {
    let header = listCell(stash.message, stash.reference, symbol: "tray")
    let actions = [
      ActionButton("Apply") { [model, stash] in Task { await model.applyStash(stash, pop: false) }
      },
      ActionButton("Pop") { [model, stash] in Task { await model.applyStash(stash, pop: true) } },
      ActionButton("New Branch…") { [navigation, stash] in navigation.present(.stashBranch(stash))
      },
      ActionButton("Drop…") { [context, stash] in context.confirmDrop(stash) },
    ]
    for button in actions {
      button.controlSize = .small
      trackUI { [weak self, weak button] in
        guard let self, let button else { return }
        button.isEnabled = !self.context.busy
      }
    }
    let host = ContentHost()
    host.content = centered(spinner())
    view = column(
      [column([header, WrappingLayout(actions)]).inset(12), divider(), host], spacing: 0)
    load = Task { [weak host, model, context, stash] in
      do {
        let changes = try await model.stashDiffs(stash)
        guard let host, !Task.isCancelled else { return }
        if changes.isEmpty {
          host.content = placeholder(
            "Empty Stash", "There are no changes to display.", symbol: "tray")
          return
        }
        let viewer = DiffPane(context, options: false)
        let target = stash.target.rawValue
        viewer.show(
          changes,
          loader: DiffImageLoader(model: model) { file in
            .init(
              old: file.kind == .added ? [] : [.revision("\(target)^1")],
              new: file.kind == .deleted ? [] : [.revision(target), .revision("\(target)^3")])
          })
        host.content = viewer
      } catch {
        guard !Task.isCancelled else { return }
        host?.content = placeholder(
          "Could Not Load Stash", error.localizedDescription, symbol: "exclamationmark.triangle")
      }
    }
  }
}
