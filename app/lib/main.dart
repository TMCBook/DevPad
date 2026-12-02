import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'auth/auth.dart';
import 'auth/sign_in_page.dart';
import 'library/folder_page.dart';
import 'library/library_store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(ChangeNotifierProvider(create: (_) => AuthController()..start(), child: const DevPadApp()));
}

class DevPadApp extends StatelessWidget {
  const DevPadApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DevPad',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF4051B5), useMaterial3: true),
      home: const RootPage(),
    );
  }
}

/// Shows sign-in until someone is signed in, then their library.
class RootPage extends StatelessWidget {
  const RootPage({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    return switch (auth.state) {
      AuthState.loading => const Scaffold(body: Center(child: CircularProgressIndicator())),
      AuthState.signedOut => const SignInPage(),
      AuthState.signedIn => const LibraryHost(),
    };
  }
}

/// One library per sign-in, so a different user never sees the previous user's data.
class LibraryHost extends StatelessWidget {
  const LibraryHost({super.key});

  static final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final auth = context.read<AuthController>();
    return ChangeNotifierProvider(
      create: (_) => LibraryStore(api: auth.makeApiClient(), onSignedOut: auth.signOut),
      child: Builder(builder: (context) {
        final store = context.watch<LibraryStore>();
        final message = store.errorMessage;
        if (message != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (store.errorMessage == null) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text(message)));
            store.clearError();
          });
        }
        // Its own navigator, so the folders and notebooks opened from here can see the store.
        return NavigatorPopHandler(
          onPopWithResult: (_) => _navigator.currentState?.maybePop(),
          child: Navigator(
            key: _navigator,
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => FolderPage(folder: store.root)),
          ),
        );
      }),
    );
  }
}
