/// Data-driven Singlish-to-Sinhala Unicode phonetic transliteration engine.
///
/// Generates standard Sinhala Unicode (U+0D80–U+0DFF) using longest-match-first
/// tokenization with case-sensitive mappings, conjuncts, and special sequences.
class SinhalaTransliterator {
  const SinhalaTransliterator._();

  static final Map<String, String> _table = _buildMappingTable();
  static final int _maxTokenLength =
      _table.keys.fold<int>(0, (m, k) => k.length > m ? k.length : m);

  /// Vowel-sign suffixes: Singlish vowel -> Sinhala dependent vowel sign.
  /// Bare consonant (empty vowel) uses hal kirima (U+0DCA '්').
  static const Map<String, String> _vowelSigns = {
    '': '\u0DCA', // ් (hal kirima)
    'a': '', // inherent 'a'
    'aa': '\u0DCF', // ා
    'A': '\u0DD0', // ැ
    'Aa': '\u0DD1', // ෑ
    'ae': '\u0DD1', // ෑ
    'i': '\u0DD2', // ි
    'ee': '\u0DD3', // ී
    'ie': '\u0DD3', // ී
    'u': '\u0DD4', // ු
    'uu': '\u0DD6', // ූ
    'oo': '\u0DD6', // ූ
    'e': '\u0DD9', // ෙ
    'ea': '\u0DDA', // ේ
    'ei': '\u0DDA', // ේ
    'o': '\u0DDC', // ො
    'oe': '\u0DDD', // ෝ
    'au': '\u0DDE', // ෞ
    'I': '\u0DDB', // ෛ
  };

  /// Consonant bases: Singlish onset -> Sinhala base consonant(s).
  static const Map<String, String> _consonants = {
    'k': '\u0D9A', // ක
    'kh': '\u0D9B', // ඛ
    'g': '\u0D9C', // ග
    'gh': '\u0D9D', // ඝ
    'ch': '\u0DA0', // ච
    'Ch': '\u0DA1', // ඡ
    'j': '\u0DA2', // ජ
    'jh': '\u0DA3', // ඣ
    't': '\u0DA7', // ට
    'T': '\u0DA8', // ඨ
    'd': '\u0DA9', // ඩ
    'D': '\u0DAA', // ඪ
    'th': '\u0DAD', // ත
    'Th': '\u0DAE', // ථ
    'dh': '\u0DAF', // ද
    'Dh': '\u0DB0', // ධ
    'n': '\u0DB1', // න
    'N': '\u0DAB', // ණ
    'p': '\u0DB4', // ප
    'ph': '\u0DB5', // ඵ
    'b': '\u0DB6', // බ
    'bh': '\u0DB7', // භ
    'B': '\u0DB9', // ඹ
    'm': '\u0DB8', // ම
    'y': '\u0DBA', // ය
    'r': '\u0DBB', // ර
    'l': '\u0DBD', // ල
    'L': '\u0DC5', // ළ
    'w': '\u0DC0', // ව
    'v': '\u0DC0', // ව
    's': '\u0DC3', // ස
    'sh': '\u0DC1', // ශ
    'Sh': '\u0DC2', // ෂ
    'h': '\u0DC4', // හ
    'f': '\u0DC6', // ෆ
    'GN': '\u0DA5', // ඥ
    'KN': '\u0DA4', // ඤ
    'nnd': '\u0DAC', // ඬ
    'nndh': '\u0DB3', // ඳ
    'nng': '\u0D9F', // ඟ
    // K-series conjuncts & rakaransaya (with ZWJ U+200D for proper glyph joining)
    'kr': '\u0D9A\u0DCA\u200D\u0DBB', // ක්‍ර
    'kY': '\u0D9A\u0DCA\u200D\u0DBA', // ක්‍ය
    r'\rk': '\u0DBB\u0DCA\u200D\u0D9A', // ර්ක
  };

  /// Standalone vowels & special sequences.
  static const Map<String, String> _standalone = {
    'a': '\u0D85', // අ
    'aa': '\u0D86', // ආ
    'A': '\u0D87', // ඇ
    'Aa': '\u0D88', // ඈ
    'ae': '\u0D88', // ඈ
    'i': '\u0D89', // ඉ
    'ee': '\u0D8A', // ඊ
    'ie': '\u0D8A', // ඊ
    'u': '\u0D8B', // උ
    'uu': '\u0D8C', // ඌ
    'oo': '\u0D8C', // ඌ
    'e': '\u0D91', // එ
    'ea': '\u0D92', // ඒ
    'ei': '\u0D92', // ඒ
    'o': '\u0D94', // ඔ
    'oe': '\u0D95', // ඕ
    'au': '\u0D96', // ඖ
    'I': '\u0D93', // ඓ
    'q': '\u0DA3', // ඣ
    r'a\n': '\u0D85\u0D82', // අං
    'ang': '\u0D85\u0D82', // අං
    r'a\h': '\u0D85\u0D83', // අඃ
    r'\n': '\u0D82', // ං
    'ng': '\u0D82', // ං
    r'\h': '\u0D83', // ඃ
    r'\N': '\u0DAC', // ඬ
    r'\R': '\u0D8D', // ඍ
  };

  static Map<String, String> _buildMappingTable() {
    final map = <String, String>{};
    map.addAll(_standalone);

    for (final cEntry in _consonants.entries) {
      for (final vEntry in _vowelSigns.entries) {
        final key = '${cEntry.key}${vEntry.key}';
        final value = '${cEntry.value}${vEntry.value}';
        map[key] = value;
      }
    }

    // Explicit Lu / Luu overrides (ළු / ළූ)
    map['Lu'] = '\u0DC5\u0DD4';
    map['Luu'] = '\u0DC5\u0DD6';
    return map;
  }

  /// Transliterates a complete Singlish string into standard Sinhala Unicode
  /// using longest-match-first tokenization.
  static String transliterate(String input) {
    if (input.isEmpty) return '';
    final out = StringBuffer();
    int i = 0;

    while (i < input.length) {
      String? matchedKey;
      String? matchedVal;
      final maxLen = (input.length - i) < _maxTokenLength
          ? (input.length - i)
          : _maxTokenLength;

      for (int len = maxLen; len >= 1; len--) {
        final candidate = input.substring(i, i + len);
        final val = _table[candidate];
        if (val != null) {
          matchedKey = candidate;
          matchedVal = val;
          break;
        }
      }

      if (matchedKey != null && matchedVal != null) {
        out.write(matchedVal);
        i += matchedKey.length;
      } else {
        out.write(input[i]);
        i++;
      }
    }

    return out.toString();
  }

  /// Returns true if [prefix] is a strict prefix of any longer valid token
  /// (used to hold an incomplete phonetic token in pending state while typing).
  static bool hasLongerMatchPrefix(String prefix) {
    if (prefix.isEmpty) return false;
    for (final key in _table.keys) {
      if (key.length > prefix.length && key.startsWith(prefix)) {
        return true;
      }
    }
    return false;
  }
}
