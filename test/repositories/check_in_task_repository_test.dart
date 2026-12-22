import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/check_in_record.dart';
import 'package:imh/database/models/check_in_task.dart';
import 'package:imh/repositories/check_in_record_repository.dart';
import 'package:imh/repositories/check_in_task_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享 imh.db 时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-checkin-task.db';
  });

  final db = DatabaseHelper.instance;
  final repo = CheckInTaskRepository();
  final recordRepo = CheckInRecordRepository();

  tearDown(() async {
    final d = await db.db;
    await d.delete('check_in_records');
    await d.delete('check_in_tasks');
  });

  CheckInTask task({
    String title = '晨跑',
    bool isEnabled = true,
    int frequency = 1,
    String? opensAt,
    String? description,
    int makeupDays = 3,
  }) {
    return CheckInTask(
      title: title,
      isEnabled: isEnabled,
      frequency: frequency,
      opensAt: opensAt,
      description: description,
      makeupDays: makeupDays,
      createdAt: 1000,
      updatedAt: 1000,
    );
  }

  group('CheckInTaskRepository CRUD', () {
    test('create 落库并读回全部字段', () async {
      final created = await repo.create(
        task(
          opensAt: '06:00',
          description: '5 公里',
          makeupDays: 7,
          frequency: 2,
        ),
      );

      final fetched = await repo.getById(created.id!);
      expect(fetched, isNotNull);
      expect(fetched!.title, '晨跑');
      expect(fetched.isEnabled, isTrue);
      expect(fetched.frequency, 2);
      expect(fetched.opensAt, '06:00');
      expect(fetched.description, '5 公里');
      expect(fetched.makeupDays, 7);
    });

    test('getAll 与 getEnabled 按 id DESC 排序', () async {
      await repo.create(task(title: 'A'));
      await repo.create(task(title: 'B'));
      await repo.create(task(title: 'C', isEnabled: false));

      final all = await repo.getAll();
      expect(all.map((t) => t.title), ['C', 'B', 'A']);

      final enabled = await repo.getEnabled();
      expect(enabled.map((t) => t.title), ['B', 'A']);
    });

    test('update 刷新字段与 updated_at', () async {
      final created = await repo.create(task());
      final updated = created.copyWith(
        title: '夜跑',
        isEnabled: false,
        makeupDays: 7,
      );

      await repo.update(updated);

      final fetched = await repo.getById(created.id!);
      expect(fetched!.title, '夜跑');
      expect(fetched.isEnabled, isFalse);
      expect(fetched.makeupDays, 7);
      expect(fetched.updatedAt, greaterThan(1000));
    });

    test('update 传入 id 为 null 抛 ArgumentError', () {
      expect(() => repo.update(task()), throwsArgumentError);
    });
  });

  group('CheckInTaskRepository.delete 级联删除', () {
    test('删除任务时同时清除其打卡记录', () async {
      final created = await repo.create(task());

      await recordRepo.create(
        CheckInRecord(taskId: created.id!, date: '2026-01-01', createdAt: 1000),
      );
      await recordRepo.create(
        CheckInRecord(taskId: created.id!, date: '2026-01-02', createdAt: 2000),
      );

      await repo.delete(created.id!);

      expect(await repo.getById(created.id!), isNull);
      expect(await recordRepo.getByTask(created.id!), isEmpty);
    });

    test('删除某任务不影响其他任务的记录', () async {
      final taskA = await repo.create(task(title: 'A'));
      final taskB = await repo.create(task(title: 'B'));

      await recordRepo.create(
        CheckInRecord(taskId: taskB.id!, date: '2026-01-01', createdAt: 1000),
      );

      await repo.delete(taskA.id!);

      expect((await recordRepo.getByTask(taskB.id!)).length, 1);
    });
  });
}
