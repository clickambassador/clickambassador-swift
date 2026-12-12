// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "ClickAmbassador",
  platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8)],
  products: [
    .library(name: "ClickAmbassador", targets: ["ClickAmbassador"])
  ],
  targets: [
    .target(name: "ClickAmbassador"),
    .testTarget(name: "ClickAmbassadorTests", dependencies: ["ClickAmbassador"], exclude: ["Fixtures"]),
    .executableTarget(name: "PublicExample", dependencies: ["ClickAmbassador"], path: "Examples/PublicExample"),
    .executableTarget(name: "BusinessExample", dependencies: ["ClickAmbassador"], path: "Examples/BusinessExample"),
    .executableTarget(name: "CreatorExample", dependencies: ["ClickAmbassador"], path: "Examples/CreatorExample"),
  ]
)
