import SwiftUI

/// Black and gold, like an arcade with its lights down.
enum Theme {
    static let gold = Color(red: 0.93, green: 0.71, blue: 0.25)
    static let bronze = Color(red: 0.66, green: 0.40, blue: 0.14)
    static let brass = Color(red: 0.98, green: 0.87, blue: 0.58)
    static let night = Color(red: 0.035, green: 0.028, blue: 0.022)
}

extension View {
    /// The main button of several, in gold or something like it: with dark words, unless the window's behind another and it's lost its colour.
    func goldButton(_ c: Color = Theme.gold) -> some View { modifier(GoldButton(colour: c)) }
}
private struct GoldButton: ViewModifier {
    let colour: Color
    @Environment(\.appearsActive) private var active
    func body(content: Content) -> some View { content.buttonStyle(.borderedProminent).tint(colour).foregroundStyle(active ? Color.black : .primary) }
}
