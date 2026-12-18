import SwiftUI
import UIKit

/// PIN helpers that never need the system keyboard. The PIN is a string of digits; every part of
/// the entry UI works on that string, so the rules (4–8 digits) stay in one place.
enum PINRules {
    static let minimumLength = 4
    static let maximumLength = 8

    static func isValid(_ pin: String) -> Bool {
        (minimumLength...maximumLength).contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The text of a key press applied to the current entry, or nil when the press does nothing.
    static func applying(_ key: PINKey, to pin: String, maximumLength: Int = PINRules.maximumLength) -> String? {
        switch key {
        case .digit(let digit):
            guard pin.count < maximumLength, (0...9).contains(digit) else { return nil }
            return pin + String(digit)
        case .delete:
            return pin.isEmpty ? nil : String(pin.dropLast())
        case .clear:
            return pin.isEmpty ? nil : ""
        }
    }
}

enum PINKey: Equatable {
    case digit(Int)
    case delete
    case clear
}

/// Dots showing how many digits have been typed. The digits themselves are never shown.
struct PINDots: View {
    let count: Int
    var maximumLength = PINRules.maximumLength

    var body: some View {
        HStack(spacing: 12) {
            ForEach(0..<max(PINRules.minimumLength, min(count + 1, maximumLength)), id: \.self) { index in
                Circle()
                    .fill(index < count ? TutorPalette.ink : Color.clear)
                    .overlay(Circle().stroke(TutorPalette.rule, lineWidth: 1.5))
                    .frame(width: 14, height: 14)
            }
        }
        .frame(minHeight: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PIN")
        .accessibilityValue("\(count) digits entered")
    }
}

/// A 3×4 numeric keypad drawn by the app.
struct PINKeypad: View {
    @Binding var text: String
    var maximumLength = PINRules.maximumLength

    private let rows: [[Int]] = [[1, 2, 3], [4, 5, 6], [7, 8, 9]]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(row, id: \.self) { digit in
                        digitKey(digit)
                    }
                }
            }
            HStack(spacing: 10) {
                Button {
                    press(.clear)
                } label: {
                    keyLabel { Text("Clear").font(TutorType.caption.weight(.semibold)) }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("keypad.clear")
                .accessibilityLabel("Clear PIN")
                digitKey(0)
                Button {
                    press(.delete)
                } label: {
                    keyLabel { Image(systemName: "delete.left").font(.title3) }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("keypad.delete")
                .accessibilityLabel("Delete last digit")
            }
        }
        .frame(maxWidth: 340)
        .frame(maxWidth: .infinity)
    }

    private func digitKey(_ digit: Int) -> some View {
        Button {
            press(.digit(digit))
        } label: {
            keyLabel { Text("\(digit)").font(.system(size: 26, weight: .medium, design: .rounded)) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("keypad.\(digit)")
        .accessibilityLabel("\(digit)")
    }

    private func keyLabel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(TutorPalette.ink)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(TutorPalette.rule, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    private func press(_ key: PINKey) {
        guard let updated = PINRules.applying(key, to: text, maximumLength: maximumLength) else { return }
        text = updated
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

/// One PIN with its dots and keypad (used to unlock a profile).
struct PINEntry: View {
    @Binding var pin: String
    var caption: String? = nil

    var body: some View {
        VStack(spacing: 18) {
            PINDots(count: pin.count)
            if let caption {
                Text(caption)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
            }
            PINKeypad(text: $pin)
        }
    }
}

/// A PIN and its confirmation sharing a single keypad. Tap a row to choose which one the keypad types into.
struct PINPairEntry: View {
    @Binding var pin: String
    @Binding var confirmation: String
    var pinTitle = "PIN"

    private enum Field { case pin, confirmation }
    @State private var active: Field = .pin

    var body: some View {
        VStack(spacing: 16) {
            row(title: pinTitle, count: pin.count, field: .pin, identifier: "pin.entry")
            row(title: "Confirm PIN", count: confirmation.count, field: .confirmation, identifier: "pin.confirm")
            Text("\(PINRules.minimumLength)–\(PINRules.maximumLength) digits")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
            PINKeypad(text: Binding(
                get: { active == .pin ? pin : confirmation },
                set: { newValue in
                    if active == .pin { pin = newValue } else { confirmation = newValue }
                }
            ))
        }
        .onChange(of: pin) { _, newValue in
            // A full-length PIN has nowhere to go but the confirmation.
            if active == .pin, newValue.count >= PINRules.maximumLength { active = .confirmation }
        }
    }

    private func row(title: String, count: Int, field: Field, identifier: String) -> some View {
        Button {
            active = field
        } label: {
            VStack(spacing: 8) {
                Text(title)
                    .font(TutorType.caption.weight(.semibold))
                    .foregroundStyle(active == field ? TutorPalette.cinnabar : TutorPalette.mutedInk)
                PINDots(count: count)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(active == field ? TutorPalette.cinnabar : TutorPalette.rule, lineWidth: active == field ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
        .accessibilityValue("\(count) digits entered" + (active == field ? ", selected" : ""))
    }
}
