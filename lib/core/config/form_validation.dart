// Names may contain Unicode letters/combining marks and spaces, not digits or
// punctuation. Keep this rule aligned with the API's nameSchema.
final _namePattern = RegExp(
  r'^[\p{L}\p{M}]+(?: +[\p{L}\p{M}]+)*$',
  unicode: true,
);
String? validateName(String? value) {
  final name = value?.trim() ?? '';
  if (name.isEmpty) return 'Enter your name';
  if (name.length > 80) return 'Use no more than 80 characters';
  if (!_namePattern.hasMatch(name)) return 'Use letters and spaces only';
  return null;
}
