import Foundation

/// A note the action picker shows under a layer action where the action's description alone
/// would mislead: a warning when the action changes nothing, or what it does on its own button's
/// layer.
struct LayerActionNote: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// The action changes nothing. Shown as a warning.
        case noEffect
        /// The action turns its own layer off. Shown as information: it works, as a way back.
        case turnsLayerOff
    }

    let kind: Kind
    let text: String
}

extension KeyDescriber {
    /// The note for `keycode` on a button on `layer`, or nil if its description says it all.
    ///
    /// It warns about actions that switch layer 0 on or off, on a button on any layer. QMK reads
    /// a button from layer 0 whenever the layers that are on leave it transparent
    /// (`layer_switch_get_layer`), so layer 0's own bit never decides which action a button runs.
    ///
    /// It explains MO, OSL and TT on their own button's layer. A button's action on a layer only
    /// runs while that layer is on, so an action for the same layer can only turn it off. The
    /// layer is on because something turned it on (`layer_state`) or because DF or PDF made it
    /// the base (`default_layer_state`). Letting go of MO calls `layer_off`. After a single tap
    /// of OSL, so does the next press of another button, unless that press only holds a
    /// modifier: a modifier keycode, a one-shot modifier or a mod-tap held rather than tapped.
    /// Modified keys such as LGUI(KC_C) end it (`process_action`). So does LM, except with right
    /// ⇧⌥⌘, whose modifier byte 0xE0 reads as KC_LCTL; the action picker doesn't offer LM, so
    /// the note leaves it out. The one-shot layer ends before the pressed key's own action runs,
    /// so a press of TG, MO or OSL for the same layer turns it on again. TT
    /// inverts the layer on a hold and on the TAPPING_TOGGLE-th tap (quantum/action.c). None of
    /// them touch the base. `LayerKeymap` counts MO, OSL and TT on their own layer as a way back
    /// too.
    ///
    /// The OSL note assumes one-shot keys are on (`keymap_config.oneshot_enable`), as they are
    /// unless One Shot Off or Toggle One Shot turned them off; then OSL works like MO, which
    /// turns the layer off too. The action picker lists neither, so the note leaves that out.
    func layerNote(for keycode: UInt16, onLayer layer: Int) -> LayerActionNote? {
        guard case .layer(let operation, let target) = KeyAction(rawValue: keycode) else { return nil }

        if target == 0 {
            switch operation {
            case .momentary, .oneShot, .toggle, .tapToggle:
                return LayerActionNote(kind: .noEffect, text: "\(layerReference(0).capitalizedFirst) is always on underneath the other layers, so turning it on or off doesn't give any button a different action.")
            case .to, .defaultLayer, .persistentDefault:
                // TO(0) turns the other layers off; DF(0) and PDF(0) undo another base layer.
                return nil
            }
        }

        guard target == layer else { return nil }
        let reference = layerReference(layer)
        switch operation {
        case .momentary:
            return LayerActionNote(kind: .turnsLayerOff, text: "Letting go of this button turns \(reference) off, unless you made it the base layer.")
        case .oneShot:
            return LayerActionNote(kind: .turnsLayerOff, text: "If you tap this button once, \(reference) turns off after your next press of another button, unless that button turns it on again or you made it the base layer. Modifier keys such as Shift don't count, and neither does holding a key for its modifier. Shortcuts such as ⌘C count.")
        case .tapToggle:
            return LayerActionNote(kind: .turnsLayerOff, text: "Because this button is on \(reference), it works the other way round: holding it turns the layer off until you let go, and tapping it several times in a row (5 by default) turns it off, unless you made it the base layer.")
        case .toggle, .to, .defaultLayer, .persistentDefault:
            // Their descriptions are right on their own layer too.
            return nil
        }
    }
}
