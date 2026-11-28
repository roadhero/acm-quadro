// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "QuadroKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "QuadroKit", targets: ["QuadroKit"]),
        .library(name: "QuadroIOKit", targets: ["QuadroIOKit"]),
    ],
    targets: [
        .target(name: "QuadroKit"),
        .target(
            name: "QuadroIOKit",
            dependencies: ["QuadroKit"],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        // Reports as control transfers past the HID driver. The app does not
        // use it.
        .target(
            name: "QuadroUSB",
            dependencies: ["QuadroKit", "QuadroIOKit"],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("IOUSBHost")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
