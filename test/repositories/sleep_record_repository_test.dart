import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/database/models/sleep_segment.dart';
import 'package:imh/repositories/sleep_record_repository.dart';

/// 走 sqflite_common_ffi（本地真 SQLite）测试 repository 的真实 SQL 逻辑。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享 imh.db 时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-sleep.db';
  });

  final db = DatabaseHelper.instance;
  final repo = SleepRecordRepository();

  tearDown(() async {
    final d = await db.db;
    await d.delete('sleep_segment');
    await d.delete('sleep_record');
  });

  SleepRecord record({
    String date = '2026-12-23',
    int startedAt = 1766473200000,
    int? endedAt,
    String audioDir = 'sleep_audio/20261223_2300',
  }) {
    return SleepRecord(
      date: date,
      startedAt: startedAt,
      endedAt: endedAt,
      audioDir: audioDir,
      createdAt: 1766473200000,
      updatedAt: 1766473200000,
    );
  }

  SleepSegment segment({
    required int recordId,
    int seq = 0,
    String filePath = 'sleep_audio/20261223_2300/seg_000.m4a',
    int? fileSizeBytes = 3782528,
    int? durationSeconds = 900,
    int startedAt = 1766473200000,
  }) {
    return SleepSegment(
      sleepRecordId: recordId,
      seq: seq,
      filePath: filePath,
      fileSizeBytes: fileSizeBytes,
      durationSeconds: durationSeconds,
      startedAt: startedAt,
      createdAt: 1766473260000,
    );
  }

  group('create 创建会话', () {
    test('create 返回带 id 的记录并落库，聚合字段为初始值', () async {
      final created = await repo.create(record());

      expect(created.id, isNotNull);
      expect(created.date, '2026-12-23');
      expect(created.startedAt, 1766473200000);
      expect(created.endedAt, isNull);
      expect(created.durationSeconds, isNull);
      expect(created.audioDir, 'sleep_audio/20261223_2300');
      expect(created.segmentCount, 0);
      expect(created.totalSizeBytes, 0);

      final list = await repo.getAll();
      expect(list, hasLength(1));
      expect(list.first.id, created.id);
      expect(list.first.segmentCount, 0);
    });
  });

  group('getAll 按日期倒序列出会话', () {
    test('按 date DESC 排序，同一日期按 started_at DESC', () async {
      await repo.create(record(date: '2026-12-21', startedAt: 100));
      await repo.create(record(date: '2026-12-23', startedAt: 300));
      await repo.create(record(date: '2026-12-23', startedAt: 200));
      await repo.create(record(date: '2026-12-22', startedAt: 150));

      final list = await repo.getAll();

      expect(list.map((r) => r.date).toList(), [
        '2026-12-23',
        '2026-12-23',
        '2026-12-22',
        '2026-12-21',
      ]);
      expect(list[0].startedAt, 300);
      expect(list[1].startedAt, 200);
    });
  });

  group('getById 按主键查单条', () {
    test('存在的 id 返回对应记录，字段完整', () async {
      final created = await repo.create(
        record(date: '2026-12-22', startedAt: 111),
      );

      final fetched = await repo.getById(created.id!);

      expect(fetched, isNotNull);
      expect(fetched!.id, created.id);
      expect(fetched.date, '2026-12-22');
      expect(fetched.startedAt, 111);
      expect(fetched.endedAt, isNull);
      expect(fetched.audioDir, 'sleep_audio/20261223_2300');
    });

    test('不存在的 id 返回 null', () async {
      expect(await repo.getById(9999), isNull);
    });
  });

  group('addSegment 追加分段', () {
    test('分段落库返回带 id，getSegments 按 seq ASC 读出', () async {
      final created = await repo.create(record());
      await repo.addSegment(segment(recordId: created.id!, seq: 0));
      await repo.addSegment(
        segment(
          recordId: created.id!,
          seq: 1,
          filePath: 'sleep_audio/20261223_2300/seg_001.m4a',
          startedAt: 1766474100000,
        ),
      );

      final segments = await repo.getSegments(created.id!);

      expect(segments, hasLength(2));
      expect(segments.map((s) => s.seq).toList(), [0, 1]);
      expect(segments[1].filePath, 'sleep_audio/20261223_2300/seg_001.m4a');
      expect(segments[1].fileSizeBytes, 3782528);
      expect(segments[1].durationSeconds, 900);
    });

    test('追加分段后记录的分段数与总大小同步更新', () async {
      final created = await repo.create(record());
      await repo.addSegment(
        segment(recordId: created.id!, seq: 0, fileSizeBytes: 1000),
      );
      await repo.addSegment(
        segment(
          recordId: created.id!,
          seq: 1,
          filePath: 'sleep_audio/20261223_2300/seg_001.m4a',
          fileSizeBytes: 2500,
        ),
      );

      final list = await repo.getAll();
      final updated = list.firstWhere((r) => r.id == created.id);
      expect(updated.segmentCount, 2);
      expect(updated.totalSizeBytes, 3500);
    });
  });

  group('finishSession 完成会话', () {
    test('设置结束时间，时长按分段之和聚合（非墙钟差）', () async {
      final created = await repo.create(record());
      await repo.addSegment(
        segment(
          recordId: created.id!,
          seq: 0,
          fileSizeBytes: 1000,
          durationSeconds: 900,
        ),
      );
      await repo.addSegment(
        segment(
          recordId: created.id!,
          seq: 1,
          filePath: 'sleep_audio/20261223_2300/seg_001.m4a',
          fileSizeBytes: 2500,
          durationSeconds: 905,
        ),
      );

      // 墙钟差 32400s ≠ 分段之和 1805s，聚合应取分段之和
      final finished = await repo.finishSession(
        created.id!,
        endedAt: 1766505600000,
      );

      expect(finished, isNotNull);
      expect(finished!.endedAt, 1766505600000);
      expect(finished.durationSeconds, 1805);
      expect(finished.segmentCount, 2);
      expect(finished.totalSizeBytes, 3500);

      // 落库结果一致
      final list = await repo.getAll();
      final stored = list.firstWhere((r) => r.id == created.id);
      expect(stored.endedAt, 1766505600000);
      expect(stored.durationSeconds, 1805);
      expect(stored.segmentCount, 2);
      expect(stored.totalSizeBytes, 3500);
    });

    test('无分段也能完成：时长 0、段数 0', () async {
      final created = await repo.create(record());

      final finished = await repo.finishSession(
        created.id!,
        endedAt: 1766505600000,
      );

      expect(finished, isNotNull);
      expect(finished!.endedAt, 1766505600000);
      expect(finished.durationSeconds, 0);
      expect(finished.segmentCount, 0);
      expect(finished.totalSizeBytes, 0);
    });

    test('记录不存在时返回 null', () async {
      final finished = await repo.finishSession(9999, endedAt: 1766505600000);
      expect(finished, isNull);
    });
  });

  group('deleteSegment 删除单段', () {
    test('分段行被删除，完成会话的聚合同步缩小', () async {
      final created = await repo.create(record());
      await repo.addSegment(
        segment(
          recordId: created.id!,
          seq: 0,
          fileSizeBytes: 1000,
          durationSeconds: 900,
        ),
      );
      await repo.addSegment(
        segment(
          recordId: created.id!,
          seq: 1,
          filePath: 'sleep_audio/20261223_2300/seg_001.m4a',
          fileSizeBytes: 2500,
          durationSeconds: 905,
        ),
      );
      await repo.finishSession(created.id!, endedAt: 1766505600000);

      final segments = await repo.getSegments(created.id!);
      await repo.deleteSegment(segments[1].id!);

      // 分段行已删
      final remaining = await repo.getSegments(created.id!);
      expect(remaining, hasLength(1));
      expect(remaining.first.seq, 0);

      // 会话聚合同步缩小（含时长）
      final list = await repo.getAll();
      final updated = list.firstWhere((r) => r.id == created.id);
      expect(updated.segmentCount, 1);
      expect(updated.totalSizeBytes, 1000);
      expect(updated.durationSeconds, 900);
    });

    test('录音中的会话删除分段后时长仍为 null', () async {
      final created = await repo.create(record());
      await repo.addSegment(
        segment(
          recordId: created.id!,
          seq: 0,
          fileSizeBytes: 1000,
          durationSeconds: 900,
        ),
      );

      final segments = await repo.getSegments(created.id!);
      await repo.deleteSegment(segments.first.id!);

      final list = await repo.getAll();
      final updated = list.firstWhere((r) => r.id == created.id);
      expect(updated.endedAt, isNull);
      expect(updated.durationSeconds, isNull);
      expect(updated.segmentCount, 0);
      expect(updated.totalSizeBytes, 0);
    });
  });

  group('deleteRecord 删除整夜', () {
    test('记录行与该夜全部分段行一并删除，其他夜不受影响', () async {
      final first = await repo.create(record(date: '2026-12-22'));
      await repo.addSegment(segment(recordId: first.id!, seq: 0));
      final second = await repo.create(
        record(date: '2026-12-23', audioDir: 'sleep_audio/20261223_2300'),
      );
      await repo.addSegment(
        segment(
          recordId: second.id!,
          seq: 0,
          filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
        ),
      );
      await repo.addSegment(
        segment(
          recordId: second.id!,
          seq: 1,
          filePath: 'sleep_audio/20261223_2300/seg_001.m4a',
        ),
      );

      await repo.deleteRecord(second.id!);

      // 整夜记录与分段全部删除
      final records = await repo.getAll();
      expect(records.map((r) => r.id), [first.id]);

      final segments = await repo.getSegments(second.id!);
      expect(segments, isEmpty);

      // 其他夜的分段不受影响
      final firstSegments = await repo.getSegments(first.id!);
      expect(firstSegments, hasLength(1));
    });

    test('删除不存在的记录静默返回', () async {
      await repo.deleteRecord(9999);
    });
  });
}
