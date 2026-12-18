// Spoken-language multi-select and dialect picker, shared by Settings and
// the meeting context page (per-meeting override). RTL, Arabic.

import 'package:material_ui/material_ui.dart';

import '../../speech/arabic_dialects.dart';
import '../strings_ar.dart';
import '../transcription_strings.dart';

/// Ordered multi-select of spoken languages (first = primary). The chips of
/// the selected languages come first (with «الأساسية» on the first one, a
/// "make primary" and a remove action on the others); the remaining common
/// languages follow as chips to add; «أي لغة (أقل دقة)» is the explicit
/// last choice (an empty selection) that disables the restriction.
class SpokenLanguagesSelector extends StatelessWidget {
  /// Creates the selector.
  const SpokenLanguagesSelector({
    super.key,
    required this.selected,
    required this.onChanged,
    this.languages = S.commonLanguageCodes,
  });

  /// Selected languages in order (empty = any language).
  final List<String> selected;

  /// Receives the new selection.
  final ValueChanged<List<String>> onChanged;

  /// Languages offered.
  final List<String> languages;

  String _name(String code) => S.languageName(code) ?? code;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final any = selected.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!any)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (var i = 0; i < selected.length; i++)
                InputChip(
                  key: ValueKey('lang-selected-${selected[i]}'),
                  selected: true,
                  showCheckmark: false,
                  avatar: i == 0
                      ? Icon(Icons.star_rounded, size: 18, color: scheme.primary)
                      : null,
                  label: Text(
                    i == 0
                        ? '${_name(selected[i])} (${AsrS.primary})'
                        : _name(selected[i]),
                  ),
                  tooltip: i == 0 ? null : AsrS.makePrimary,
                  onPressed: i == 0
                      ? null
                      : () => onChanged([
                          selected[i],
                          for (final l in selected)
                            if (l != selected[i]) l,
                        ]),
                  deleteButtonTooltipMessage: AsrS.removeLanguage,
                  onDeleted: selected.length == 1
                      ? null
                      : () => onChanged([
                          for (final l in selected)
                            if (l != selected[i]) l,
                        ]),
                ),
            ],
          ),
        const SizedBox(height: 8),
        Text(AsrS.addLanguage, style: theme.textTheme.labelMedium),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final code in languages)
              if (!selected.contains(code))
                FilterChip(
                  key: ValueKey('lang-add-$code'),
                  label: Text(_name(code)),
                  selected: false,
                  onSelected: (_) => onChanged([...selected, code]),
                ),
            FilterChip(
              key: const ValueKey('lang-any'),
              label: const Text(AsrS.anyLanguage),
              selected: any,
              onSelected: (v) => onChanged(v ? const [] : const ['ar']),
            ),
          ],
        ),
        if (any) ...[
          const SizedBox(height: 4),
          Text(
            AsrS.anyLanguageHelper,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// Dropdown of the Arabic dialect. With [allowFollow] a «حسب الإعدادات»
/// entry (null) comes first.
class DialectPicker extends StatelessWidget {
  /// Creates the picker.
  const DialectPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.allowFollow = false,
  });

  /// Current dialect (null = follow Settings, only with [allowFollow]).
  final ArabicDialect? value;

  /// Receives the choice.
  final ValueChanged<ArabicDialect?> onChanged;

  /// Offers "follow Settings".
  final bool allowFollow;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<ArabicDialect?>(
      key: const ValueKey('dialect-picker'),
      initialValue: value,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: AsrS.dialectTitle,
        border: OutlineInputBorder(),
      ),
      items: [
        if (allowFollow)
          const DropdownMenuItem<ArabicDialect?>(
            value: null,
            child: Text(AsrS.followSettings),
          ),
        for (final d in ArabicDialect.choices)
          DropdownMenuItem<ArabicDialect?>(
            value: d,
            child: Text(d.labelAr, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) {
        if (v == null && !allowFollow) return;
        onChanged(v);
      },
    );
  }
}
