import 'package:google_fonts/google_fonts.dart';

/// Supported application typography families selectable in Settings.
enum AppFontFamily {
  /// Default geometric sans-serif font.
  plusJakartaSans,

  /// Clean, rounded geometric sans-serif font.
  poppins,

  /// Google's signature modern sans-serif font.
  googleSans,

  /// Device default system font.
  system;

  /// Full display name shown in the font picker modal.
  String get label => switch (this) {
    AppFontFamily.plusJakartaSans => 'Plus Jakarta Sans',
    AppFontFamily.poppins => 'Poppins',
    AppFontFamily.googleSans => 'Google Sans',
    AppFontFamily.system => 'System Default',
  };

  /// Compact badge label shown on the Settings row.
  String get shortLabel => switch (this) {
    AppFontFamily.plusJakartaSans => 'Jakarta Sans',
    AppFontFamily.poppins => 'Poppins',
    AppFontFamily.googleSans => 'Google Sans',
    AppFontFamily.system => 'System',
  };

  /// Brief description for the font picker sheet.
  String get description => switch (this) {
    AppFontFamily.plusJakartaSans => 'Crisp modern geometric',
    AppFontFamily.poppins => 'Friendly & expressive',
    AppFontFamily.googleSans => 'Clean Material typography',
    AppFontFamily.system => 'Uses device system font',
  };

  /// Resolves the Flutter [fontFamily] string for this choice, or null for System Default.
  String? resolveFontFamily() => switch (this) {
    AppFontFamily.plusJakartaSans => GoogleFonts.plusJakartaSans().fontFamily,
    AppFontFamily.poppins => GoogleFonts.poppins().fontFamily,
    AppFontFamily.googleSans => GoogleFonts.googleSans().fontFamily,
    AppFontFamily.system => null,
  };
}
