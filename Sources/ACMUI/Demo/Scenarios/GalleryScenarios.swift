import CoreGraphics

extension DemoScenario {
  /// The component frames: one gallery in the four appearances, and the
  /// Lighting page's parts in light and dark.
  static let gallery: [DemoScenario] = [
    galleryPage(1, id: "3s1", caption: "Light"),
    galleryPage(2, id: "3s2", caption: "Dark", dark: true),
    galleryPage(3, id: "3s3", caption: "Light · Increase Contrast", increaseContrast: true),
    galleryPage(
      4, id: "3s4", caption: "Dark · Increase Contrast", dark: true, increaseContrast: true),
    // The Lighting page's drawn parts, each beside its Increase Contrast.
    galleryPage(5, id: "3s5", caption: "Lighting components"),
    galleryPage(6, id: "3s6", caption: "Lighting components · Dark", dark: true),
  ]

  /// A gallery page needs no device and presents nothing.
  private static func galleryPage(
    _ page: Int, id: String, caption: String, dark: Bool = false, increaseContrast: Bool = false
  ) -> DemoScenario {
    DemoScenario(
      id: id, caption: caption, size: CGSize(width: 1180, height: 780), dark: dark,
      increaseContrast: increaseContrast, units: [], surface: .gallery(page),
      expected: Expected(), arrange: { _, _ in })
  }
}
