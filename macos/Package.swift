// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-books",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        // Fast also in a debug build: the tests take large books apart
        .target(name: "BooksCore", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "NovrinBooks", dependencies: [
            "BooksCore", .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit"),
        ]),
        .testTarget(name: "BooksCoreTests", dependencies: ["BooksCore", "NovrinBooks"]),
        .testTarget(name: "NovrinBooksTests", dependencies: ["NovrinBooks", "BooksCore"]),
    ],
    swiftLanguageModes: [.v6]
)
