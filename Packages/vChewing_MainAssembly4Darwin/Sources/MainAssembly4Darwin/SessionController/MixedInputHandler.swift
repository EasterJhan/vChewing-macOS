// MixedInputHandler.swift
// Mixed Input Mode - Delayed Evaluation Logic
// =============================================
// Keystrokes accumulate in an English raw buffer.
// Only when a tone key (3, 4, 6, 7) or space is pressed does the system
// attempt to interpret the buffer as a Dachen bopomofo sequence and
// look up Chinese candidates from vChewing's language model.

import Tekkon

// MARK: - MixedInputHandler

/// Manages the raw keystroke buffer and bopomofo validation
/// for the mixed input (delayed evaluation) mode.
final class MixedInputHandler {
  /// Raw keystroke buffer (English/number characters).
  private(set) var rawBuffer: String = ""
  /// Tekkon composer instance for bopomofo validation (Dachen layout).
  private var composer = Tekkon.Composer(arrange: .ofDachen)

  var isEmpty: Bool { rawBuffer.isEmpty }

  // MARK: - Buffer Operations

  func appendToBuffer(_ char: String) { rawBuffer += char }

  func removeLastFromBuffer() {
    guard !rawBuffer.isEmpty else { return }
    rawBuffer.removeLast()
  }

  func clearBuffer() { rawBuffer = "" }

  func recordCommit() {
    rawBuffer = ""
  }

  // MARK: - Tone Key Detection

  /// Dachen tone keys: 3=ˇ(3rd), 4=ˋ(4th), 6=ˊ(2nd), 7=˙(neutral).
  /// Space (1st tone) is handled separately.
  func isToneKey(_ char: String) -> Bool {
    ["3", "4", "6", "7"].contains(char)
  }

  // MARK: - Bopomofo Validation

  /// Feed the full key sequence (buffer + trigger) through Tekkon
  /// and check whether it forms a valid, complete bopomofo syllable.
  /// - Returns: `(isValid, reading)` where `reading` is e.g. "ㄅㄚ".
  func validate(_ keys: String) -> (isValid: Bool, reading: String?) {
    composer.clear()
    for char in keys {
      composer.receiveKey(fromString: String(char))
    }
    let isValid = composer.isPronounceable && composer.hasIntonation()
    guard isValid else { return (false, nil) }
    return (true, composer.getComposition())
  }
}
