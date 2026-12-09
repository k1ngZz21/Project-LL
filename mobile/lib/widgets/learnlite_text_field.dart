import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/localization/app_language.dart';

class LearnLiteTextField extends StatelessWidget {
  const LearnLiteTextField({
    this.controller,
    this.label,
    this.hint,
    this.helperText,
    this.prefixIcon,
    this.suffixIcon,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.obscureText = false,
    this.maxLines = 1,
    this.maxLength,
    this.textInputAction,
    this.enabled = true,
    this.onChanged,
    this.onFieldSubmitted,
    this.validator,
    this.autofillHints,
    this.inputFormatters,
    this.autocorrect = true,
    super.key,
  });

  final TextEditingController? controller;
  final String? label;
  final String? hint;
  final String? helperText;
  final IconData? prefixIcon;
  final Widget? suffixIcon;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final bool obscureText;
  final int maxLines;
  final int? maxLength;
  final TextInputAction? textInputAction;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;
  final FormFieldValidator<String>? validator;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;

  /// Off for emails, usernames and passwords: keyboard suggestions there
  /// add spaces and capitals the field does not accept.
  final bool autocorrect;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      textInputAction: textInputAction,
      obscureText: obscureText,
      maxLines: obscureText ? 1 : maxLines,
      maxLength: maxLength,
      // The counter appears only near the limit; below that it is noise.
      buildCounter:
          (context, {required currentLength, required isFocused, maxLength}) =>
              maxLength == null || currentLength < maxLength * 0.9
              ? null
              : Text('$currentLength/$maxLength'),
      enabled: enabled,
      onChanged: onChanged,
      onFieldSubmitted: onFieldSubmitted,
      validator: validator,
      autofillHints: enabled ? autofillHints : null,
      inputFormatters: inputFormatters,
      autocorrect: autocorrect && !obscureText,
      enableSuggestions: autocorrect && !obscureText,
      // Tapping anywhere else closes the keyboard.
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      decoration: InputDecoration(
        labelText: label == null ? null : context.tr(label!),
        hintText: hint == null ? null : context.tr(hint!),
        helperText: helperText == null ? null : context.tr(helperText!),
        // Room for the whole hint: the username hint needs 3-4 lines on a
        // 320-390 px phone, and more with large system text.
        helperMaxLines: 10,
        errorMaxLines: 2,
        prefixIcon: prefixIcon == null ? null : Icon(prefixIcon),
        suffixIcon: suffixIcon,
      ),
    );
  }
}
