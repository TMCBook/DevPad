/// Settings baked in at build time with `--dart-define` (see app/README.md). Nothing here is secret: the Supabase
/// anon key is public by design.
class AppConfig {
  /// The DevPad backend.
  static const apiUrl = String.fromEnvironment('DEVPAD_API_URL', defaultValue: 'http://localhost:8000');

  /// Supabase project for sign-in.
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Local testing only: a token for a backend running with JWT_SECRET (made with backend/scripts or by hand).
  /// When set, the app skips Supabase and signs in with this token.
  static const devToken = String.fromEnvironment('DEVPAD_DEV_TOKEN');

  /// MyScript cloud keys, for the MyScript handwriting reader (developer.myscript.com). Keys in an app can be
  /// pulled out of it, so for real users this should go through the backend instead.
  static const myScriptAppKey = String.fromEnvironment('MYSCRIPT_APP_KEY');
  static const myScriptHmacKey = String.fromEnvironment('MYSCRIPT_HMAC_KEY');

  static bool get hasSupabase => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}

/// The page's size in logical points. Strokes and blocks are stored in these coordinates; the page is scaled to fit
/// the screen. Same as the Swift app and the backend's notes.
class PageSize {
  static const double width = 820;
  static const double height = 1100;
}
