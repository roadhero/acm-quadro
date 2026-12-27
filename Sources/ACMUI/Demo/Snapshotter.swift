import AppKit

/// Why no picture was taken. Each is a clause that ends a sentence.
public enum SnapshotError: Error, Equatable, CustomStringConvertible {
  /// An app that is not active draws grey controls and loses its popovers.
  case inactive
  case noWindow
  /// A glass view of this class draws nothing by itself, and nothing below
  /// it was found to draw in its place.
  /// (A window presented on another is the exception: `Snapshotter.render`.)
  case glassWithoutContent(String)
  case popoverWithoutContent
  case noBitmap(CGSize)
  case unreadableReference(String)
  case notEncoded
  case noContext
  /// A window the scenario presents was not among the app's windows. The
  /// payload says which, and what windows there were instead.
  case notFound(String, among: String)
  /// Part of the main window's place in the picture has nothing drawn in it.
  case transparent
  /// A selected row of a sidebar holds no view that is known as its mark.
  case selectionWithoutMark

  public var description: String {
    switch self {
    case .inactive: "the app was not active"
    case .noWindow: "no window was on screen"
    case .glassWithoutContent(let name): "a glass view (\(name)) has no scrolled content to draw"
    case .popoverWithoutContent: "a popover has no content view"
    case .noBitmap(let size):
      "no bitmap of \(Int(size.width))×\(Int(size.height)) pt could be made"
    case .unreadableReference(let path): "the reference frame at \(path) is not an image"
    case .notEncoded: "the picture could not be encoded as PNG"
    case .noContext: "no graphics context could be made for a bitmap"
    case .notFound(let what, let among):
      "\(what) was not found among the app's windows (\(among))"
    case .transparent: "part of the main window is missing from the picture"
    case .selectionWithoutMark: "a selected sidebar row has no mark that is known to draw"
    }
  }
}

/// Writes the app's windows to an image.
///
/// The app draws itself: no screen recording, so no permission. Each window
/// on screen is drawn into a bitmap of its own and the bitmaps are laid over
/// each other where the windows stand, so a sheet, an alert or a popover is
/// in the picture with the window it belongs to.
///
/// What differs from the screen, by construction:
/// - the sidebar is a flat fill, not glass, and its symbols take the label
///   colour, not the accent; in dark its texts are dimmer than on screen,
///   and most of all on a selected row without the focus, whose mark is a
///   flat grey;
/// - a popover is a flat rounded bubble with a hairline, without arrow or
///   shadow;
/// - a sheet has square corners and no shadow;
/// - an alert stands on a flat fill with round corners, not on glass, and
///   has no shadow;
/// - Increase Contrast shows in what the app draws, not in what the system
///   draws (text, separators, control borders, the sidebar's selection).
@MainActor public enum Snapshotter {
  /// Pixels for each point, on any display: 1180×780 pt is 2360×1560 px.
  public nonisolated static let pixelsPerPoint = 2

  /// Writes the app's windows to `url` as PNG. With a `reference`, the
  /// design's frame stands to the left of the picture.
  public static func capture(to url: URL, reference: URL?) throws {
    let build = try image()
    try save(try reference.map { try sideBySide(reference: $0, build: build) } ?? build, to: url)
  }

  /// What a scenario presents on its window, as windows to be found.
  struct Presented: Equatable, Sendable {
    /// Sheets and alerts: each is a window attached to another.
    var sheets: Int
    var hasAlert: Bool
    var hasPopover: Bool

    init(sheets: Int = 0, hasAlert: Bool = false, hasPopover: Bool = false) {
      self.sheets = sheets
      self.hasAlert = hasAlert
      self.hasPopover = hasPopover
    }

    init(_ expected: DemoScenario.Expected) {
      self.init(
        sheets: (expected.showsSheet ? 1 : 0) + (expected.showsAlert ? 1 : 0),
        hasAlert: expected.showsAlert, hasPopover: expected.opensPopover)
    }
  }

  /// The windows of the app as they are now.
  ///
  /// A popover and an alert's backdrop are known by the names of classes
  /// that are not public. If a name changes, the window is drawn like any
  /// other and its repair is passed over; so what the scenario presents
  /// has to be found by those names, or there is no picture.
  static func image(expecting presented: Presented = Presented()) throws -> NSBitmapImageRep {
    let application = NSApplication.shared
    guard application.isActive else { throw SnapshotError.inactive }
    guard let main = mainWindow(of: application) else { throw SnapshotError.noWindow }
    let windows = windows(of: application, on: main)
    if let missing = missingPresentation(
      presented, sheets: windows.count(where: { $0.sheetParent != nil }),
      backdrops: windows.count(where: isBackdrop), popovers: windows.count(where: isPopover))
    {
      throw SnapshotError.notFound(
        missing, among: listing(application.windows.map(note(of:))))
    }
    return try composite(windows, main: main)
  }

  /// Which of the windows a scenario presents is not there; `nil` when all
  /// are.
  nonisolated static func missingPresentation(
    _ wanted: Presented, sheets: Int, backdrops: Int, popovers: Int
  ) -> String? {
    if sheets < wanted.sheets {
      return wanted.sheets > 1
        ? "the windows of its sheet and its alert"
        : wanted.hasAlert ? "the window of its alert" : "the window of its sheet"
    }
    if wanted.hasAlert, backdrops < 1 { return "the backdrop window of its alert" }
    if wanted.hasPopover, popovers < 1 { return "the window of its popover" }
    return nil
  }

  /// A window as an error names it: by its classes and by what it is
  /// presented on, which is all that tells the app's windows apart.
  struct WindowNote: Equatable, Sendable {
    var name: String
    /// The class of the view its content stands in.
    var frame: String?
    var isVisible = true
    var sheetParent: String?
    var parent: String?
    var children: [String] = []
  }

  private static func note(of window: NSWindow) -> WindowNote {
    WindowNote(
      name: window.className, frame: window.contentView?.superview?.className,
      isVisible: window.isVisible, sheetParent: window.sheetParent?.className,
      parent: window.parent?.className,
      children: (window.childWindows ?? []).map(\.className))
  }

  /// The windows in one line, for the error that did not find one of them.
  nonisolated static func listing(_ notes: [WindowNote]) -> String {
    guard !notes.isEmpty else { return "there were none" }
    return notes.map { note in
      var parts = [note.name]
      if let frame = note.frame { parts.append("framed by \(frame)") }
      if !note.isVisible { parts.append("not visible") }
      if let sheetParent = note.sheetParent { parts.append("a sheet of \(sheetParent)") }
      if let parent = note.parent { parts.append("a child of \(parent)") }
      if !note.children.isEmpty {
        parts.append("with the children \(note.children.joined(separator: " and "))")
      }
      return parts.joined(separator: ", ")
    }.joined(separator: "; ")
  }

  private static func isBackdrop(_ window: NSWindow) -> Bool {
    window.className.contains("GlassEffectWindow")
  }

  private static func isPopover(_ window: NSWindow) -> Bool {
    window.contentView?.superview?.className.contains("NSPopoverFrame") ?? false
  }

  private static func mainWindow(of application: NSApplication) -> NSWindow? {
    application.mainWindow
      ?? application.windows.first { $0.isVisible && $0.canBecomeMain && owner(of: $0) == nil }
  }

  /// `main` and whatever is presented on it, on screen now.
  private static func windows(of application: NSApplication, on main: NSWindow) -> [NSWindow] {
    application.windows.filter(\.isVisible).filter { window in
      var current: NSWindow? = window
      // A chain of owners ends; the bound is for one that does not.
      for _ in 0..<16 {
        guard let candidate = current else { return false }
        if candidate === main { return true }
        current = owner(of: candidate)
      }
      return false
    }
  }

  /// The window `window` is presented on.
  private static func owner(of window: NSWindow) -> NSWindow? {
    window.sheetParent ?? window.parent
  }

  // MARK: - Compositing

  /// The windows drawn over each other where they stand, in a bitmap the
  /// size of all of them together.
  ///
  /// With a `main` window, its place in the picture must be drawn all
  /// over: a part of it that came out clear, as a sidebar does without its
  /// repair, is an error and not a picture.
  static func composite(_ windows: [NSWindow], main: NSWindow? = nil) throws -> NSBitmapImageRep {
    guard let first = windows.first else { throw SnapshotError.noWindow }
    let union = windows.dropFirst().reduce(first.frame) { $0.union($1.frame) }

    let layers = windows.enumerated().map { index, window in
      Layer(
        id: index,
        owner: owner(of: window).flatMap { owner in
          windows.firstIndex { $0 === owner }
        }, isBackdrop: isBackdrop(window))
    }
    let canvas = try bitmap(of: union.size)
    for index in drawingOrder(of: layers) {
      let window = windows[index]
      let picture = try render(window)
      try draw(into: canvas) {
        picture.draw(
          in: NSRect(
            origin: CGPoint(
              x: window.frame.minX - union.minX, y: window.frame.minY - union.minY),
            size: window.frame.size),
          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      }
    }
    if let main {
      let place = main.frame.offsetBy(dx: -union.minX, dy: -union.minY)
      guard isOpaque(canvas, in: place) else { throw SnapshotError.transparent }
    }
    return canvas
  }

  /// The cells each way of the grid that `isOpaque` samples.
  nonisolated static let opacityGrid = 8

  /// Whether something is drawn in the middle of every cell of a grid over
  /// `rect`, which is in the picture's points from its bottom left. The
  /// corners of a window, which are round, lie outside every sample.
  static func isOpaque(_ picture: NSBitmapImageRep, in rect: NSRect) -> Bool {
    let scale = CGFloat(pixelsPerPoint)
    for column in 0..<opacityGrid {
      for row in 0..<opacityGrid {
        let x = rect.minX + rect.width * (CGFloat(column) + 0.5) / CGFloat(opacityGrid)
        let y = rect.minY + rect.height * (CGFloat(row) + 0.5) / CGFloat(opacityGrid)
        // A bitmap counts its rows from the top.
        let colour = picture.colorAt(
          x: Int(x * scale), y: Int((picture.size.height - y) * scale))
        guard let colour, colour.alphaComponent > 0 else { return false }
      }
    }
    return true
  }

  /// A window as the order of drawing sees it.
  struct Layer: Equatable, Sendable {
    var id: Int
    /// The window this one is presented on; `nil` for the main window.
    var owner: Int?
    /// An alert's backdrop: a child of the alert's panel that belongs
    /// under it.
    var isBackdrop: Bool
  }

  /// The ids from the bottom up: a window before what is presented on it,
  /// except a backdrop, which comes directly before its owner.
  nonisolated static func drawingOrder(of layers: [Layer]) -> [Int] {
    var order: [Int] = []
    func visit(_ layer: Layer) {
      // Drawn already: an owner chain that loops ends here.
      guard !order.contains(layer.id) else { return }
      let presented = layers.filter { $0.owner == layer.id && $0.id != layer.id }
      for backdrop in presented where backdrop.isBackdrop { order.append(backdrop.id) }
      order.append(layer.id)
      for other in presented where !other.isBackdrop { visit(other) }
    }
    let ids = Set(layers.map(\.id))
    for layer in layers where layer.owner.map({ !ids.contains($0) }) ?? true { visit(layer) }
    return order
  }

  // MARK: - One window

  private static func render(_ window: NSWindow) throws -> NSBitmapImageRep {
    guard let content = window.contentView else { throw SnapshotError.noWindow }
    let frameView = content.superview ?? content
    // What SwiftUI has changed and not yet laid out is in the picture too.
    frameView.layoutSubtreeIfNeeded()

    if frameView.className.contains("NSPopoverFrame") {
      return try renderPopover(content, in: frameView)
    }
    let frame = try cache(frameView)
    let glass = glassViews(in: frameView)
    guard !glass.isEmpty else { return frame }

    // A glass view, the sidebar's, leaves a hole in the picture of its
    // window. The hole is filled flat and the content the glass view
    // scrolls is drawn on the fill; the window's picture goes over both.
    let repaired = try bitmap(of: frameView.bounds.size)
    for view in glass {
      let clips = outermost(NSClipView.self, in: view)
      if clips.isEmpty {
        // An alert stands on a glass view with nothing below it to scroll.
        // Where that view is differs between versions of the system: on
        // macOS 27 in a child window of the alert's panel
        // (`_NSGlassEffectWindow`), on macOS 26 in a window that is not
        // called so. It is the ground the alert's texts and buttons stand
        // on, which the panel draws itself: its place is filled flat, as
        // the sidebar's is, and nothing is missing. That holds for every
        // window that is presented on another. In the app's own window a
        // glass view with nothing found to draw in its place is a hole,
        // and no picture is made.
        guard owner(of: window) != nil else {
          throw SnapshotError.glassWithoutContent(view.className)
        }
        try fill(placeOf: view, in: frameView, into: repaired)
        continue
      }
      try drawContent(of: view, scrolledBy: clips, in: frameView, into: repaired)
    }
    try draw(into: repaired) { Self.draw(frame, in: frameView.bounds) }
    return repaired
  }

  /// What stands in a glass view's place: a flat fill, and on it what the
  /// `clips` below it scroll. `repaired` is a bitmap of `frameView`.
  ///
  /// A selected row is known by its class and its mark by its material. A
  /// selected row in which no mark is found stops the picture: drawn as it
  /// is, its mark may be the black one.
  static func drawContent(
    of view: NSGlassEffectView, scrolledBy clips: [NSClipView], in frameView: NSView,
    into repaired: NSBitmapImageRep
  ) throws {
    try fill(placeOf: view, in: frameView, into: repaired)
    for clip in clips {
      guard selectedRows(in: clip).allSatisfy({ !selectionMarks(in: $0).isEmpty }) else {
        throw SnapshotError.selectionWithoutMark
      }
      let place = rect(of: clip, in: frameView)
      // A selected row that does not have the focus is marked by a view
      // that blends with what is behind it. In a bitmap nothing is, and
      // it comes out black with the row's text lost on it. It is left
      // out of the rows' picture and a flat mark is drawn in its place.
      let marks = unemphasizedSelections(in: clip)
      let shapes = marks.map { mark in
        (rect: rect(of: mark, in: frameView), radius: mark.layer?.cornerRadius ?? 0)
      }
      try draw(into: repaired, appearance: plainAppearance(of: view)) {
        NSBezierPath(rect: place).addClip()
        NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
        for shape in shapes {
          NSBezierPath(roundedRect: shape.rect, xRadius: shape.radius, yRadius: shape.radius)
            .fill()
        }
      }
      let rows = try hiding(marks) { try cache(clip) }
      try draw(into: repaired) { Self.draw(rows, in: place) }
    }
  }

  /// The flat fill that stands in a glass view's place, with the view's
  /// round corners. `repaired` is a bitmap of `frameView`.
  static func fill(
    placeOf view: NSGlassEffectView, in frameView: NSView, into repaired: NSBitmapImageRep
  ) throws {
    let radius = view.cornerRadius
    let area = rect(of: view, in: frameView)
    try draw(into: repaired, appearance: view.effectiveAppearance) {
      NSColor.windowBackgroundColor.setFill()
      NSBezierPath(roundedRect: area, xRadius: radius, yRadius: radius).fill()
    }
  }

  /// The light or dark of `view` without blending. The mark's fill is a
  /// plain colour: a glass view's own appearance names colours that are
  /// meant to be blended.
  static func plainAppearance(of view: NSView) -> NSAppearance? {
    NSAppearance(named: view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) ?? .aqua)
  }

  /// The views below `view` that mark a selected row, and are showing.
  static func selectionMarks(in view: NSView) -> [NSVisualEffectView] {
    view.subviews.flatMap { subview -> [NSVisualEffectView] in
      guard !subview.isHidden else { return [] }
      if let effect = subview as? NSVisualEffectView, effect.material == .selection {
        return [effect]
      }
      return selectionMarks(in: subview)
    }
  }

  /// The marks of selected rows without the focus. One with the focus
  /// draws its colour itself.
  static func unemphasizedSelections(in view: NSView) -> [NSVisualEffectView] {
    selectionMarks(in: view).filter { !$0.isEmphasized }
  }

  /// The rows below `view` that are selected, and are showing.
  static func selectedRows(in view: NSView) -> [NSTableRowView] {
    view.subviews.flatMap { subview -> [NSTableRowView] in
      guard !subview.isHidden else { return [] }
      if let row = subview as? NSTableRowView { return row.isSelected ? [row] : [] }
      return selectedRows(in: subview)
    }
  }

  /// What `body` gives while `views` are hidden. They show again when this
  /// returns or throws.
  static func hiding<T>(_ views: [NSView], _ body: () throws -> T) rethrows -> T {
    for view in views { view.isHidden = true }
    defer { for view in views { view.isHidden = false } }
    return try body()
  }

  /// A popover's frame view draws its bubble with rubbish around it. The
  /// content draws cleanly, and its safe area outlines the bubble.
  private static func renderPopover(_ content: NSView, in frameView: NSView) throws
    -> NSBitmapImageRep
  {
    guard !content.bounds.isEmpty else { throw SnapshotError.popoverWithoutContent }
    let picture = try cache(content)
    let place = rect(of: content, in: frameView)
    let insets = content.safeAreaInsets
    let bubble = NSRect(
      x: place.minX + insets.left, y: place.minY + insets.bottom,
      width: place.width - insets.left - insets.right,
      height: place.height - insets.top - insets.bottom)

    let repaired = try bitmap(of: frameView.bounds.size)
    try draw(into: repaired, appearance: content.effectiveAppearance) {
      let outline = NSBezierPath(
        roundedRect: bubble.insetBy(dx: 0.5, dy: 0.5), xRadius: popoverRadius,
        yRadius: popoverRadius)
      NSColor.windowBackgroundColor.setFill()
      outline.fill()
      NSColor.separatorColor.setStroke()
      outline.lineWidth = 1
      outline.stroke()
    }
    try draw(into: repaired) { Self.draw(picture, in: place) }
    return repaired
  }

  private static let popoverRadius: CGFloat = 20

  /// The glass views below `view` that are showing, not looking inside one
  /// that was found.
  private static func glassViews(in view: NSView) -> [NSGlassEffectView] {
    outermost(NSGlassEffectView.self, in: view)
  }

  private static func outermost<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    view.subviews.flatMap { subview -> [T] in
      guard !subview.isHidden, !subview.bounds.isEmpty else { return [] }
      if let found = subview as? T { return [found] }
      return outermost(type, in: subview)
    }
  }

  /// Where `view` stands in `ancestor`, measured from the bottom left as a
  /// bitmap is.
  private static func rect(of view: NSView, in ancestor: NSView) -> NSRect {
    var rect = view.convert(view.bounds, to: ancestor)
    if ancestor.isFlipped { rect.origin.y = ancestor.bounds.height - rect.maxY }
    return rect
  }

  // MARK: - Bitmaps

  /// What `view` draws, at two pixels for each point.
  static func cache(_ view: NSView) throws -> NSBitmapImageRep {
    let picture = try bitmap(of: view.bounds.size)
    view.cacheDisplay(in: view.bounds, to: picture)
    return picture
  }

  /// A clear bitmap of `size` points at two pixels for each, whatever the
  /// display. Its colours are the nominal ones: the bitmap AppKit offers
  /// for caching follows the display in size and in colour.
  static func bitmap(of size: CGSize) throws -> NSBitmapImageRep {
    let wide = Int((size.width * CGFloat(pixelsPerPoint)).rounded())
    let high = Int((size.height * CGFloat(pixelsPerPoint)).rounded())
    guard wide > 0, high > 0,
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0),
      let bytes = bitmap.bitmapData
    else { throw SnapshotError.noBitmap(size) }
    bitmap.size = size
    // Whatever is drawn over it shows through where nothing was drawn.
    bytes.update(repeating: 0, count: bitmap.bytesPerRow * high)
    return bitmap
  }

  private static func draw(
    into bitmap: NSBitmapImageRep, appearance: NSAppearance? = nil, _ body: () -> Void
  ) throws {
    guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
      throw SnapshotError.noContext
    }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    if let appearance {
      appearance.performAsCurrentDrawingAppearance(body)
    } else {
      body()
    }
    context.flushGraphics()
  }

  private static func draw(_ picture: NSBitmapImageRep, in rect: NSRect) {
    picture.draw(
      in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
      hints: nil)
  }

  // MARK: - Comparison and file

  /// Between the design's frame and the build's picture, in points.
  static let comparisonGap: CGFloat = 16

  /// The design's frame to the left and the build to the right, tops in
  /// line. A frame is one pixel for each point, so it is drawn at twice its
  /// pixels and both sides have the same scale.
  static func sideBySide(reference: URL, build: NSBitmapImageRep) throws -> NSBitmapImageRep {
    guard let data = try? Data(contentsOf: reference), let frame = NSBitmapImageRep(data: data)
    else { throw SnapshotError.unreadableReference(reference.path) }
    let frameSize = CGSize(width: frame.pixelsWide, height: frame.pixelsHigh)
    let size = CGSize(
      width: frameSize.width + comparisonGap + build.size.width,
      height: max(frameSize.height, build.size.height))

    let canvas = try bitmap(of: size)
    try draw(into: canvas) {
      // Neither side's background, in light or in dark.
      NSColor(deviceWhite: 0.5, alpha: 1).setFill()
      NSRect(origin: .zero, size: size).fill()
      Self.draw(
        frame,
        in: NSRect(
          origin: CGPoint(x: 0, y: size.height - frameSize.height), size: frameSize))
      Self.draw(
        build,
        in: NSRect(
          origin: CGPoint(
            x: frameSize.width + comparisonGap, y: size.height - build.size.height),
          size: build.size))
    }
    return canvas
  }

  /// Writes `picture` as PNG, making the directory it goes into.
  static func save(_ picture: NSBitmapImageRep, to url: URL) throws {
    guard let data = picture.representation(using: .png, properties: [:]) else {
      throw SnapshotError.notEncoded
    }
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
  }
}
