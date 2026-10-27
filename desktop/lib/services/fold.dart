/// Text folded for matching: lower case, Latin accents and Arabic marks removed, Arabic letter forms
/// unified (أ إ آ -> ا, ى -> ي, ة -> ه), every non-letter becomes one space. The result starts and ends
/// with a space, so a whole word is found with `text.contains(' $word ')`.
String fold(String s) {
  final out = StringBuffer(' ');
  var space = true;
  for (final r in s.toLowerCase().runes) {
    final m = _map(r);
    if (m == null) {
      if (!space) out.write(' ');
      space = true;
    } else if (m.isNotEmpty) {
      out.write(m);
      space = false;
    }
  }
  if (!space) out.write(' ');
  return out.toString();
}

/// The words of [s] after [fold].
Iterable<String> foldedWords(String folded) => folded.split(' ').where((w) => w.isNotEmpty);

/// null = separator, '' = drop, else the folded letters.
String? _map(int r) {
  if ((r >= 0x61 && r <= 0x7a) || (r >= 0x30 && r <= 0x39)) return String.fromCharCode(r);
  if (r < 0x80) return null;
  final latin = _latin[r];
  if (latin != null) return latin;
  if (r >= 0x0600 && r <= 0x06ff) {
    if ((r >= 0x064b && r <= 0x065f) || r == 0x0670 || r == 0x0640) return ''; // marks, tatweel
    switch (r) {
      case 0x0623: case 0x0625: case 0x0622: case 0x0671:
        return 'ا';
      case 0x0649:
        return 'ي';
      case 0x0629:
        return 'ه';
      case 0x0624:
        return 'و';
      case 0x0626:
        return 'ي';
      case 0x060c: case 0x061b: case 0x061f: case 0x066a: case 0x066b: case 0x066c: case 0x066d: case 0x06d4:
        return null;
    }
    return String.fromCharCode(r);
  }
  if (r >= 0x2000 && r <= 0x206f) return null; // punctuation, direction marks
  if (r == 0xd7 || r == 0xa0 || r == 0xb7 || r == 0xab || r == 0xbb || r == 0xfeff) return null; // × nbsp · « »
  if (r >= 0xfe70 && r <= 0xfeff) return String.fromCharCode(r);
  return String.fromCharCode(r); // other scripts: keep as letters
}

const _latin = <int, String>{
  0xe0: 'a', 0xe1: 'a', 0xe2: 'a', 0xe3: 'a', 0xe4: 'a', 0xe5: 'a', 0xe6: 'ae', 0xe7: 'c',
  0xe8: 'e', 0xe9: 'e', 0xea: 'e', 0xeb: 'e', 0xec: 'i', 0xed: 'i', 0xee: 'i', 0xef: 'i',
  0xf1: 'n', 0xf2: 'o', 0xf3: 'o', 0xf4: 'o', 0xf5: 'o', 0xf6: 'o', 0xf8: 'o', 0xf9: 'u',
  0xfa: 'u', 0xfb: 'u', 0xfc: 'u', 0xfd: 'y', 0xff: 'y', 0xdf: 'ss', 0x107: 'c', 0x10d: 'c',
  0x161: 's', 0x17e: 'z', 0x111: 'd', 0x15f: 's', 0x131: 'i', 0x11f: 'g', 0x142: 'l', 0x153: 'oe',
};
