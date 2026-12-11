import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'auth/auth_browser.dart';
import 'auth/auth_controller.dart';
import 'auth/session_tokens.dart';
import 'auth/token_store.dart';
import 'auth/workos_client.dart';
import 'clock.dart';
import 'config.dart';
import 'data/creator_database.dart';
import 'data/formats_repository.dart';
import 'debug_panel.dart';
import 'format_scraper.dart';
import 'template_picker.dart';
import 'theme.dart';

void main() {
  final clock = Clock();
  final client = http.Client();
  final auth = AuthController(
    workos: WorkosClient(
      clientId: workosClientId,
      redirectUri: authRedirectUri,
      apiBase: workosApiBase,
      httpClient: client,
    ),
    browser: const SystemAuthBrowser(),
    store: SecureTokenStore(),
    callbackScheme: authCallbackScheme,
    clock: clock.phoneNow,
  );
  runApp(
    Day30App(
      auth: auth,
      api: Api(base: apiBase, tokens: auth, client: client),
      clock: clock,
      database: CreatorDatabase(auth.states),
    ),
  );
}

class Day30App extends StatefulWidget {
  const Day30App({
    super.key,
    required this.auth,
    required this.api,
    required this.clock,
    required this.database,
  });

  final AuthController auth;
  final Api api;
  final Clock clock;
  final CreatorDatabase database;

  @override
  State<Day30App> createState() => _Day30AppState();
}

class _Day30AppState extends State<Day30App> {
  @override
  void initState() {
    super.initState();
    widget.auth.restore();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Shotlist',
      debugShowCheckedModeBanner: false,
      theme: shotlistTheme(),
      home: StreamBuilder<AuthState>(
        stream: widget.auth.states,
        initialData: widget.auth.state,
        builder: (context, snapshot) => switch (snapshot.requireData) {
          AuthRestoring() => const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          ),
          SignedIn(:final user) => HomeScreen(
            key: ValueKey(user.id),
            api: widget.api,
            auth: widget.auth,
            user: user,
            clock: widget.clock,
            database: widget.database,
          ),
          final SignedOut state => SignInScreen(
            auth: widget.auth,
            clock: widget.clock,
            error: state.error,
          ),
          SigningIn() => SignInScreen(
            auth: widget.auth,
            clock: widget.clock,
            busy: true,
          ),
        },
      ),
    );
  }
}

class SignInScreen extends StatelessWidget {
  const SignInScreen({
    super.key,
    required this.auth,
    required this.clock,
    this.error,
    this.busy = false,
  });

  final AuthController auth;
  final Clock clock;
  final AuthError? error;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(actions: [DebugButton(clock: clock)]),
      body: SafeArea(
        child: Column(
          children: [
            TestClockBanner(clock: clock),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Shotlist', style: text.headlineMedium),
                      const SizedBox(height: 8),
                      const Text(
                        'Sign in to see your templates and shot lists.',
                        textAlign: TextAlign.center,
                      ),
                      if (error != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          _message(error!),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: busy ? null : auth.signIn,
                        child: const Text('Sign in'),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => auth.signIn(signUp: true),
                        child: const Text('Create an account'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _message(AuthError error) => switch (error) {
    AuthError.network =>
      "Couldn't reach WorkOS. Check your signal and try again.",
    AuthError.callbackRejected ||
    AuthError.exchangeRejected => "That sign-in didn't take. Have another go.",
  };
}

/// Home for a signed-in creator. Templates and planning share the session.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.api,
    required this.auth,
    required this.user,
    required this.clock,
    required this.database,
  });

  final Api api;
  final AuthController auth;
  final AuthUser user;
  final Clock clock;
  final CreatorDatabase database;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _showPlanner = false;

  void _closePlanner() => setState(() => _showPlanner = false);

  @override
  Widget build(BuildContext context) {
    final db = widget.database.current;
    final user = widget.user;
    return PopScope(
      canPop: !_showPlanner,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _showPlanner) _closePlanner();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: _showPlanner ? BackButton(onPressed: _closePlanner) : null,
          actions: [
            if (!_showPlanner)
              TextButton(
                onPressed: () => setState(() => _showPlanner = true),
                child: const Text('Format Scraper'),
              ),
            DebugButton(clock: widget.clock),
            IconButton(
              key: const Key('sign-out'),
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout),
              onPressed: widget.auth.signOut,
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              TestClockBanner(clock: widget.clock),
              Expanded(
                child: IndexedStack(
                  index: _showPlanner ? 1 : 0,
                  children: [
                    if (db == null)
                      const Center(child: CircularProgressIndicator())
                    else
                      TemplatePicker(
                        api: widget.api,
                        formats: FormatsRepository(db, widget.clock),
                      ),
                    FormatScraper(
                      api: widget.api,
                      name: user.firstName ?? user.email ?? 'you',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
