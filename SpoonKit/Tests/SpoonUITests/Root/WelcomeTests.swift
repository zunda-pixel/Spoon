import AppKit
import Testing

@testable import SpoonUI

@MainActor
@Suite(.serialized)
struct WelcomeTests {
  @Test func recentSidebarResizesAndKeepsItsWidth() throws {
    _ = NSApplication.shared
    let key = WelcomeController.recentWidthKey
    let saved = UserDefaults.standard.object(forKey: key)
    UserDefaults.standard.removeObject(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    let owner = SpoonAppDelegate()

    let first = WelcomeController(owner: owner)
    let window = show(first)
    defer { window.close() }
    #expect(window.contentLayoutRect.width == 720)
    #expect(abs(sidebarWidth(first) - 304) <= 1)

    // Growing the window gives the extra space to the welcome column.
    resize(window, first, width: 1600)
    #expect(abs(sidebarWidth(first) - 304) <= 1)

    move(first, sidebar: 500)
    #expect(abs(sidebarWidth(first) - 500) <= 1)
    resize(window, first, width: 1400)
    #expect(abs(sidebarWidth(first) - 500) <= 1)

    // A new tab starts at the default size before it takes the window's size.
    let second = WelcomeController(owner: owner)
    let other = show(second)
    defer { other.close() }
    resize(other, second, width: 1400)
    #expect(abs(sidebarWidth(second) - 500) <= 1)

    // Neither column can be dragged out of view.
    move(second, sidebar: 10)
    #expect(abs(sidebarWidth(second) - 200) <= 1)
    move(second, sidebar: 1390)
    #expect(abs(second.split.arrangedSubviews[0].frame.width - 320) <= 1)
    resize(other, second, width: 640)
    #expect(second.split.arrangedSubviews[0].frame.width >= 319)
    #expect(sidebarWidth(second) >= 199)

    // A window too narrow for the chosen width doesn't replace it.
    resize(other, second, width: 1400)
    move(second, sidebar: 500)
    resize(other, second, width: 640)
    #expect(sidebarWidth(second) < 321)
    resize(other, second, width: 1400)
    #expect(abs(sidebarWidth(second) - 500) <= 1)
    #expect(abs(UserDefaults.standard.double(forKey: key) - 500) <= 1)
  }

  @Test func newTabKeepsAWidthItsFirstLayoutCannotFit() throws {
    _ = NSApplication.shared
    let key = WelcomeController.recentWidthKey
    let saved = UserDefaults.standard.object(forKey: key)
    UserDefaults.standard.set(500.0, forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }

    // The tab loads at 720 points, where only 399 are left for the sidebar.
    let controller = WelcomeController(owner: SpoonAppDelegate())
    let tab = show(controller)
    defer { tab.close() }
    #expect(sidebarWidth(controller) < 401)
    // AppKit can repeat the notification without moving the divider.
    controller.splitViewDidResizeSubviews(
      Notification(name: NSSplitView.didResizeSubviewsNotification, object: controller.split))
    resize(tab, controller, width: 1600)
    #expect(abs(sidebarWidth(controller) - 500) <= 1)
    #expect(UserDefaults.standard.double(forKey: key) == 500)
  }

  private func show(_ controller: WelcomeController) -> NSWindow {
    let window = NSWindow(contentViewController: controller)
    window.isReleasedWhenClosed = false
    controller.view.layoutSubtreeIfNeeded()
    return window
  }

  private func resize(_ window: NSWindow, _ controller: WelcomeController, width: CGFloat) {
    window.setContentSize(NSSize(width: width, height: 700))
    controller.view.layoutSubtreeIfNeeded()
  }

  private func move(_ controller: WelcomeController, sidebar: CGFloat) {
    let split = controller.split
    split.setPosition(split.bounds.width - sidebar - split.dividerThickness, ofDividerAt: 0)
    controller.view.layoutSubtreeIfNeeded()
  }

  private func sidebarWidth(_ controller: WelcomeController) -> CGFloat {
    controller.split.arrangedSubviews[1].frame.width
  }
}
