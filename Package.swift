// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "QuadroKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "QuadroKit", targets: ["QuadroKit"]),
        .library(name: "QuadroIOKit", targets: ["QuadroIOKit"]),
        .library(name: "QuadroAppCore", targets: ["QuadroAppCore"]),
        .library(name: "ACMUI", targets: ["ACMUI"]),
    ],
    targets: [
        .target(name: "QuadroKit"),
        .target(
            name: "QuadroIOKit",
            dependencies: ["QuadroKit"],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        // Reports as control transfers past the HID driver. Only the bench
        // tool uses it (`quadro-bench --transport usb`); the app does not.
        .target(
            name: "QuadroUSB",
            dependencies: ["QuadroKit", "QuadroIOKit"],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("IOUSBHost")]
        ),
        .target(name: "QuadroBench", dependencies: ["QuadroKit", "QuadroIOKit"]),
        .executableTarget(
            name: "quadro-bench",
            dependencies: ["QuadroBench", "QuadroIOKit", "QuadroKit", "QuadroUSB"],
            path: "Sources/quadro-bench"
        ),
        .target(
            name: "QuadroAppCore",
            dependencies: ["QuadroKit"],
            resources: [.copy("Resources")]
        ),
        // What a lighting setup would look like on the strip: an imitation
        // for the eye, kept out of the kit.
        .target(name: "LightingPreview", dependencies: ["QuadroKit"]),
        .target(name: "ACMUI", dependencies: ["LightingPreview", "QuadroAppCore", "QuadroKit"]),
        .executableTarget(
            name: "ACM",
            dependencies: ["ACMUI", "QuadroAppCore", "QuadroIOKit", "QuadroKit"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
