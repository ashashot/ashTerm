// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ashTerm",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "AshCore", targets: ["AshCore"]),
        .executable(name: "ashterm", targets: ["ashterm"]),
        .executable(name: "AshTermApp", targets: ["AshTermApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.20.0"),
        .package(url: "https://github.com/trymirai/uzu.git", from: "0.7.14"),
    ],
    targets: [
        .target(
            name: "AshCore",
            dependencies: [.product(name: "Uzu", package: "uzu")]
        ),
        .executableTarget(name: "ashterm", dependencies: ["AshCore"]),
        .executableTarget(
            name: "AshTermApp",
            dependencies: ["AshCore", .product(name: "SwiftTerm", package: "SwiftTerm")],
            // The app packaging script installs this localization into the main bundle.
            exclude: ["Localization/ru.lproj"]
        ),
        .testTarget(name: "AshCoreTests", dependencies: ["AshCore"]),
    ]
)
