import AppKit
import MacAppSettingsUI

/// Browse the licenses collected by LicenseProvider at build time.
@MainActor
final class LicensesSettingsPane: SettingsPaneViewController {
  private static let defaultPaneSize = NSSize(width: 680, height: 460)
  private let packages = LicenseProvider.packages
  private let list = ListPane("Packages")
  private let name = label("", .headline)
  private let license = TextPane("License", code: true)
  private let open = ActionButton("Open Repository", symbol: "arrow.up.right.square")

  init() {
    super.init(nibName: nil, bundle: nil)
    tabName = String(localized: "Licenses")
    tabImage = symbol("doc.text")
    tabIdentifier = "licenses"
    isResizableView = true
  }

  required init?(coder: NSCoder) { fatalError() }

  override func loadView() {
    view = NSView(frame: NSRect(origin: .zero, size: Self.defaultPaneSize))
    NSLayoutConstraint.activate([
      view.widthAnchor.constraint(greaterThanOrEqualToConstant: 520),
      view.heightAnchor.constraint(greaterThanOrEqualToConstant: 320),
    ])
    list.cell = { [weak self] index in label(self?.packages[index].name ?? "") }
    list.selected = { [weak self] indexes in
      if let index = indexes.first { self?.showPackage(at: index) }
    }
    let content = column([row([name.flexible(), open]).inset(10), divider(), license], spacing: 0)
    let split = NSSplitView(frame: view.bounds)
    split.isVertical = true
    split.dividerStyle = .thin
    split.addArrangedSubview(list)
    split.addArrangedSubview(content)
    list.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
    list.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true
    content.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
    split.pin(to: view)
    split.setPosition(210, ofDividerAt: 0)
    list.reload(packages.count, selection: [0], empty: "No packages")
    if !packages.isEmpty { showPackage(at: 0) }
  }

  override func buildPaneContent() {
    view.setFrameSize(Self.defaultPaneSize)
    capturePreferredPaneSize()
  }

  private func showPackage(at index: Int) {
    let package = packages[index]
    name.stringValue = package.name
    license.text = package.license.trimmed
    if case .remoteSourceControl(let url) = package.kind {
      open.isHidden = false
      open.onPress = { NSWorkspace.shared.open(url) }
    } else {
      open.isHidden = true
    }
  }
}
