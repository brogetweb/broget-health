const minimumPasswordLength = 6;

String? validatePassword(String? value) {
  if (value == null || value.isEmpty) return 'Enter your password';
  if (value.trim().isEmpty) return 'Password cannot contain only spaces';
  if (value.length < minimumPasswordLength) {
    return 'Use at least $minimumPasswordLength characters';
  }
  return null;
}
