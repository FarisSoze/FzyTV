import Foundation

/// Text folded for matching: lower case, Latin accents and Arabic marks removed, Arabic letter forms
/// unified (أ إ آ -> ا, ى -> ي, ة -> ه), every non-letter becomes one space. The result starts and ends
/// with a space, so a whole word is found with `text.contains(" \(word) ")`.
func fold(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    out.append(" ")
    var space = true
    for r in s.lowercased().unicodeScalars {
        switch foldScalar(r) {
        case .separator:
            if !space { out.append(" ") }
            space = true
        case .drop:
            break
        case .keep(let k):
            out.append(k)
            space = false
        case .letters(let l):
            out.append(contentsOf: l.unicodeScalars)
            space = false
        }
    }
    if !space { out.append(" ") }
    return String(out)
}

/// The words of a folded text.
func foldedWords(_ folded: String) -> [String] {
    folded.split(separator: " ").map(String.init)
}

private enum Folded {
    case separator, drop
    case keep(Unicode.Scalar)
    case letters(String)
}

private func foldScalar(_ s: Unicode.Scalar) -> Folded {
    let r = s.value
    if (r >= 0x61 && r <= 0x7a) || (r >= 0x30 && r <= 0x39) { return .keep(s) }
    if r < 0x80 { return .separator }
    if let l = latinFold[r] { return .letters(l) }
    if r >= 0x0600 && r <= 0x06ff {
        if (r >= 0x064b && r <= 0x065f) || r == 0x0670 || r == 0x0640 { return .drop } // marks, tatweel
        switch r {
        case 0x0623, 0x0625, 0x0622, 0x0671: return .keep("ا")
        case 0x0649, 0x0626: return .keep("ي")
        case 0x0629: return .keep("ه")
        case 0x0624: return .keep("و")
        case 0x060c, 0x061b, 0x061f, 0x066a, 0x066b, 0x066c, 0x066d, 0x06d4: return .separator
        default: return .keep(s)
        }
    }
    if r >= 0x2000 && r <= 0x206f { return .separator } // punctuation, direction marks
    if r == 0xd7 || r == 0xa0 || r == 0xb7 || r == 0xab || r == 0xbb || r == 0xfeff { return .separator } // × nbsp · « »
    return .keep(s) // other scripts: kept as letters
}

private let latinFold: [UInt32: String] = [
    0xe0: "a", 0xe1: "a", 0xe2: "a", 0xe3: "a", 0xe4: "a", 0xe5: "a", 0xe6: "ae", 0xe7: "c",
    0xe8: "e", 0xe9: "e", 0xea: "e", 0xeb: "e", 0xec: "i", 0xed: "i", 0xee: "i", 0xef: "i",
    0xf1: "n", 0xf2: "o", 0xf3: "o", 0xf4: "o", 0xf5: "o", 0xf6: "o", 0xf8: "o", 0xf9: "u",
    0xfa: "u", 0xfb: "u", 0xfc: "u", 0xfd: "y", 0xff: "y", 0xdf: "ss", 0x107: "c", 0x10d: "c",
    0x161: "s", 0x17e: "z", 0x111: "d", 0x15f: "s", 0x131: "i", 0x11f: "g", 0x142: "l", 0x153: "oe",
]
