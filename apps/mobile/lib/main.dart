import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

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
import 'data/reminders.dart';
import 'data/shot_takes.dart';
import 'data/projects_repository.dart';
import 'data/test_fills.dart';
import 'debug_panel.dart';
import 'hand_off.dart';
import 'media/share_video.dart';
import 'media/video_stitcher.dart';
import 'phone.dart';
import 'plan_screen.dart';
import 'shot_box.dart';
import 'shot_grid.dart';
import 'take_picker.dart';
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
    this.phone = const Phone(),
  });

  final AuthController auth;
  final Api api;
  final Clock clock;
  final CreatorDatabase database;
  final Phone phone;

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
    this.phone = const Phone(),
  });

  final Api api;
  final AuthController auth;
  final AuthUser user;
  final Clock clock;
  final CreatorDatabase database;
  final Phone phone;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

enum _Step { plan, grid, handOff }

class _HomeScreenState extends State<HomeScreen> {
  ({int projectId, Template template})? _open;
  _Step _step = _Step.grid;
  late final Reminders _reminders = widget.phone.reminders();
  StreamSubscription<ReminderTap>? _taps;

  @override
  void initState() {
    super.initState();
    _taps = _reminders.taps.listen(_openReminder);
  }

  @override
  void dispose() {
    _taps?.cancel();
    super.dispose();
  }

  ShotReminders? get _shotReminders {
    final db = widget.database.current;
    return db == null
        ? null
        : ShotReminders(
            _reminders,
            ProjectsRepository(db, widget.clock),
            widget.clock,
          );
  }

  /// Books the open project's reminders again. A phone that refuses is not
  /// worth stopping the creator for.
  Future<void> _rebook(int projectId) async {
    try {
      await _shotReminders?.book(projectId);
    } on Object {
      // The grid works without reminders.
    }
  }

  /// A tapped reminder opens its shot's box when its project is the open one.
  Future<void> _openReminder(ReminderTap tap) async {
    final db = widget.database.current;
    final open = _open;
    if (db == null || open == null || open.projectId != tap.projectId) return;
    final shots = await ProjectsRepository(
      db,
      widget.clock,
    ).shots(tap.projectId);
    final shot = shots.where((shot) => shot.id == tap.shotId).firstOrNull;
    if (shot == null || !mounted) return;
    setState(() => _step = _Step.grid);
    await _film(db, shot);
  }

  Future<void> _signOut() async {
    final open = _open;
    if (open != null) {
      try {
        await _shotReminders?.cancel(open.projectId);
      } on Object {
        // Signing out matters more than a stray reminder.
      }
    }
    await widget.auth.signOut();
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
    await _rebook(projectId);
  }

  void _back() {
    setState(() {
      if (_step == _Step.handOff) {
        _step = _Step.grid;
      } else {
        _open = null;
      }
    });
  }

  Future<void> _film(AppDatabase db, Shot shot) async {
    final phone = widget.phone;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ShotBoxScreen(
          shot: shot,
          projects: ProjectsRepository(db, widget.clock),
          media: MediaRepository(db, phone.cameraRoll, widget.clock),
          camera: phone.camera(),
          recents: phone.recents,
          onFilled: () => Navigator.of(context).pop(),
        ),
      ),
    );
    await _rebook(shot.projectId);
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
    final fills = db == null || projects == null
        ? null
        : TestFills(db, projects, widget.clock.now);
    return PopScope(
      canPop: open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: open == null
              ? null
              : IconButton(
                  key: const Key('back-to-templates'),
                  tooltip: _step == _Step.handOff ? 'Shot grid' : 'Templates',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: _back,
                ),
          actions: [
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
                  ...?switch (_shotReminders) {
                    final reminders? => reminderTestTools(
                      reminders,
                      open.projectId,
                    ),
                    null => null,
                  },
                ],
                if (open != null && projects != null)
                  (
                    label: 'Share video',
                    run: () => _shareVideo(projects, open.projectId),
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
              onPressed: _signOut,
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
                    : switch (_step) {
                        _Step.plan => PlanScreen(
                          key: ValueKey('plan-${open.projectId}'),
                          template: open.template,
                          speech: phone.speech(),
                          memories: MemoriesRepository(db, widget.clock),
                          onDone: (plan) async {
                            await ProjectPlans(db).save(open.projectId, plan);
                            if (mounted) setState(() => _step = _Step.grid);
                          },
                        ),
                        _Step.grid => ShotGrid(
                          key: ValueKey(open.projectId),
                          projects: projects,
                          projectId: open.projectId,
                          template: open.template,
                          thumbnails: phone.thumbnails,
                          onOpen: (box) => _openBox(db, open.template, box),
                          onHandOff: () =>
                              setState(() => _step = _Step.handOff),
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
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Share video from the test panel, until the hand off screen has it.
  Future<void> _shareVideo(ProjectsRepository projects, int projectId) async {
    Navigator.of(context).pop();
    final messenger = ScaffoldMessenger.of(context);
    void say(String message) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    say('Stitching your video...');
    try {
      await ShareVideo(
        projects: projects,
        cameraRoll: widget.phone.cameraRoll,
        stitcher: _stitcher,
        tempDir: getTemporaryDirectory,
      ).share(await projects.project(projectId));
      messenger.hideCurrentSnackBar();
    } on Exception catch (e) {
      say("Couldn't share it: $e");
    }
  }
}

final _stitcher = MethodChannelVideoStitcher();
