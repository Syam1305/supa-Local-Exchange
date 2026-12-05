/// Client-side validation mirroring `public.update_my_profile` constraints.
///
/// Prevents obvious formatting errors and accidental PII/contact leakage before
/// calling Supabase RPCs. Server-side validation remains authoritative.
class ProfileValidator {
  const ProfileValidator._();

  static const Map<String, String> supportedLanguages = {
    'en': 'English',
    'hi': 'Hindi',
    'ta': 'Tamil',
    'te': 'Telugu',
    'kn': 'Kannada',
    'ml': 'Malayalam',
    'mr': 'Marathi',
    'bn': 'Bengali',
    'gu': 'Gujarati',
    'pa': 'Punjabi',
  };

  static final RegExp _phoneLikePattern = RegExp(
    r'(\+?[0-9][0-9\s\-().]{5,}[0-9])',
  );
  static final RegExp _urlPattern = RegExp(
    r'(https?://|www\.|\.(com|in|org|net|io|co)\b)',
    caseSensitive: false,
  );
  static final RegExp _handlePattern = RegExp(r'@[A-Za-z0-9._-]+');

  static String normalizeSingleLine(String input) {
    return input.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  static String? validateDisplayName(String? value) {
    final normalized = normalizeSingleLine(value ?? '');
    if (normalized.isEmpty) {
      return 'Enter a display name.';
    }
    if (normalized.length < 2 || normalized.length > 40) {
      return 'Display name must be 2 to 40 characters.';
    }
    if (_containsRestrictedContactPattern(normalized)) {
      return 'Do not include phone numbers, links, or handles.';
    }
    return null;
  }

  static String? validatePreferredCity(String? value) {
    final normalized = normalizeSingleLine(value ?? '');
    if (normalized.isEmpty) {
      return 'Enter your preferred city or town.';
    }
    if (normalized.length < 2 || normalized.length > 80) {
      return 'City name must be 2 to 80 characters.';
    }
    if (_containsRestrictedContactPattern(normalized)) {
      return 'Do not include phone numbers, links, or handles.';
    }
    return null;
  }

  static String? validateLanguage(String? value) {
    final code = (value ?? '').trim().toLowerCase();
    if (!supportedLanguages.containsKey(code)) {
      return 'Select a supported language.';
    }
    return null;
  }

  static String? validateBio(String? value) {
    final normalized = normalizeSingleLine(value ?? '');
    if (normalized.isEmpty) {
      return null;
    }
    if (normalized.length > 200) {
      return 'Bio must be 200 characters or fewer.';
    }
    if (_containsRestrictedContactPattern(normalized)) {
      return 'Do not include phone numbers, links, or handles in your bio.';
    }
    return null;
  }

  static String languageLabel(String code) {
    return supportedLanguages[code.trim().toLowerCase()] ?? 'English';
  }

  static bool _containsRestrictedContactPattern(String value) {
    return _phoneLikePattern.hasMatch(value) ||
        _urlPattern.hasMatch(value) ||
        _handlePattern.hasMatch(value);
  }
}
