// swift-tools-version: 6.0
// Only for fast tests: runs the image pipeline natively on macOS, without a simulator. The app is built by the Xcode project.
import PackageDescription

let package = Package(
    name: "PhotoOptimizer",
    platforms: [.macOS(.v15), .iOS(.v17)],
    targets: [
        .target(name: "PhotoOptimizer", path: "PhotoOptimizer/Core", exclude: ["CropView.swift", "Library.swift", "OptimizeIntent.swift"]),
        .testTarget(name: "PhotoOptimizerTests", dependencies: ["PhotoOptimizer"], path: "PhotoOptimizerTests",
                    exclude: ["LibraryTests.swift", "Fixtures"]),
    ],
    swiftLanguageModes: [.v5]
)
