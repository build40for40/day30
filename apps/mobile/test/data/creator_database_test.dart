import 'dart:async';

import 'package:day30/auth/auth_controller.dart';
import 'package:day30/auth/session_tokens.dart';
import 'package:day30/data/creator_database.dart';
import 'package:day30/data/database.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

class TrackedDatabase extends AppDatabase {
  TrackedDatabase(this.userId) : super(NativeDatabase.memory());

  final String userId;
  bool closed = false;

  @override
  Future<void> close() {
    closed = true;
    return super.close();
  }
}

void main() {
  late StreamController<AuthState> states;
  late List<TrackedDatabase> opened;
  late CreatorDatabase database;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() {
    states = StreamController<AuthState>();
    opened = [];
    database = CreatorDatabase(
      states.stream,
      open: (userId) {
        final db = TrackedDatabase(userId);
        opened.add(db);
        return db;
      },
    );
  });

  tearDown(() async {
    await database.dispose();
    await states.close();
  });

  Future<void> emit(AuthState state) async {
    states.add(state);
    await pumpEventQueue();
  }

  test('opens the creator\'s own database when they sign in', () async {
    await emit(const AuthRestoring());
    expect(database.current, isNull);

    await emit(const SignedIn(fakeUser));

    expect(opened.map((db) => db.userId), [fakeUser.id]);
    expect(database.current, same(opened.single));
  });

  test('closes it when they sign out', () async {
    await emit(const SignedIn(fakeUser));
    await emit(const SignedOut());

    expect(database.current, isNull);
    expect(opened.single.closed, isTrue);
  });

  test('keeps it open through a repeated sign-in', () async {
    await emit(const SignedIn(fakeUser));
    await emit(const SigningIn());
    await emit(const SignedIn(fakeUser));

    expect(opened, hasLength(1));
    expect(opened.single.closed, isFalse);
  });

  test('switches databases when someone else signs in', () async {
    await emit(const SignedIn(fakeUser));
    await emit(const SignedIn(AuthUser(id: 'user_fake02')));

    expect(opened.map((db) => db.userId), [fakeUser.id, 'user_fake02']);
    expect(opened.first.closed, isTrue);
    expect(database.current, same(opened.last));
  });
}
