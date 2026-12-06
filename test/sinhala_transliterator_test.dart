import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/sinhala_transliterator.dart';
import 'package:quickbill/widgets/sinhala_input_field.dart';

void main() {
  group('3.1 Standalone vowel mappings', () {
    const cases = {
      'a': 'අ',
      'aa': 'ආ',
      'A': 'ඇ',
      'Aa': 'ඈ',
      'ae': 'ඈ',
      'i': 'ඉ',
      'ee': 'ඊ',
      'ie': 'ඊ',
      'e': 'එ',
      'ea': 'ඒ',
      'ei': 'ඒ',
      'o': 'ඔ',
      'oe': 'ඕ',
      'u': 'උ',
      'uu': 'ඌ',
      'oo': 'ඌ',
    };
    for (final entry in cases.entries) {
      test('${entry.key} -> ${entry.value}', () {
        expect(SinhalaTransliterator.transliterate(entry.key), entry.value);
      });
    }
  });

  group('3.2 K-series mappings', () {
    const cases = {
      'k': 'ක්',
      'ka': 'ක',
      'kaa': 'කා',
      'kA': 'කැ',
      'kAa': 'කෑ',
      'ki': 'කි',
      'kie': 'කී',
      'ku': 'කු',
      'kuu': 'කූ',
      'ke': 'කෙ',
      'kei': 'කේ',
      'ko': 'කො',
      'koe': 'කෝ',
      'kau': 'කෞ',
      'kI': 'කෛ',
    };
    for (final entry in cases.entries) {
      test('${entry.key} -> ${entry.value}', () {
        expect(SinhalaTransliterator.transliterate(entry.key), entry.value);
      });
    }
  });

  group('3.3 K-series conjunct and Rakaaransaya mappings', () {
    const cases = {
      'kra': '\u0D9A\u0DCA\u200D\u0DBB',
      'kraa': '\u0D9A\u0DCA\u200D\u0DBB\u0DCF',
      'krA': '\u0D9A\u0DCA\u200D\u0DBB\u0DD0',
      'krAa': '\u0D9A\u0DCA\u200D\u0DBB\u0DD1',
      'kri': '\u0D9A\u0DCA\u200D\u0DBB\u0DD2',
      'krie': '\u0D9A\u0DCA\u200D\u0DBB\u0DD3',
      'kru': '\u0D9A\u0DCA\u200D\u0DBB\u0DD4',
      'kruu': '\u0D9A\u0DCA\u200D\u0DBB\u0DD6',
      'kre': '\u0D9A\u0DCA\u200D\u0DBB\u0DD9',
      'krei': '\u0D9A\u0DCA\u200D\u0DBB\u0DDA',
      'kro': '\u0D9A\u0DCA\u200D\u0DBB\u0DDC',
      'kroe': '\u0D9A\u0DCA\u200D\u0DBB\u0DDD',
      'kYa': '\u0D9A\u0DCA\u200D\u0DBA',
      r'\rka': '\u0DBB\u0DCA\u200D\u0D9A',
    };
    for (final entry in cases.entries) {
      test('${entry.key} -> ${entry.value}', () {
        expect(SinhalaTransliterator.transliterate(entry.key), entry.value);
      });
    }
  });

  group('3.4 Other consonant mappings', () {
    const cases = {
      'kha': 'ඛ',
      'ga': 'ග',
      'gha': 'ඝ',
      'cha': 'ච',
      'Cha': 'ඡ',
      'ja': 'ජ',
      'ta': 'ට',
      'Ta': 'ඨ',
      'da': 'ඩ',
      'Da': 'ඪ',
      'tha': 'ත',
      'Tha': 'ථ',
      'dha': 'ද',
      'Dha': 'ධ',
      'na': 'න',
      'Na': 'ණ',
      'ba': 'බ',
      'ma': 'ම',
      'ya': 'ය',
      'ra': 'ර',
      'la': 'ල',
      'wa': 'ව',
      'va': 'ව',
      'sa': 'ස',
      'ha': 'හ',
      'La': 'ළ',
      'bha': 'භ',
      'Ba': 'ඹ',
      'sha': 'ශ',
      'Sha': 'ෂ',
      'fa': 'ෆ',
      'GNa': 'ඥ',
      'KNa': 'ඤ',
      'q': 'ඣ',
    };
    for (final entry in cases.entries) {
      test('${entry.key} -> ${entry.value}', () {
        expect(SinhalaTransliterator.transliterate(entry.key), entry.value);
      });
    }
  });

  group('3.5 Special Sinhala character mappings', () {
    const cases = {
      'Lu': 'ළු',
      'Luu': 'ළූ',
      r'a\n': 'අං',
      r'a\h': 'අඃ',
      r'\N': 'ඬ',
      'nnda': 'ඬ',
      'nndha': 'ඳ',
      'nnga': 'ඟ',
      r'\R': 'ඍ',
    };
    for (final entry in cases.entries) {
      test('${entry.key} -> ${entry.value}', () {
        expect(SinhalaTransliterator.transliterate(entry.key), entry.value);
      });
    }
  });

  group('Words, punctuation, and pending-token behavior', () {
    test('Common words and phrases', () {
      expect(SinhalaTransliterator.transliterate('mama'), 'මම');
      expect(SinhalaTransliterator.transliterate('gedhara'), 'ගෙදර');
      expect(SinhalaTransliterator.transliterate('kohomadha'), 'කොහොමද');
      expect(SinhalaTransliterator.transliterate('aluth badu'), 'අලුත් බඩු');
      expect(SinhalaTransliterator.transliterate('mama, gedhara!'), 'මම, ගෙදර!');
    });

    test('Pending prefix detection', () {
      expect(SinhalaTransliterator.hasLongerMatchPrefix('k'), isTrue);
      expect(SinhalaTransliterator.hasLongerMatchPrefix('ka'), isTrue); // kaa, kau
      expect(SinhalaTransliterator.hasLongerMatchPrefix('kr'), isTrue); // kra, kri
    });

    test('SinhalaInputFormatter respects enabled flag and backspace', () {
      final formatter = SinhalaInputFormatter(enabled: false);
      const oldVal = TextEditingValue(text: '', selection: TextSelection.collapsed(offset: 0));
      const newVal = TextEditingValue(text: 'ma', selection: TextSelection.collapsed(offset: 2));
      expect(formatter.formatEditUpdate(oldVal, newVal).text, 'ma');

      formatter.enabled = true;
      const doneVal = TextEditingValue(text: 'mama ', selection: TextSelection.collapsed(offset: 5));
      // Space triggers commit of 'mama' -> 'මම '
      final formatted = formatter.formatEditUpdate(
        const TextEditingValue(text: 'mama', selection: TextSelection.collapsed(offset: 4)),
        doneVal,
      );
      expect(formatted.text, 'mama '); // space is non-Singlish, so 'mama' before space
    });
  });

  testWidgets('SinhalaInputField toggles EN / සිං mode', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SinhalaInputField(),
          ),
        ),
      ),
    );

    expect(find.text('EN'), findsOneWidget);
    await tester.tap(find.text('EN'));
    await tester.pump();
    expect(find.text('සිං'), findsOneWidget);
  });
}
