import SwiftUI

/// How often the strip preview draws, and whether it moves by itself.
enum PreviewPace {
  /// Whether anything of the preview's window can be seen: not while the
  /// scene is in the background, while the window is in the Dock, or while
  /// nothing of it shows (covered whole, or on another Space).
  static func windowShows(scenePhase: ScenePhase, isOccluded: Bool, isMiniaturised: Bool) -> Bool {
    scenePhase != .background && !isOccluded && !isMiniaturised
  }

  /// Frames a second: none while paused, while the window is hidden or
  /// while another page shows; half the usual in Low Power Mode.
  static func framesASecond(
    isPlaying: Bool, windowIsVisible: Bool, pageShows: Bool, lowPower: Bool
  ) -> Int {
    guard isPlaying, windowIsVisible, pageShows else { return 0 }
    return lowPower ? 15 : 30
  }

  /// The time from one frame to the next; `nil` when none is drawn.
  static func interval(
    isPlaying: Bool, windowIsVisible: Bool, pageShows: Bool, lowPower: Bool
  ) -> TimeInterval? {
    let frames = framesASecond(
      isPlaying: isPlaying, windowIsVisible: windowIsVisible, pageShows: pageShows,
      lowPower: lowPower)
    return frames > 0 ? 1 / Double(frames) : nil
  }

  /// Whether the preview plays when its page appears: not with Reduce
  /// Motion, where it stands still until Play.
  static func playsOnAppearance(reduceMotion: Bool) -> Bool {
    !reduceMotion
  }
}

/// The preview's own time: it runs only while the preview plays, so a
/// pause holds the picture and Play goes on from it. Nothing here asks a
/// clock; `now` is the caller's, on any scale that only goes forward.
struct PreviewMoment: Equatable, Sendable {
  /// What was played before the last Play.
  private var played: TimeInterval = 0
  /// When the last Play was, while playing.
  private var playingSince: TimeInterval?

  init() {}

  var isPlaying: Bool { playingSince != nil }

  /// The preview's time at `now`.
  func time(at now: TimeInterval) -> TimeInterval {
    guard let playingSince else { return played }
    return played + max(now - playingSince, 0)
  }

  mutating func play(at now: TimeInterval) {
    guard playingSince == nil else { return }
    playingSince = now
  }

  mutating func pause(at now: TimeInterval) {
    guard playingSince != nil else { return }
    played = time(at: now)
    playingSince = nil
  }
}

/// Whether the preview plays: what the window keeps of Play and Pause, and
/// whether Reduce Motion holds it still for now. The hold is never stored.
struct PreviewPlay: Equatable {
  /// The person's own choice, kept by the window.
  var stored: Bool
  /// Reduce Motion holds a preview that would play.
  var isHeld: Bool

  var isPlaying: Bool { stored && !isHeld }

  /// The setting came on: whatever plays is held. It went off: nothing is
  /// held, and what the person paused stays paused.
  mutating func reduceMotionChanged(to isOn: Bool) { isHeld = isOn }

  /// The button: Pause while it plays, Play otherwise. Play lets go of the
  /// hold; only the person's own choice is stored.
  mutating func pressed() {
    if isPlaying {
      stored = false
    } else {
      stored = true
      isHeld = false
    }
  }
}

extension PreviewPlay {
  /// The preview of `serial` as the window has it.
  @MainActor init(of serial: String, in window: WindowState) {
    self.init(
      stored: window.lightingSelection(of: serial).isPlaying,
      isHeld: window.previewIsHeld(on: serial))
  }

  /// Play or Pause, from the card's button or the menu's item: the press,
  /// given back to the window.
  @MainActor static func press(on serial: String, in window: WindowState) {
    var play = PreviewPlay(of: serial, in: window)
    play.pressed()
    window.setPreviewHeld(play.isHeld, on: serial)
    var selection = window.lightingSelection(of: serial)
    selection.isPlaying = play.stored
    window.setLightingSelection(selection, of: serial)
  }
}
