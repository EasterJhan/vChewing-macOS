// (c) 2021 and onwards The vChewing Project (MIT-NTL License).
// ====================
// This code is released under the MIT license (SPDX-License-Identifier: MIT)
// ... with NTL restriction stating that:
// No trademark license is granted to use the trade names, trademarks, service
// marks, or product names of Contributor, except as required to fulfill notice
// requirements defined in MIT License.

// MARK: - Mixed Input Mode Event Handling

extension InputSession {
  /// Pre-processes key events when mixed input mode is active.
  /// Returns `true` if the event was handled, `false` to pass through
  /// to vChewing's normal pipeline, or `nil` if not applicable.
  func handleMixedInput(event: KBEvent) -> Bool? {
    guard inputHandler != nil else { return nil }

    // 0. Candidate window active — let vChewing handle all keys.
    if state.isCandidateContainer { return nil }

    let char = event.text

    // 1. Backspace — remove last char from buffer.
    if event.keyCode == KeyCode.kBackSpace.rawValue {
      if !mixedInputHandler.isEmpty {
        mixedInputHandler.removeLastFromBuffer()
        if mixedInputHandler.isEmpty, inputHandler?.assembler.isEmpty == true {
          switchState(.ofEmpty())
        } else {
          switchState(mixedInputDisplayState())
        }
        return true
      }
      return nil // Let vChewing handle (deletes from assembler).
    }

    // 2. Enter — commit assembler content + raw buffer.
    if event.keyCode == KeyCode.kCarriageReturn.rawValue
      || event.keyCode == KeyCode.kLineFeed.rawValue {
      let hasAssembled = inputHandler?.assembler.isEmpty == false
      if !mixedInputHandler.isEmpty || hasAssembled {
        var fullText = ""
        if hasAssembled, let handler = inputHandler {
          fullText = handler.committableDisplayText(sansReading: true)
          handler.clear()
        }
        fullText += mixedInputHandler.rawBuffer
        mixedInputHandler.clearBuffer()
        switchState(.ofCommitting(textToCommit: fullText))
        return true
      }
      return nil
    }

    // 3. Escape — clear buffer and assembler.
    if event.keyCode == KeyCode.kEscape.rawValue {
      if !mixedInputHandler.isEmpty || inputHandler?.assembler.isEmpty == false {
        mixedInputHandler.clearBuffer()
        inputHandler?.clear()
        switchState(.ofEmpty())
        return true
      }
      return nil
    }

    // 4. Tone keys (3, 4, 6, 7) — trigger bopomofo validation.
    if mixedInputHandler.isToneKey(char) {
      return handleMixedToneOrSpace(trigger: char)
    }

    // 5. Space — trigger bopomofo validation (1st tone).
    if event.keyCode == KeyCode.kSpace.rawValue {
      if !mixedInputHandler.isEmpty {
        return handleMixedToneOrSpace(trigger: " ")
      }
      return nil // Empty buffer — let vChewing output a normal space.
    }

    // 6. Regular ASCII characters — accumulate in buffer.
    if char.count == 1, let c = char.first, c.isASCII,
       (c.isLetter || c.isNumber || ";,./-".contains(c)) {
      mixedInputHandler.appendToBuffer(char)
      switchState(mixedInputDisplayState())
      return true
    }

    // 6.5. Navigation keys — pass through to vChewing for cursor movement.
    let navKeys: Set<UInt16> = [
      KeyCode.kLeftArrow.rawValue, KeyCode.kRightArrow.rawValue,
      KeyCode.kDownArrow.rawValue, KeyCode.kUpArrow.rawValue,
      KeyCode.kHome.rawValue, KeyCode.kEnd.rawValue,
      KeyCode.kPageUp.rawValue, KeyCode.kPageDown.rawValue,
      KeyCode.kTab.rawValue,
    ]
    if navKeys.contains(event.keyCode) {
      if !mixedInputHandler.isEmpty {
        // Flush rawBuffer as English text before navigating.
        // Use commit(text:) directly — does NOT clear assembler.
        let text = mixedInputHandler.rawBuffer
        mixedInputHandler.clearBuffer()
        commit(text: text)
      }
      return nil // Let vChewing handle cursor movement / candidate window.
    }

    // 7. Other keys: if buffer is non-empty, commit assembler + buffer first.
    let hasAssembled7 = inputHandler?.assembler.isEmpty == false
    if !mixedInputHandler.isEmpty || hasAssembled7 {
      var fullText = ""
      if hasAssembled7, let handler = inputHandler {
        fullText = handler.committableDisplayText(sansReading: true)
        handler.clear()
      }
      fullText += mixedInputHandler.rawBuffer
      mixedInputHandler.clearBuffer()
      switchState(.ofCommitting(textToCommit: fullText))
    }
    return nil
  }

  // MARK: - Tone / Space Trigger

  /// Validates buffer + trigger as bopomofo, then injects the reading
  /// into Megrez compositor for context-aware phrase selection.
  private func handleMixedToneOrSpace(trigger: String) -> Bool {
    guard let inputHandler = inputHandler else { return false }

    let buffer = mixedInputHandler.rawBuffer

    // Dachen bopomofo: max 3 keys + 1 tone = 4 total.
    // If buffer > 3 chars, it can't be a single syllable — skip validation.
    if buffer.count > 3 {
      if trigger == " " {
        // Space on long buffer → commit as English, clear for fresh input.
        commitMixedBufferAsEnglish(appendText: " ")
        return true
      }
      // Tone key on long buffer → just append (might be a number).
      mixedInputHandler.appendToBuffer(trigger)
      switchState(mixedInputDisplayState())
      return true
    }

    let fullInput = buffer + trigger
    let (isValid, reading) = mixedInputHandler.validate(fullInput)

    if isValid, let reading = reading {
      // Inject reading into Megrez compositor.
      mixedInputHandler.clearBuffer()
      inputHandler.composer.clear()
      vCLog("MixedInput: injecting reading '\(reading)' into assembler")
      guard inputHandler.assembler.insertKey(reading) else {
        // Reading not in LM — restore buffer content.
        mixedInputHandler.appendToBuffer(fullInput)
        switchState(mixedInputDisplayState())
        return true
      }
      inputHandler.assembler.assemble()
      // Apply saved POM suggestions so user's previous selections are remembered.
      inputHandler.retrievePOMSuggestions(apply: true)
      let newState = inputHandler.generateStateOfInputting(sansReading: true)
      switchState(newState)
      return true
    }

    // Validation failed.
    if trigger == " " {
      // Space failed → commit buffer + space as English, start fresh.
      commitMixedBufferAsEnglish(appendText: " ")
      return true
    }
    // Tone key failed → absorb into buffer (user might still be typing).
    mixedInputHandler.appendToBuffer(trigger)
    switchState(mixedInputDisplayState())
    return true
  }

  /// Commits rawBuffer + optional suffix as English text, clearing buffer for fresh input.
  private func commitMixedBufferAsEnglish(appendText: String = "") {
    let text = mixedInputHandler.rawBuffer + appendText
    mixedInputHandler.clearBuffer()
    if let handler = inputHandler, !handler.assembler.isEmpty {
      let assembled = handler.committableDisplayText(sansReading: true)
      handler.clear()
      switchState(.ofCommitting(textToCommit: assembled + text))
    } else {
      switchState(.ofCommitting(textToCommit: text))
    }
  }

  // MARK: - Display Helper

  /// Generates an `.ofInputting` state combining assembled text + raw buffer.
  private func mixedInputDisplayState() -> IMEState {
    // If assembler has content, prepend the assembled text.
    if let handler = inputHandler, !handler.assembler.isEmpty {
      var state = handler.generateStateOfInputting(sansReading: true)
      if !mixedInputHandler.isEmpty {
        state.data.displayTextSegments.append(mixedInputHandler.rawBuffer)
        state.data.cursor = state.data.displayTextSegments.joined().count
      }
      return state
    }
    // No assembled text yet — just show raw buffer.
    return IMEState.ofInputting(
      displayTextSegments: [mixedInputHandler.rawBuffer],
      cursor: mixedInputHandler.rawBuffer.count
    )
  }
}
