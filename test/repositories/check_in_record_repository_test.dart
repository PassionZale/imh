import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/check_in_record.dart';
import 'package:imh/repositories/check_in_record_repository.dart';

/// getStreakDays 依赖 DateTime.now()，测试用真实当前日期构造数据，
/// 日期格式与仓库内部 _formatDate 保持一致（本地时区、零填充）。
String _fmt(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享 imh.db 时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-checkin-record.db';
  });

  final db = DatabaseHelper.instance;
  final repo = CheckInRecordRepository();

  tearDown(() async {
    await (await db.db).delete('check_in_records');
  });

  CheckInRecord record(int taskId, String date) {
    return CheckInRecord(taskId: taskId, date: date, createdAt: 1000);
  }

  group('基础查询', () {
    test('create 落库并读回', () async {
      final created = await repo.create(record(1, '2026-01-01'));

      expect(created.id, isNotNull);
      final list = await repo.getByTaskAndDate(1, '2026-01-01');
      expect(list, hasLength(1));
      expect(list.first.taskId, 1);
      expect(list.first.date, '2026-01-01');
    });

    test('getByTask 按 date DESC 排序，任务之间隔离', () async {
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(1, '2026-01-10'));
      await repo.create(record(1, '2026-01-05'));
      await repo.create(record(2, '2026-01-03'));

      final list = await repo.getByTask(1);

      expect(list.map((r) => r.date).toList(), [
        '2026-01-10',
        '2026-01-05',
        '2026-01-01',
      ]);
    });

    test('getByDate 跨任务按日期过滤', () async {
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(2, '2026-01-01'));
      await repo.create(record(1, '2026-01-02'));

      expect((await repo.getByDate('2026-01-01')).length, 2);
      expect((await repo.getByDate('2026-01-02')).length, 1);
    });

    test('getByTaskAndDate 只返回指定任务指定日期', () async {
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(2, '2026-01-01'));

      expect((await repo.getByTaskAndDate(1, '2026-01-01')).length, 2);
      expect((await repo.getByTaskAndDate(2, '2026-01-01')).length, 1);
      expect((await repo.getByTaskAndDate(1, '2026-01-02')), isEmpty);
    });

    test('deleteByTask 清空该任务记录', () async {
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(1, '2026-01-02'));
      await repo.create(record(2, '2026-01-01'));

      await repo.deleteByTask(1);

      expect(await repo.getByTask(1), isEmpty);
      expect((await repo.getByTask(2)).length, 1);
    });
  });

  group('getDateCountMap', () {
    test('按日期聚合打卡次数', () async {
      // task 1：01-01 两次、01-02 一次
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(1, '2026-01-02'));

      final map = await repo.getDateCountMap(1);

      expect(map, {'2026-01-01': 2, '2026-01-02': 1});
    });
  });

  group('getMonthlyStats', () {
    test('只统计打卡次数 >= frequency 的天数', () async {
      // frequency = 2：01-01 两次（算完成）、01-02 一次（不算）、01-03 两次
      for (var i = 0; i < 2; i++) {
        await repo.create(record(1, '2026-01-01'));
      }
      await repo.create(record(1, '2026-01-02'));
      for (var i = 0; i < 2; i++) {
        await repo.create(record(1, '2026-01-03'));
      }

      expect(await repo.getMonthlyStats(1, 2026, 1, 2), 2);
    });

    test('不跨月统计：其他月份的数据不计入', () async {
      await repo.create(record(1, '2026-01-31'));
      await repo.create(record(1, '2026-02-01'));

      expect(await repo.getMonthlyStats(1, 2026, 1, 1), 1);
      expect(await repo.getMonthlyStats(1, 2026, 2, 1), 1);
    });

    test('frequency = 1 时单次打卡即算完成', () async {
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(1, '2026-01-02'));

      expect(await repo.getMonthlyStats(1, 2026, 1, 1), 2);
    });
  });

  group('getCountByTaskAndDateRange', () {
    test('范围左闭右开 [start, end)，并按日期聚合次数', () async {
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(1, '2026-01-01'));
      await repo.create(record(1, '2026-01-15'));
      // 边界外：end 当天与开始前的记录
      await repo.create(record(1, '2026-02-01'));
      await repo.create(record(1, '2025-12-31'));

      final map = await repo.getCountByTaskAndDateRange(
        1,
        '2026-01-01',
        '2026-02-01',
      );

      expect(map, {'2026-01-01': 2, '2026-01-15': 1});
    });
  });

  group('batchCreateForDate', () {
    test('批量创建指定次数的补卡记录', () async {
      final created = await repo.batchCreateForDate(1, '2026-01-01', 3);

      expect(created, 3);
      final map = await repo.getDateCountMap(1);
      expect(map['2026-01-01'], 3);
    });

    test('count = 0 时不产生记录', () async {
      await repo.batchCreateForDate(1, '2026-01-01', 0);

      expect(await repo.getDateCountMap(1), isEmpty);
    });
  });

  group('getStreakDays', () {
    final now = DateTime.now();
    final today = _fmt(now);
    final yesterday = _fmt(now.subtract(const Duration(days: 1)));
    final twoDaysAgo = _fmt(now.subtract(const Duration(days: 2)));
    final threeDaysAgo = _fmt(now.subtract(const Duration(days: 3)));

    test('今天已完成（count >= frequency）：从今天连续往前数', () async {
      // 今天 2 次、昨天 2 次、前天 1 次（断档）→ streak = 2
      for (var i = 0; i < 2; i++) {
        await repo.create(record(1, today));
      }
      for (var i = 0; i < 2; i++) {
        await repo.create(record(1, yesterday));
      }
      await repo.create(record(1, twoDaysAgo));

      expect(await repo.getStreakDays(1, 2), 2);
    });

    test('今天未完成：从昨天开始往前数', () async {
      // 今天 1 次（< frequency=2，不算）、昨天 2 次、前天 2 次 → streak = 2
      await repo.create(record(1, today));
      await repo.create(record(1, yesterday));
      await repo.create(record(1, yesterday));
      await repo.create(record(1, twoDaysAgo));
      await repo.create(record(1, twoDaysAgo));

      expect(await repo.getStreakDays(1, 2), 2);
    });

    test('今天完成但昨天断档：streak = 1', () async {
      await repo.create(record(1, today));
      await repo.create(record(1, today));
      // 昨天只有 1 次，frequency = 2，断档
      await repo.create(record(1, yesterday));
      // 大前天连续无意义，中间已断
      await repo.create(record(1, threeDaysAgo));
      await repo.create(record(1, threeDaysAgo));

      expect(await repo.getStreakDays(1, 2), 1);
    });

    test('完全没有记录：streak = 0', () async {
      expect(await repo.getStreakDays(1, 1), 0);
    });
  });
}
