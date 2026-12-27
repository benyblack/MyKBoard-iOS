import UIKit

/// Colours close to those of Apple's keyboard. The background is all but clear, so that iOS's own shows through;
/// a fully clear one would let touches between the keys fall through too.
enum Palette {
    private static func color(_ light: UIColor, _ dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }

    private static func gray(_ white: CGFloat, _ alpha: CGFloat = 1) -> UIColor { UIColor(white: white, alpha: alpha) }

    static let clear = gray(0.5, 0.02)
    static let background = color(UIColor(red: 0.89, green: 0.90, blue: 0.92, alpha: 1), gray(0.13))
    static let key = color(.white, gray(1, 0.20))
    static let special = color(UIColor(red: 0.68, green: 0.70, blue: 0.74, alpha: 0.55), gray(1, 0.10))
    static let pressed = color(UIColor(red: 0.72, green: 0.74, blue: 0.78, alpha: 1), gray(0.45))
    static let popup = color(.white, gray(0.27))
    static let accent = UIColor.systemBlue
    static let onAccent = UIColor.white
    static let text = color(.black, .white)
    static let hint = color(gray(0.36), gray(0.70))
}
