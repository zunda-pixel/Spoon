import AppIntents
import SpoonIntent

struct SpoonShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: OpenRecentRepositoryIntent(),
      phrases: [
        "Open a repository in \(.applicationName)",
        "\(.applicationName)でリポジトリを開く",
      ],
      shortTitle: "Open Repository",
      systemImageName: "arrow.trianglehead.branch"
    )
    AppShortcut(
      intent: StashChangesIntent(),
      phrases: [
        "Stash changes in \(.applicationName)",
        "\(.applicationName)でスタッシュ",
      ],
      shortTitle: "Stash Changes",
      systemImageName: "tray.and.arrow.down"
    )
  }
}
