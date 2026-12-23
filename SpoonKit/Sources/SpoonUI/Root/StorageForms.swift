import AppKit
import SpoonCore

extension RepositoryContext {
  func sparseCheckout() {
    let form = FormSheet(
      "Sparse Checkout",
      detail: "Enter at least one repository-relative folder, one per line (cone mode).",
      action: "Enable Sparse Checkout",
      width: 520)
    let editor = form.editor("Folders", height: 200)
    editor.editor.isEditable = false
    func paths() -> [String] {
      editor.text.split(separator: "\n").compactMap { String($0).nonEmpty }
    }
    form.load("Reading paths…") { [model] in
      try await model.sparseCheckoutPaths()
    } display: { [model] sheet, current in
      editor.editor.isEditable = true
      editor.text = current?.joined(separator: "\n") ?? ""
      sheet.makeFirstResponder(editor.editor)
      if current != nil {
        sheet.primary.title = "Update Paths"
        let disable = ActionButton("Disable Sparse Checkout") { [weak sheet] in
          sheet?.finish()
          Task { await model.disableSparseCheckout() }
        }
        disable.hasDestructiveAction = true
        sheet.extra.addArrangedSubview(disable)
      }
    }
    form.show(on: window) {
      !paths().isEmpty
    } submit: { [model] sheet in
      let directories = paths()
      sheet.finish()
      Task { await model.setSparseCheckout(paths: directories) }
    }
  }

  func backfill() {
    let form = FormSheet(
      "Backfill Missing Objects",
      detail:
        "Download the file versions this partial clone skipped in batches, so history and diffs can use them locally.",
      action: "Backfill")
    var missing: Int?
    if model.canEstimateBackfill {
      form.load("Measuring missing objects…") { [model] in
        try await model.backfillEstimate()
      } display: { sheet, estimate in
        missing = estimate.missingObjectCount
        if estimate.missingObjectCount == 0 {
          sheet.add(note("Every object reachable from HEAD is already downloaded."))
        } else {
          sheet.line("Missing objects", label(estimate.missingObjectCount.formatted()))
          if let bytes = estimate.downloadByteCount {
            sheet.line(
              "Download size", label("About " + Int64(bytes).formatted(.byteCount(style: .file))))
          } else if let reason = estimate.sizeUnavailableReason {
            sheet.add(note(reason))
          }
        }
      }
    }
    form.show(on: window) { [self] in
      canMutate && missing != 0
    } submit: { [model] sheet in
      sheet.finish()
      Task { await model.backfill() }
    }
  }

  func dropLargeBlobs() {
    let form = FormSheet("Remove Large Downloaded Blobs", action: "Remove Blobs", destructive: true)
    let sizes = [1, 10, 50, 100, 500]
    let choice = form.choice("Larger than", sizes.map { "\($0) MB" }, selected: 1)
    let remote = model.partialCloneRemote ?? "the promisor remote"
    form.add(
      note(
        "Git removes local copies of larger file versions and downloads them again from \(remote) as needed. Files used by the current index are kept. This can take a while."
      ))
    form.show(on: window) { [self] in
      canMutate
    } submit: { [model] sheet in
      let limit = sizes[choice.indexOfSelectedItem] * 1024 * 1024
      sheet.finish()
      Task { await model.dropLargeBlobs(largerThan: limit) }
    }
  }

  func maintenance() {
    let form = FormSheet("Maintenance for \(model.repository.name)")
    let info = column()
    form.add(info)
    let optimize = ActionButton("Optimize Now", enabled: false)
    let saved = label("", .caption1, color: .secondaryLabelColor)
    form.add(row([optimize, saved, spacer()]))
    let aggressive = form.toggle("Aggressive (recompress everything, much slower)")
    form.add(
      note(
        "Packs loose objects, removes unreachable ones after Git’s grace period, and compresses packs (git gc)."
      ))
    form.add(divider())
    let background = form.toggle("Run maintenance in the background")
    background.isEnabled = false
    form.add(
      note(
        "Git registers this repository and schedules hourly, daily, and weekly jobs with launchd to prefetch from remotes and optimize storage. Turning it off unregisters only this repository."
      ))
    var previous: Int?
    func bytes(_ value: Int) -> String { Int64(value).formatted(.byteCount(style: .file)) }
    func display(_ storage: RepositoryStorage) {
      let packed =
        "\(storage.packedObjects.formatted()) objects in \(storage.packs) \(storage.packs == 1 ? "pack" : "packs")"
      var items: [NSView] = [
        label("\(bytes(storage.totalBytes)) on disk", .headline), note(packed),
        note("\(storage.looseObjects.formatted()) loose objects (\(bytes(storage.looseBytes)))"),
      ]
      if storage.garbageBytes > 0 {
        items.append(note("\(bytes(storage.garbageBytes)) of garbage"))
      }
      info.replace(with: items)
      if let previous, previous > storage.totalBytes {
        saved.stringValue = "Saved \(bytes(previous - storage.totalBytes))"
      }
      previous = storage.totalBytes
    }
    form.load("Reading repository storage…") { [model] in
      (try await model.storage(), await model.isBackgroundMaintenanceEnabled())
    } display: { _, result in
      display(result.0)
      background.checked = result.1
      background.isEnabled = true
      optimize.isEnabled = true
    }
    optimize.onPress = { [weak form, weak optimize, model] in
      guard let form, !model.isBusy else { return }
      let recompress = aggressive.checked
      optimize?.isEnabled = false
      aggressive.isEnabled = false
      background.isEnabled = false
      saved.stringValue = ""
      form.report("Optimizing…", busy: true)
      Task { [weak form, weak optimize] in
        await model.optimize(aggressive: recompress)
        let result = try? await model.storage()
        guard let form, form.isVisible else { return }
        if let result { display(result) }
        optimize?.isEnabled = true
        aggressive.isEnabled = true
        background.isEnabled = true
        form.report()
      }
    }
    background.onPress = { [weak background, weak optimize, model] in
      guard let background else { return }
      let enabled = background.checked
      background.isEnabled = false
      optimize?.isEnabled = false
      Task {
        if !(await model.setBackgroundMaintenance(enabled)) {
          background.checked = await model.isBackgroundMaintenanceEnabled()
        }
        background.isEnabled = true
        optimize?.isEnabled = true
      }
    }
    form.show(on: window)
  }
}
