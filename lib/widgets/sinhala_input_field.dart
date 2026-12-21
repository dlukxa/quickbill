import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/sinhala_transliterator.dart';

enum InputLanguageMode { english, sinhala }

/// Shared hover tooltip guide for every EN / සිං Singlish transliteration toggle in QuickBill.
String singlishTypingGuideTooltip({required bool isSinhalaMode}) {
  final header = isSinhalaMode
      ? 'සිංහල Typing ON (Click කරලා English වලට මාරු කරන්න)'
      : 'English Typing ON (Click කරලා සිංහල වලට මාරු කරන්න)';
  return '$header\n'
      '──────────────────────────\n'
      'ස්වර: a=අ  aa=ආ  i=ඉ  ee=ඊ  u=උ  oo=ඌ  e=එ  o=ඔ\n'
      'අකුරු: k=ක  g=ග  t=ට  th=ත  d=ඩ  dh=ද  n=න  p=ප  m=ම\n'
      'බිංදුව (ං): ng=ං (හෝ \\n=ං)\n'
      'උදා: seeni → සීනි • kiri → කිරි • thogaya → තොගය\n'
      '     labhaya → ලාභය • parippu → පරිප්පු';
}

/// Global or scoped Riverpod provider for the active Singlish/English input mode.
final sinhalaInputModeProvider = StateProvider<InputLanguageMode>(
  (ref) => InputLanguageMode.english,
);

/// [TextInputFormatter] that converts typed Singlish text into Sinhala Unicode
/// in real time when [enabled] is true.
class SinhalaInputFormatter extends TextInputFormatter {
  bool enabled;
  String _rawBuffer = '';
  String _lastConverted = '';

  SinhalaInputFormatter({this.enabled = true});

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (!enabled) {
      _rawBuffer = '';
      _lastConverted = '';
      return newValue;
    }
    if (newValue.text == oldValue.text) return newValue;

    // Reset buffer on deletion/backspace
    if (newValue.text.length < oldValue.text.length) {
      _rawBuffer = '';
      _lastConverted = '';
      return newValue;
    }

    final cursor = newValue.selection.baseOffset;
    if (cursor <= 0 || cursor > newValue.text.length) {
      _rawBuffer = '';
      _lastConverted = '';
      return newValue;
    }

    final insertedLen = newValue.text.length - oldValue.text.length;
    final inserted = newValue.text.substring(cursor - insertedLen, cursor);

    // If user typed a single Singlish character, append to raw buffer and re-transliterate
    if (inserted.length == 1 && _isSinglishChar(inserted.codeUnitAt(0))) {
      final prevStart = cursor - 1 - _lastConverted.length;
      if (_lastConverted.isNotEmpty &&
          prevStart >= 0 &&
          newValue.text.substring(prevStart, cursor - 1) == _lastConverted) {
        _rawBuffer += inserted;
        final converted = SinhalaTransliterator.transliterate(_rawBuffer);
        _lastConverted = converted;
        final updatedText = newValue.text.replaceRange(prevStart, cursor, converted);
        return TextEditingValue(
          text: updatedText,
          selection: TextSelection.collapsed(offset: prevStart + converted.length),
        );
      } else {
        _rawBuffer = inserted;
        final converted = SinhalaTransliterator.transliterate(_rawBuffer);
        _lastConverted = converted;
        final updatedText = newValue.text.replaceRange(cursor - 1, cursor, converted);
        return TextEditingValue(
          text: updatedText,
          selection: TextSelection.collapsed(offset: cursor - 1 + converted.length),
        );
      }
    }

    // Non-Singlish char (space, punctuation, paste): reset buffer
    _rawBuffer = '';
    _lastConverted = '';
    return newValue;
  }

  static bool _isSinglishChar(int codeUnit) {
    return (codeUnit >= 65 && codeUnit <= 90) || // A-Z
        (codeUnit >= 97 && codeUnit <= 122) || // a-z
        codeUnit == 92; // '\'
  }
}

/// [TextEditingController] with Sinhala Singlish mode awareness and
/// explicit flush/commit support.
class SinhalaInputController extends TextEditingController {
  InputLanguageMode mode;

  SinhalaInputController({
    super.text,
    this.mode = InputLanguageMode.english,
  });

  /// Flushes any remaining Singlish ASCII tokens in the current text.
  void flushPending() {
    if (mode != InputLanguageMode.sinhala || text.isEmpty) return;
    final converted = SinhalaTransliterator.transliterate(text);
    if (converted != text) {
      value = TextEditingValue(
        text: converted,
        selection: TextSelection.collapsed(offset: converted.length),
      );
    }
  }
}

/// Reusable text field with an inline `EN` / `සිං` mode toggle.
class SinhalaInputField extends ConsumerStatefulWidget {
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final int? maxLines;
  final int? minLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool initialSinhalaMode;

  const SinhalaInputField({
    super.key,
    this.controller,
    this.decoration,
    this.maxLines = 1,
    this.minLines,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.initialSinhalaMode = false,
  });

  @override
  ConsumerState<SinhalaInputField> createState() => _SinhalaInputFieldState();
}

class _SinhalaInputFieldState extends ConsumerState<SinhalaInputField> {
  late final TextEditingController _controller;
  late final bool _ownsController;
  late final SinhalaInputFormatter _formatter;
  late bool _isSinhala;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? TextEditingController();
    _isSinhala = widget.initialSinhalaMode;
    _formatter = SinhalaInputFormatter(enabled: _isSinhala);
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _toggleMode() {
    setState(() {
      _isSinhala = !_isSinhala;
      _formatter.enabled = _isSinhala;
    });
    ref.read(sinhalaInputModeProvider.notifier).state =
        _isSinhala ? InputLanguageMode.sinhala : InputLanguageMode.english;
  }

  @override
  Widget build(BuildContext context) {
    final baseDecoration = widget.decoration ?? const InputDecoration();
    final modePill = Tooltip(
      waitDuration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      message: singlishTypingGuideTooltip(isSinhalaMode: _isSinhala),
      child: InkWell(
        onTap: _toggleMode,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: _isSinhala
                ? Colors.teal.withValues(alpha: 0.14)
                : Colors.grey.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _isSinhala ? Colors.teal : Colors.grey.shade400,
            ),
          ),
          child: Text(
            _isSinhala ? 'සිං' : 'EN',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: _isSinhala ? Colors.teal.shade800 : Colors.grey.shade700,
            ),
          ),
        ),
      ),
    );

    return TextField(
      controller: _controller,
      focusNode: widget.focusNode,
      maxLines: widget.maxLines,
      minLines: widget.minLines,
      inputFormatters: [_formatter],
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      decoration: baseDecoration.copyWith(
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            modePill,
            if (baseDecoration.suffixIcon != null) baseDecoration.suffixIcon!,
          ],
        ),
      ),
    );
  }
}
