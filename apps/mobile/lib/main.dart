import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:photo_manager/photo_manager.dart';

import 'api.dart';
import 'auth/auth_browser.dart';
import 'auth/auth_controller.dart';
import 'auth/session_tokens.dart';
import 'auth/token_store.dart';
import 'auth/workos_client.dart';
import 'clock.dart';
import 'config.dart';
import 'data/camera_roll.dart';
import 'data/creator_database.dart';
import 'data/formats_repository.dart';
import 'data/projects_repository.dart';
import 'data/test_fills.dart';
import 'debug_panel.dart';
import 'media/clip_sharer.dart';
import 'media/export_clips.dart';
import 'media/photo_albums.dart';
import 'shot_grid.dart';
import 'template_picker.dart';
import 'templates.dart';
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

/// Home for a signed-in creator: the template picker, or the shot grid of
/// the project they opened from it.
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
  ({int projectId, Template template})? _open;

  /// Carries on with the template's unfinished project, or starts one.
  Future<void> _pick(ProjectsRepository projects, Template template) async {
    final project = await projects.latestOpen(template.id);
    final projectId = project?.id ?? await projects.start(template);
    if (!mounted) return;
    setState(() => _open = (projectId: projectId, template: template));
  }

  Future<void> _exportClips(ProjectsRepository projects, int projectId) async {
    final messenger = ScaffoldMessenger.of(context);
    await PhotoManager.requestPermissionExtend();
    final exporter = ExportClips(
      projects: projects,
      cameraRoll: const PhotoManagerCameraRoll(),
      albums: const PhotoManagerAlbums(),
      sharer: const SharePlusClipSharer(),
    );
    final message = await exporter
        .run(projectId)
        .then(
          (result) =>
              'Exported ${result.clips} clips. Album: ${result.album.name}.',
          onError: (Object error) => error is MissingClips
              ? 'Not in the camera roll: ${error.shots.join(', ')}.'
              : 'Export failed: $error',
        );
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final db = widget.database.current;
    final open = _open;
    final projects = db == null ? null : ProjectsRepository(db, widget.clock);
    final fills = db == null || projects == null
        ? null
        : TestFills(db, projects, widget.clock.now);
    return PopScope(
      canPop: open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _open = null);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: open == null
              ? null
              : IconButton(
                  key: const Key('back-to-templates'),
                  tooltip: 'Templates',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => setState(() => _open = null),
                ),
          actions: [
            DebugButton(
              clock: widget.clock,
              tools: [
                if (open != null && fills != null && projects != null) ...[
                  (
                    label: 'Fill the next box',
                    run: () => fills.fillNext(open.projectId),
                  ),
                  (
                    label: 'Empty the last box',
                    run: () => fills.emptyLast(open.projectId),
                  ),
                  (
                    label: 'Export clips',
                    run: () => _exportClips(projects, open.projectId),
                  ),
                ],
              ],
            ),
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
                child: db == null || projects == null
                    ? const Center(child: CircularProgressIndicator())
                    : open == null
                    ? TemplatePicker(
                        api: widget.api,
                        formats: FormatsRepository(db, widget.clock),
                        onPick: (template) => _pick(projects, template),
                      )
                    : ShotGrid(
                        key: ValueKey(open.projectId),
                        projects: projects,
                        projectId: open.projectId,
                        template: open.template,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
