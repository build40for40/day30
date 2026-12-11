import 'dart:async';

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
import 'data/database.dart';
import 'data/formats_repository.dart';
import 'data/projects_repository.dart';
import 'data/test_fills.dart';
import 'debug_panel.dart';
import 'format_plan.dart';
import 'format_scraper.dart';
import 'shot_grid.dart';
import 'shot_notifications.dart';
import 'shot_reminder_editor.dart';
import 'shot_reminders.dart';
import 'template_picker.dart';
import 'templates.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
      reminders: ShotReminders(PhoneShotNotifications(), clock),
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
    this.reminders,
  });

  final AuthController auth;
  final Api api;
  final Clock clock;
  final CreatorDatabase database;
  final ShotReminders? reminders;

  @override
  State<Day30App> createState() => _Day30AppState();
}

class _Day30AppState extends State<Day30App> {
  StreamSubscription<AuthState>? _reminderSession;

  @override
  void initState() {
    super.initState();
    if (widget.reminders case final reminders?) {
      _reminderSession = widget.auth.states.listen((state) {
        if (state is SignedIn || state is SignedOut) {
          final creatorId = state is SignedIn ? state.user.id : null;
          unawaited(
            reminders.keepCreator(creatorId).catchError((Object _) {
              debugPrint(
                'Couldn’t clear the previous session’s shot reminders.',
              );
            }),
          );
        }
      });
    }
    widget.auth.restore();
  }

  @override
  void dispose() {
    unawaited(_reminderSession?.cancel());
    super.dispose();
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
            reminders: widget.reminders,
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
    this.reminders,
  });

  final Api api;
  final AuthController auth;
  final AuthUser user;
  final Clock clock;
  final CreatorDatabase database;
  final ShotReminders? reminders;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  ({int projectId, Template template})? _open;
  bool _showPlanner = false;
  StreamSubscription<Set<int>>? _watchReminders;

  @override
  void initState() {
    super.initState();
    final reminders = widget.reminders;
    if (reminders == null) return;
    reminders.notifications.opened.addListener(_openReminder);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.database.current case final db?) {
        final projects = ProjectsRepository(db, widget.clock);
        _watchReminders = projects.watchReminderShotIds().listen((ids) {
          unawaited(
            reminders.cancelMissing(widget.user.id, ids).catchError((Object _) {
              debugPrint('Couldn’t update the pending shot reminders.');
            }),
          );
        });
      }
      _openReminder();
    });
  }

  @override
  void dispose() {
    widget.reminders?.notifications.opened.removeListener(_openReminder);
    unawaited(_watchReminders?.cancel());
    super.dispose();
  }

  Future<void> _openReminder() async {
    final opened = widget.reminders?.notifications.opened;
    final link = opened?.value;
    final db = widget.database.current;
    if (link == null || db == null) return;
    opened!.value = null;
    if (link.creatorId != widget.user.id) return;
    try {
      final projects = ProjectsRepository(db, widget.clock);
      final project = await projects.project(link.projectId);
      if (project == null) return;
      final templates = await FormatsRepository(db, widget.clock).all();
      final template = templates
          .where((t) => t.id == project.formatId)
          .firstOrNull;
      final shot = (await projects.shots(project.id))
          .where((shot) => shot.id == link.shotId)
          .firstOrNull;
      if (!mounted || template == null || shot == null) return;
      setState(() {
        _open = (projectId: project.id, template: template);
        _showPlanner = false;
      });
      await showShotDetails(context, shot);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t open that shot.')),
        );
      }
    }
  }

  Future<void> _openPlan(
    FormatsRepository formats,
    ProjectsRepository projects,
    ReelPlan plan,
    String idea,
  ) async {
    final cached = await formats.all();
    final template =
        cached.where((entry) => entry.id == 'day-in-the-life').firstOrNull ??
        (await formats.latest(widget.api))
            .firstWhere((entry) => entry.id == 'day-in-the-life');
    final projectId = await projects.create(
      formatId: template.id,
      formatVersion: template.version,
      title: plan.format.label,
      idea: idea,
      script: plan.script,
      shots: [
        for (final (index, shot) in plan.shots.indexed)
          NewShot(
            title: shot.title,
            description: shot.direction,
            targetDuration: Duration(milliseconds: shot.durationMs),
            anchor: index == 0
                ? TimeAnchor.hook
                : index == plan.shots.length - 1
                ? TimeAnchor.ending
                : TimeAnchor.middle,
          ),
      ],
    );
    if (!mounted) return;
    setState(() {
      _open = (projectId: projectId, template: template);
      _showPlanner = false;
    });
  }

  void _showTemplates() => setState(() {
    _open = null;
    _showPlanner = false;
  });

  /// Carries on with the template's unfinished project, or starts one.
  Future<void> _pick(ProjectsRepository projects, Template template) async {
    final project = await projects.latestOpen(template.id);
    final projectId = project?.id ?? await projects.start(template);
    if (!mounted) return;
    setState(() => _open = (projectId: projectId, template: template));
  }

  @override
  Widget build(BuildContext context) {
    final db = widget.database.current;
    final open = _open;
    final projects = db == null ? null : ProjectsRepository(db, widget.clock);
    final formats = db == null ? null : FormatsRepository(db, widget.clock);
    final reminders = widget.reminders;
    final fills = db == null || projects == null
        ? null
        : TestFills(db, projects, widget.clock.now);
    return PopScope(
      canPop: open == null && !_showPlanner,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _showTemplates();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: open == null && !_showPlanner
              ? null
              : IconButton(
                  key: const Key('back-to-templates'),
                  tooltip: 'Templates',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: _showTemplates,
                ),
          actions: [
            if (open == null && !_showPlanner)
              TextButton(
                onPressed: () => setState(() => _showPlanner = true),
                child: const Text('Format Scraper'),
              ),
            DebugButton(
              clock: widget.clock,
              tools: [
                if (open != null && fills != null) ...[
                  (
                    label: 'Fill the next box',
                    run: () => fills.fillNext(open.projectId),
                  ),
                  (
                    label: 'Empty the last box',
                    run: () => fills.emptyLast(open.projectId),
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
                child: projects == null || formats == null
                    ? const Center(child: CircularProgressIndicator())
                    : IndexedStack(
                        index: _showPlanner ? 1 : 0,
                        children: [
                          if (open == null)
                            TemplatePicker(
                              api: widget.api,
                              formats: formats,
                              onPick: (template) => _pick(projects, template),
                            )
                          else
                            ShotGrid(
                              key: ValueKey(open.projectId),
                              projects: projects,
                              projectId: open.projectId,
                              template: open.template,
                              onOpen: (box) =>
                                  showShotDetails(context, box.shot),
                              onReminders:
                                  reminders != null &&
                                      open.template.id == 'day-in-the-life'
                                  ? (shots) => editShotReminders(
                                      context,
                                      reminders: reminders,
                                      projects: projects,
                                      creatorId: widget.user.id,
                                      projectId: open.projectId,
                                      shots: shots,
                                    )
                                  : null,
                            ),
                          FormatScraper(
                            api: widget.api,
                            name:
                                widget.user.firstName ??
                                widget.user.email ??
                                'you',
                            onUseShots: (plan, idea) =>
                                _openPlan(formats, projects, plan, idea),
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
