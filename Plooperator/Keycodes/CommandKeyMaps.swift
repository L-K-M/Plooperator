import Carbon.HIToolbox
import Foundation
import Synchronization

/// What the letter, digit and punctuation keys type while ⌘ is held, for keyboard layouts read
/// from macOS. macOS matches menu shortcuts against these characters, and they aren't always what
/// the keys type: Swiss German keys type the same either way, but Russian, Greek and Dvorak -
/// QWERTY ⌘ type QWERTY letters while ⌘ is held, and Tifinagh - AZERTY types AZERTY letters.
///
/// The maps are kept by input source ID, so that code holding only a layout's `KeyboardLayoutMap`
/// (`MacShortcuts`, the macro editor's key menus) finds them. `KeyboardLayoutMonitor` reads the map
/// of each layout before it publishes the layout. Layouts built by hand (in tests) have none
/// unless one is registered for them.
enum CommandKeyMaps {
    private static let maps = Mutex<[String: KeyboardLayoutMap]>([:])

    /// What keys type while ⌘ is held with `layout`, as a map of strokes without modifiers, or nil
    /// if no map was read or registered for its input source ID.
    static func map(for layout: KeyboardLayoutMap) -> KeyboardLayoutMap? {
        maps.withLock { $0[layout.identifier] }
    }

    /// Keeps `map` as what keys type while ⌘ is held with the layout of the same identifier,
    /// replacing an earlier map.
    static func register(_ map: KeyboardLayoutMap) {
        maps.withLock { $0[map.identifier] = map }
    }

    /// Reads what the letter, digit and punctuation keys type while ⌘ is held with `source`
    /// (`UCKeyTranslate`, keys by position through `MacKeyMapping`), keeps it with `register(_:)`
    /// and returns it. Nil if macOS has no key layout data for the source. Text Input Sources
    /// calls belong on the main thread.
    @MainActor
    @discardableResult
    static func read(source: TISInputSource) -> KeyboardLayoutMap? {
        guard let identifier = string(kTISPropertyInputSourceID, of: source),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        let keyboardType = UInt32(LMGetKbdType())
        let commandState = UInt32((cmdKey >> 8) & 0xFF)
        var characters: [LayoutKeyStroke: String] = [:]
        layoutData.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in UInt16(0)..<128 {
                guard let usage = MacKeyMapping.hidUsage(forVirtualKey: code), KeyDescriber.isCharacterKey(usage) else {
                    continue
                }
                var deadKeyState: UInt32 = 0
                var length = 0
                var units = [UniChar](repeating: 0, count: 8)
                // Without dead key processing, a dead key gives its accent, as a key cap shows it.
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), commandState, keyboardType,
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState, units.count,
                                            &length, &units)
                guard status == noErr, length > 0 else { continue }
                let typed = String(decoding: units.prefix(length), as: UTF16.self)
                guard typed.contains(where: { !$0.isWhitespace }),
                      !typed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                    continue
                }
                characters[LayoutKeyStroke(usage)] = typed
            }
        }
        let name = string(kTISPropertyLocalizedName, of: source) ?? identifier
        let map = KeyboardLayoutMap(identifier: identifier, name: name, characters: characters)
        register(map)
        return map
    }

    private static func string(_ property: CFString, of source: TISInputSource) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, property) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
}
