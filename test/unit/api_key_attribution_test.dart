import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:task_calendar_sync/data/local/app_database.dart';
import 'package:task_calendar_sync/data/repositories/task_repository.dart';
import 'package:task_calendar_sync/data/services/auth_service.dart';
import 'package:task_calendar_sync/data/services/database_service.dart';
import 'package:task_calendar_sync/data/services/server_config.dart';
import 'package:task_calendar_sync/domain/models/category_item.dart';
import 'package:task_calendar_sync/domain/models/task_item.dart';
import 'package:task_calendar_sync/state/app_state.dart';
import 'package:task_calendar_sync/state/auth_state.dart';
import 'package:task_calendar_sync/ui/screens/home/widgets/task_item_tile.dart';
import 'package:task_calendar_sync/ui/theme/app_theme.dart';

String _fakeJwt(String userId) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode(json.encode({
        'id': userId,
        'type': 'auth',
        'exp': DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000,
      })))
      .replaceAll('=', '');
  return '$header.$payload.sig';
}

void main() {
  test('TaskItem preserves createdByKeyId and createdByKeyName across map round-trip', () {
    final now = DateTime.utc(2026, 12, 22, 12, 0);
    final task = TaskItem(
      id: 'task_abc',
      userId: 'u1',
      title: 'API task',
      baseImportance: 2,
      effectiveImportance: 2,
      createdAt: now,
      givenById: 'tg_1',
      givenByName: 'Alice',
      createdByKeyId: 'key_123',
      createdByKeyName: 'muse',
    );

    final restored = TaskItem.fromMap(task.toMap());
    expect(restored.createdByKeyId, equals('key_123'));
    expect(restored.createdByKeyName, equals('muse'));
    expect(restored.givenById, equals('tg_1'));
    expect(restored.givenByName, equals('Alice'));

    final edited = restored.copyWith(title: 'Updated title');
    expect(edited.createdByKeyId, equals('key_123'));
    expect(edited.createdByKeyName, equals('muse'));
    expect(edited.givenByName, equals('Alice'));
  });

  test('Cloud sync hydrates createdByKeyName and keeps category filtering working', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final repo = TaskRepository(db);
    await repo.loadForUser('u1', email: 'u1@example.com');

    final client = MockClient((req) async {
      if (req.url.path == '/api/collections/tasks/records' && req.method == 'GET') {
        return http.Response(
          json.encode({
            'page': 1,
            'perPage': 500,
            'totalItems': 2,
            'items': [
              {
                'id': 'pb_api_1',
                'user': 'u1',
                'clientId': 'task_1',
                'title': 'Synced API task',
                'categoryId': 'work',
                'baseImportance': 2,
                'effectiveImportance': 2,
                'status': 'pending',
                'isOverdue': false,
                'clientCreatedAt': '2026-12-22T12:00:00Z',
                'clientUpdatedAt': '2026-12-22T12:00:00Z',
                'createdByKeyId': 'key_muse',
                'createdByKeyName': 'muse',
                'attachmentPaths': [],
                'subtasks': [],
              },
              {
                'id': 'pb_ui_1',
                'user': 'u1',
                'clientId': 'ui_1',
                'title': 'Synced UI task',
                'categoryId': 'personal',
                'baseImportance': 1,
                'effectiveImportance': 1,
                'status': 'pending',
                'isOverdue': false,
                'clientCreatedAt': '2026-12-22T12:00:00Z',
                'clientUpdatedAt': '2026-12-22T12:00:00Z',
                'attachmentPaths': [],
                'subtasks': [],
              },
            ],
          }),
          200,
        );
      }
      return http.Response(json.encode({'page': 1, 'perPage': 500, 'totalItems': 0, 'items': []}), 200);
    });

    final pb = PocketBase('https://example.invalid', httpClientFactory: () => client);
    pb.authStore.save(
      _fakeJwt('u1'),
      RecordModel({'id': 'u1', 'email': 'u1@example.com', 'displayName': 'User'}),
    );
    final authService = AuthService(pb, ServerConfig(prefs));
    final dbService = DatabaseService(pb, db, repo);
    addTearDown(dbService.dispose);

    final container = ProviderContainer(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        authServiceProvider.overrideWithValue(authService),
        databaseServiceProvider.overrideWithValue(dbService),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(tasksProvider, (_, _) {});
    addTearDown(sub.close);

    await dbService.performCloudSync(userId: 'u1');
    await pumpEventQueue();

    final tasks = container.read(tasksProvider);
    final apiTask = tasks.firstWhere((t) => t.id == 'task_1');
    final uiTask = tasks.firstWhere((t) => t.id == 'ui_1');
    expect(apiTask.createdByKeyId, equals('key_muse'));
    expect(apiTask.createdByKeyName, equals('muse'));
    expect(uiTask.createdByKeyName, isNull);

    container.read(activeCategoryTabProvider.notifier).setCategory('work');
    final workTasks = container.read(sectionedTasksProvider).level2Tasks;
    expect(workTasks.map((t) => t.id).toList(), equals(['task_1']));
  });

  testWidgets('TaskItemTile renders API key chip alongside existing task-giver chip', (tester) async {
    final now = DateTime.utc(2026, 12, 22, 12, 0);
    final bothTags = TaskItem(
      id: 'task_both',
      userId: 'u1',
      title: 'Dual tagged task',
      categoryId: 'work',
      baseImportance: 2,
      effectiveImportance: 2,
      createdAt: now,
      givenById: 'tg_bob',
      givenByName: 'Bob',
      createdByKeyId: 'key_antigravity',
      createdByKeyName: 'antigravity',
    );
    final untagged = TaskItem(
      id: 'task_plain',
      userId: 'u1',
      title: 'Plain task',
      categoryId: 'work',
      baseImportance: 1,
      effectiveImportance: 1,
      createdAt: now,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme(),
        home: Scaffold(
          body: Column(
            children: [
              TaskItemTile(
                task: bothTags,
                categories: const [CategoryItem(id: 'work', name: 'Work', colorValue: 0xFF3CA89C)],
                onTap: () {},
                onToggleComplete: () {},
                onToggleInProgress: () {},
              ),
              TaskItemTile(
                task: untagged,
                categories: const [CategoryItem(id: 'work', name: 'Work', colorValue: 0xFF3CA89C)],
                onTap: () {},
                onToggleComplete: () {},
                onToggleInProgress: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('From Bob'), findsOneWidget);
    expect(find.text('via antigravity'), findsOneWidget);
    expect(find.byIcon(Icons.vpn_key_outlined), findsOneWidget);
  });
}
