import 'package:flutter/material.dart';
import '../core/localization/app_language.dart';

/// The one search box used across the app. A clear button appears as soon
/// as there is text, and the keyboard closes when the learner clears,
/// submits, or taps outside the field, so a search never traps the screen.
class LearnLiteSearchField extends StatelessWidget {
  const LearnLiteSearchField({
    required this.controller,
    required this.hint,
    this.onChanged,
    this.onSubmitted,
    this.onCleared,
    super.key,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Called after the text is cleared; defaults to [onChanged] with ''.
  final VoidCallback? onCleared;

  static void _closeKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    onChanged: onChanged,
    onSubmitted: (value) {
      _closeKeyboard();
      onSubmitted?.call(value);
    },
    onTapOutside: (_) => _closeKeyboard(),
    textInputAction: TextInputAction.search,
    autocorrect: false,
    decoration: InputDecoration(
      hintText: context.tr(hint),
      prefixIcon: const Icon(Icons.search_rounded),
      // Rebuilds with the text itself, not after a search debounce, so the
      // button never lags behind what is typed.
      suffixIcon: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) => value.text.isEmpty
            ? const SizedBox.shrink()
            : IconButton(
                tooltip: context.tr('Clear search'),
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  controller.clear();
                  _closeKeyboard();
                  final cleared = onCleared;
                  if (cleared != null) {
                    cleared();
                  } else {
                    onChanged?.call('');
                  }
                },
              ),
      ),
    ),
  );
}
