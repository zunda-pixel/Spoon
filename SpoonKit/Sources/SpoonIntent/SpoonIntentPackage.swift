public import AppIntents

/// Makes this package's intents visible to the App Intents metadata
/// extractor. Xcode includes this statically linked package in Spoon.
public struct SpoonIntentPackage: AppIntentsPackage {}
