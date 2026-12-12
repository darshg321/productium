// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "InboxEval", platforms: [.macOS(.v13)],
  dependencies: [.package(path: "../../Packages/ProductiumCore")],
  targets: [.executableTarget(name: "InboxEval", dependencies: [.product(name: "ProductiumCore", package: "ProductiumCore")])])
