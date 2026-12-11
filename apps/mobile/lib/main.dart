import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'camera_grid.dart';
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
import 'data/media_repository.dart';
import 'data/memories_repository.dart';
import 'data/project_plan.dart';
import 'data/projects_repository.dart';
import 'data/shot_takes.dart';
import 'data/test_fills.dart';
import 'debug_panel.dart';
import 'format_plan.dart';
import 'format_scraper.dart';
import 'hand_off.dart';
import 'phone.dart';
import 'plan_screen.dart';
import 'shot_box.dart';
import 'shot_grid.dart';
import 'shot_notifications.dart';
import 'shot_reminder_editor.dart';
import 'shot_reminders.dart';
import 'take_picker.dart';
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
    this.phone = const Phone(),
  });

  final AuthController auth;
  final Api api;
  final Clock clock;
  final CreatorDatabase database;
  final ShotReminders? reminders;
  final Phone phone;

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
            phone: widget.phone,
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
                      Text(
                        'Shotlist',
                        style: Brand.posterTitle.copyWith(color: Brand.clapper),
                      ),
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
    this.phone = const Phone(),
  });

  final Api api;
  final AuthController auth;
  final AuthUser user;
  final Clock clock;
  final CreatorDatabase database;
  final ShotReminders? reminders;
  final Phone phone;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

enum _Step { plan, grid, handOff }

class _HomeScreenState extends State<HomeScreen> {
  ({int projectId, Template template})? _open;
  _Step _step = _Step.grid;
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
        _step = _Step.grid;
        _showPlanner = false;
      });
      if (shot.status == ShotStatus.toDo) await _film(db, shot);
    } on Object {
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
      _step = _Step.grid;
      _showPlanner = false;
    });
  }

  /// Carries on with the template's unfinished project, or starts one and
  /// asks for the day's plan first.
  Future<void> _pick(ProjectsRepository projects, Template template) async {
    final project = await projects.latestOpen(template.id);
    final projectId = project?.id ?? await projects.start(template);
    if (!mounted) return;
    setState(() {
      _open = (projectId: projectId, template: template);
      _step = project == null ? _Step.plan : _Step.grid;
    });
  }

  void _back() {
    setState(() {
      if (_showPlanner) {
        _showPlanner = false;
      } else if (_step == _Step.handOff) {
        _step = _Step.grid;
      } else {
        _open = null;
      }
    });
  }

  /// Asks first, then deletes the open project and goes back to the
  /// templates, so picking the same one again starts with the plan.
  Future<void> _startOver(ProjectsRepository projects, int projectId) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => const _StartOverDialog(),
    );
    if (sure != true) return;
    await projects.abandon(projectId);
    if (!mounted) return;
    setState(() {
      _open = null;
      _step = _Step.grid;
    });
  }

  void _openCamera(AppDatabase db, int projectId, Template template) {
    final phone = widget.phone;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => CameraGridScreen(
          key: ValueKey(projectId),
          projects: ProjectsRepository(db, widget.clock),
          media: MediaRepository(db, phone.cameraRoll, widget.clock),
          projectId: projectId,
          template: template,
          camera: phone.camera(),
          thumbnails: phone.thumbnails,
          onOpenTakes: (box) => _openBox(db, template, box),
          onHandOff: () {
            Navigator.of(context).pop();
            setState(() => _step = _Step.handOff);
          },
          onOpenSettings: phone.recents.openSettings,
          onBack: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  Future<void> _film(AppDatabase db, Shot shot) {
    final phone = widget.phone;
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ShotBoxScreen(
          shot: shot,
          projects: ProjectsRepository(db, widget.clock),
          media: MediaRepository(db, phone.cameraRoll, widget.clock),
          camera: phone.camera(),
          recents: phone.recents,
          galleryImport: phone.galleryImport,
          onFilled: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  /// An empty box opens the camera. A box with any takes opens the picker,
  /// even one clip or a clip that has left the camera roll, because that is
  /// where a take is removed and another added.
  void _openBox(AppDatabase db, Template template, ShotBox box) {
    if (!box.filled) {
      _film(db, box.shot);
      return;
    }
    final phone = widget.phone;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => TakePickerScreen(
          projects: ProjectsRepository(db, widget.clock),
          media: MediaRepository(db, phone.cameraRoll, widget.clock),
          shotTakes: ShotTakes(db),
          thumbnails: phone.thumbnails,
          shotId: box.shot.id,
          flavour: box.shot.anchor == TimeAnchor.hook
              ? Flavour.strawberry
              : Flavour.named(template.flavour),
          onAddTake: () => _film(db, box.shot),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final db = widget.database.current;
    final open = _open;
    final phone = widget.phone;
    final projects = db == null ? null : ProjectsRepository(db, widget.clock);
    final formats = db == null ? null : FormatsRepository(db, widget.clock);
    final reminders = widget.reminders;
    final fills = db == null || projects == null
        ? null
        : TestFills(db, projects, widget.clock.now);
    return PopScope(
      canPop: open == null && !_showPlanner,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: open == null && !_showPlanner
              ? null
              : IconButton(
                  key: const Key('back-to-templates'),
                  tooltip: _step == _Step.handOff ? 'Shot grid' : 'Templates',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: _back,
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
                if (open != null && fills != null && _step == _Step.grid) ...[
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
            if (open != null && projects != null)
              PopupMenuButton<void>(
                key: const Key('project-menu'),
                tooltip: 'More',
                itemBuilder: (context) => [
                  PopupMenuItem(
                    key: const Key('start-over'),
                    onTap: () => _startOver(projects, open.projectId),
                    child: const Text('Start over'),
                  ),
                ],
              ),
            if (open != null && db != null && _step == _Step.grid)
              IconButton(
                key: const Key('open-camera'),
                tooltip: 'Film with the grid on screen',
                icon: const Icon(Icons.videocam_rounded),
                onPressed: () => _openCamera(db, open.projectId, open.template),
              ),
            IconButton(
              key: const Key('sign-out'),
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout_rounded),
              onPressed: widget.auth.signOut,
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              TestClockBanner(clock: widget.clock),
              Expanded(
                child: db == null || projects == null || formats == null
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
                            switch (_step) {
                              _Step.plan => PlanScreen(
                                key: ValueKey('plan-${open.projectId}'),
                                template: open.template,
                                speech: phone.speech(),
                                memories: MemoriesRepository(db, widget.clock),
                                onDone: (plan) async {
                                  await ProjectPlans(db)
                                      .save(open.projectId, plan);
                                  if (mounted) {
                                    setState(() => _step = _Step.grid);
                                  }
                                },
                              ),
                              _Step.grid => ShotGrid(
                                key: ValueKey(open.projectId),
                                projects: projects,
                                projectId: open.projectId,
                                template: open.template,
                                thumbnails: phone.thumbnails,
                                onOpen: (box) =>
                                    _openBox(db, open.template, box),
                                onHandOff: () =>
                                    setState(() => _step = _Step.handOff),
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
                              _Step.handOff => HandOffScreen(
                                key: ValueKey('hand-off-${open.projectId}'),
                                projects: projects,
                                handOffs: HandOffProjects(db),
                                media: MediaRepository(
                                  db,
                                  phone.cameraRoll,
                                  widget.clock,
                                ),
                                targets: phone.handOff,
                                projectId: open.projectId,
                                template: open.template,
                              ),
                            },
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

class _StartOverDialog extends StatelessWidget {
  const _StartOverDialog();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      backgroundColor: Brand.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Brand.panelRadius),
        side: const BorderSide(color: Brand.hairline),
      ),
      title: Text('Start over?', style: text.titleMedium),
      content: const Text(
        "This bins the project's shots, takes and plan in Shotlist, "
        "and you can't undo it. Every video you filmed stays in your "
        'camera roll.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep going'),
        ),
        TextButton(
          key: const Key('confirm-start-over'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Start over'),
        ),
      ],
    );
  }
}
