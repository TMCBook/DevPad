import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../api/client.dart';
import '../config.dart';

enum AuthState { loading, signedOut, signedIn }

/// Who is signed in. Uses Supabase email sign-in, or a fixed token for local testing (DEVPAD_DEV_TOKEN).
class AuthController extends ChangeNotifier {
  AuthState state = AuthState.loading;
  String? email;

  bool get usesDevToken => AppConfig.devToken.isNotEmpty;

  Future<void> start() async {
    if (usesDevToken) {
      email = 'local test user';
      _set(AuthState.signedIn);
      return;
    }
    if (!AppConfig.hasSupabase) {
      _set(AuthState.signedOut);
      return;
    }
    await Supabase.initialize(url: AppConfig.supabaseUrl, publishableKey: AppConfig.supabaseAnonKey);
    final auth = Supabase.instance.client.auth;
    auth.onAuthStateChange.listen((change) {
      email = change.session?.user.email;
      _set(change.session == null ? AuthState.signedOut : AuthState.signedIn);
    });
    email = auth.currentSession?.user.email;
    _set(auth.currentSession == null ? AuthState.signedOut : AuthState.signedIn);
  }

  /// Signs in, or creates the account first with `createAccount`. Returns a message to show, or null on success.
  Future<String?> signIn(String email, String password, {bool createAccount = false}) async {
    if (!AppConfig.hasSupabase) {
      return 'Sign-in is not set up in this build. Build with SUPABASE_URL and SUPABASE_ANON_KEY (see app/README.md).';
    }
    final auth = Supabase.instance.client.auth;
    try {
      if (createAccount) {
        final result = await auth.signUp(email: email, password: password);
        if (result.session == null) return 'Account made. Check your email to confirm it, then sign in.';
      } else {
        await auth.signInWithPassword(email: email, password: password);
      }
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return 'Sign-in failed: $e';
    }
  }

  Future<void> signOut() async {
    if (usesDevToken) return;
    if (AppConfig.hasSupabase) await Supabase.instance.client.auth.signOut();
    _set(AuthState.signedOut);
  }

  /// The current token, refreshed by the Supabase SDK when it expires.
  Future<String?> token() async {
    if (usesDevToken) return AppConfig.devToken;
    if (!AppConfig.hasSupabase) return null;
    return Supabase.instance.client.auth.currentSession?.accessToken;
  }

  ApiClient makeApiClient() => ApiClient(baseUrl: Uri.parse('${AppConfig.apiUrl.replaceAll(RegExp(r'/+$'), '')}/'),
      tokenProvider: token);

  void _set(AuthState s) {
    state = s;
    notifyListeners();
  }
}
