import SwiftUI

enum TutorPalette {
    static let paper = Color(red: 0.965, green: 0.949, blue: 0.914)
    static let card = Color(red: 0.995, green: 0.985, blue: 0.957)
    static let ink = Color(red: 0.145, green: 0.173, blue: 0.188)
    static let mutedInk = Color(red: 0.392, green: 0.420, blue: 0.424)
    static let cinnabar = Color(red: 0.714, green: 0.239, blue: 0.180)
    static let success = Color(red: 0.220, green: 0.443, blue: 0.314)
    static let rule = Color(red: 0.843, green: 0.816, blue: 0.765)
    static let paleRed = Color(red: 0.953, green: 0.886, blue: 0.851)
}

enum TutorType {
    static let display = Font.system(size: 38, weight: .regular, design: .serif)
    static let title = Font.system(size: 24, weight: .medium, design: .serif)
    static let body = Font.system(size: 16, weight: .regular, design: .rounded)
    static let caption = Font.system(size: 12, weight: .medium, design: .rounded)
}

struct PaperCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(22)
            .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(TutorPalette.rule.opacity(0.7), lineWidth: 1)
            }
    }
}

extension View {
    func paperCard() -> some View {
        modifier(PaperCard())
    }
}
