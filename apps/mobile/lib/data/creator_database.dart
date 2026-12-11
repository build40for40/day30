import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../auth/auth_controller.dart';
import 'database.dart';

/// The signed-in creator's database: opened when they sign in, closed when
/// they sign out, so two creators on one phone never share data.
class CreatorDatabase {
  CreatorDatabase(
    Stream<AuthState> states, {
    this._open = openCreatorDatabase,
  }) {
    _subscription = states.listen(_follow);
  }

  final AppDatabase Function(String userId) _open;
  late final StreamSubscription<AuthState> _subscription;
  String? _userId;
  AppDatabase? _database;

  /// Null while nobody is signed in.
  AppDatabase? get current => _database;

  void _follow(AuthState state) {
    switch (state) {
      case SignedIn(:final user) when user.id != _userId:
        _close();
        _userId = user.id;
        _database = _open(user.id);
      case SignedOut():
        _close();
      case SignedIn() || AuthRestoring() || SigningIn():
        break;
    }
  }

  void _close() {
    unawaited(_database?.close());
    _database = null;
    _userId = null;
  }

  Future<void> dispose() async {
    await _subscription.cancel();
    await _database?.close();
  }
}

/// A file per creator, named after their WorkOS user id.
AppDatabase openCreatorDatabase(String userId) => AppDatabase(
  LazyDatabase(() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, 'creators', '$userId.sqlite'));
    await file.parent.create(recursive: true);
    return NativeDatabase.createInBackground(file);
  }),
);
