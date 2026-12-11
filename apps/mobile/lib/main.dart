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
import 'debug_panel.dart';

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
      title: 'Day 30',
      debugShowCheckedModeBanner: false,
      home: StreamBuilder<AuthState>(
        stream: widget.auth.states,
        initialData: widget.auth.state,
        builder: (context, snapshot) => switch (snapshot.requireData) {
          AuthRestoring() => const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          ),
          SignedIn(:final user) => HomeScreen(
            api: widget.api,
            auth: widget.auth,
            user: user,
            clock: widget.clock,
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
                      Text('Day 30', style: text.headlineMedium),
                      const SizedBox(height: 8),
                      const Text(
                        'Sign in so your shot lists stay yours.',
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

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.api,
    required this.auth,
    required this.user,
    required this.clock,
  });

  final Api api;
  final AuthController auth;
  final AuthUser user;
  final Clock clock;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late Future<Me> _me;

  @override
  void initState() {
    super.initState();
    _me = widget.api.me();
  }

  void _retry() {
    setState(() {
      _me = widget.api.me();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        actions: [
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
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: FutureBuilder(future: _me, builder: _show),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _show(BuildContext context, AsyncSnapshot<Me> snapshot) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const CircularProgressIndicator();
    }
    if (snapshot.hasError) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text("Couldn't reach the Worker."),
          const SizedBox(height: 16),
          FilledButton(onPressed: _retry, child: const Text('Try again')),
        ],
      );
    }
    final user = widget.user;
    final name = user.firstName ?? user.email ?? 'you';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Hi, $name',
          style: Theme.of(context).textTheme.headlineMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text("You're signed in.", textAlign: TextAlign.center),
      ],
    );
  }
}
