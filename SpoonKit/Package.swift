// swift-tools-version: 6.4

import PackageDescription

let swiftSettings: [SwiftSetting] = [
  .enableExperimentalFeature("Lifetimes"),
  .enableExperimentalFeature("Extern"),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
  .enableUpcomingFeature("ImmutableWeakCaptures"),
  .defaultIsolation(nil),
  .strictMemorySafety(),
  .treatAllWarnings(as: .error),
]

let package = Package(
  name: "SpoonKit",
  defaultLocalization: "en",
  platforms: [
    .macOS(.v27)
  ],
  products: [
    .library(name: "SpoonIntent", targets: ["SpoonIntent"]),
    .library(name: "SpoonUI", targets: ["SpoonUI"]),
  ],
  dependencies: [
    .package(url: "https://github.com/square/Valet.git", from: "5.0.0"),
    .package(url: "https://github.com/sindresorhus/Defaults.git", from: "9.0.0"),
    .package(url: "https://github.com/gohanlon/swift-memberwise-init-macro.git", from: "0.6.0"),
    .package(url: "https://github.com/vapor/multipart-kit.git", exact: "5.0.0-beta.2"),
    .package(url: "https://github.com/apple/swift-http-types.git", from: "1.0.0"),
    .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.0"),
    .package(url: "https://github.com/apple/swift-async-algorithms.git", from: "1.0.0"),
    .package(url: "https://github.com/zunda-pixel/ApplePrivateAPI.git", exact: "0.1.2"),
    .package(url: "https://github.com/usagimaru/MacAppSettingsUI.git", from: "2.1.0"),
    .package(url: "https://github.com/zunda-pixel/LicenseProvider.git", from: "1.6.0"),
    .package(url: "https://github.com/apple/swift-collections.git", from: "1.7.1"),
    .package(url: "https://github.com/apple/swift-algorithms.git", from: "1.2.1"),
    .package(url: "https://github.com/mtj0928/swift-async-operations.git", from: "0.5.0"),
    .package(url: "https://github.com/fumoboy007/swift-retry.git", from: "0.2.4"),
  ],
  targets: [
    .target(
      name: "SpoonCore",
      dependencies: [
        .product(name: "MemberwiseInit", package: "swift-memberwise-init-macro"),
        .product(name: "Valet", package: "Valet"),
        .product(name: "Defaults", package: "Defaults"),
        .product(name: "DefaultsMacros", package: "Defaults"),
        .product(name: "MultipartKit", package: "multipart-kit"),
        .product(name: "HTTPTypes", package: "swift-http-types"),
        .product(name: "HTTPTypesFoundation", package: "swift-http-types"),
        .product(name: "Subprocess", package: "swift-subprocess"),
        .product(name: "AsyncAlgorithms", package: "swift-async-algorithms"),
        .product(name: "Algorithms", package: "swift-algorithms"),
        .product(name: "AsyncOperations", package: "swift-async-operations"),
        .product(name: "DMRetry", package: "swift-retry"),
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "SpoonCoreTests",
      dependencies: [
        "SpoonCore",
        .product(name: "DMRetry", package: "swift-retry"),
      ],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "SpoonIntent",
      dependencies: [
        .target(name: "SpoonCore")
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "SpoonIntentTests",
      dependencies: [
        .target(name: "SpoonIntent"),
        .target(name: "SpoonCore"),
      ],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "SpoonUI",
      dependencies: [
        .target(name: "SpoonCore"),
        .product(name: "AppKitPrivate", package: "ApplePrivateAPI"),
        .product(name: "MacAppSettingsUI", package: "MacAppSettingsUI"),
        .product(name: "AsyncOperations", package: "swift-async-operations"),
        .product(name: "OrderedCollections", package: "swift-collections"),
      ],
      swiftSettings: swiftSettings,
      plugins: [
        .plugin(name: "LicenseProviderPlugin", package: "LicenseProvider")
      ]
    ),
    .testTarget(
      name: "SpoonUITests",
      dependencies: [
        .target(name: "SpoonUI"),
        .target(name: "SpoonCore"),
      ],
      swiftSettings: swiftSettings
    ),
  ]
)
