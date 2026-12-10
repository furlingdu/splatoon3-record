// swift-tools-version: 5.7
import PackageDescription

let package = Package(
  name: "MacCaptureFormat",
  platforms: [.macOS(.v10_15)],
  products: [
    .library(name: "MacCaptureFormat", targets: ["MacCaptureFormat"]),
  ],
  targets: [
    .target(
      name: "MacCaptureFormat",
      path: "Classes",
      exclude: ["host.swift", "plugin.swift", "recorder.swift", "texture.swift", "captureConfiguration.h", "captureConfiguration.m"],
      sources: ["captureFormat.swift", "captureStart.swift"]
    ),
    .testTarget(
      name: "MacCaptureFormatTests",
      dependencies: ["MacCaptureFormat"],
      path: "Tests"
    ),
  ]
)
