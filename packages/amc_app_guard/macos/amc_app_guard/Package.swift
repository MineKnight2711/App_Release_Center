// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "amc_app_guard",
  platforms: [.macOS("12.0")],
  products: [.library(name: "amc-app-guard", targets: ["amc_app_guard"])],
  targets: [.target(name: "amc_app_guard")]
)
