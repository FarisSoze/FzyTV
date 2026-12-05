import SwiftUI
import UIKit

/// Thmanyah Sans everywhere (regular / medium, no bold).
enum ThWeight {
    case light, regular, medium
    var name: String {
        switch self {
        case .light: return "thmanyahsans-Light"
        case .regular: return "thmanyahsans-Regular"
        case .medium: return "thmanyahsans-Medium"
        }
    }
}

/// The type scale, in TV points. Every `.th(_:)` call uses one of these seven sizes.
///   20 micro (chips, badges) · 22 caption · 25 footnote · 29 body · 36 section title · 46 headline · 60 display
/// Sizes are scaled per device (`UI.f`) and never drawn smaller than `UI.minText`.
extension Font {
    static func th(_ size: CGFloat, _ weight: ThWeight = .regular) -> Font {
        .custom(weight.name, size: max(size * UI.f, UI.minText))
    }
}

enum Typography {
    /// Tab bar titles are UIKit, so they're styled through UIKit.
    static func applyUIKit() {
        let size = 29 * UI.k
        let normal = UIFont(name: ThWeight.regular.name, size: size) ?? .systemFont(ofSize: size)
        let strong = UIFont(name: ThWeight.medium.name, size: size) ?? .boldSystemFont(ofSize: size)
        let item = UITabBarItem.appearance()
        item.setTitleTextAttributes([.font: normal], for: .normal)
        item.setTitleTextAttributes([.font: strong], for: .selected)
        item.setTitleTextAttributes([.font: strong], for: .focused)
    }
}

extension String {
    /// Adds an elegant elongation (tatweel ـ) to each Arabic word of 3+ letters,
    /// near the middle, only where the two letters actually connect.
    /// "مباشر" → "مبـاشر", "أفلام" → "أفلـام".
    var tw: String {
        split(separator: " ", omittingEmptySubsequences: false).map { Self.elongate(String($0)) }.joined(separator: " ")
    }

    /// Like `tw`, but with a longer stroke (n tatweels): "فارس" -> "فـــارس".
    func stretched(_ n: Int) -> String {
        let one = self.tw
        guard one != self, n > 1 else { return one }
        return one.replacingOccurrences(of: "ـ", with: String(repeating: "ـ", count: n))
    }

    private static let nonJoiningLeft: Set<Character> = ["ا", "أ", "إ", "آ", "د", "ذ", "ر", "ز", "و", "ؤ", "ة", "ى", "ء", "ـ"]

    private static func isArabicLetter(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first?.value else { return false }
        return (0x0621...0x064A).contains(u) && u != 0x0640
    }

    private static func elongate(_ word: String) -> String {
        let chars = Array(word)
        guard chars.count >= 3, chars.allSatisfy({ isArabicLetter($0) }), !chars.contains("ـ") else { return word }
        // Try the middle first, then step outwards; never the first letter's own start or the last letter.
        let mid = chars.count / 2
        var order: [Int] = []
        for d in 0..<chars.count {
            if mid - d >= 0 { order.append(mid - d) }
            if d > 0, mid + d < chars.count { order.append(mid + d) }
        }
        for i in order where i < chars.count - 1 {
            // Skip the "ال" prefix so the stroke falls inside the word itself.
            if i <= 1, chars.count > 4, chars[0] == "ا", chars[1] == "ل" { continue }
            if !nonJoiningLeft.contains(chars[i]) && isArabicLetter(chars[i + 1]) {
                var out = chars
                out.insert("ـ", at: i + 1)
                return String(out)
            }
        }
        return word
    }
}
