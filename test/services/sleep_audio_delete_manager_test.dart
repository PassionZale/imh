import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/database/models/sleep_segment.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_delete_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 睡眠录音删除编排单元测试。
///
/// 注入真实 repository（真 SQLite）与真实临时目录，断言外部行为：
/// 文件真的没了、行真的没了、聚合正确。文件不存在与 IO 异常的语义各有定义。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享 imh.db 时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-sleep-audio-manager.db';
  });

  late Directory tempRoot;
  late SleepRecordRepository repo;
  late SleepAudioDeleteManager manager;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp(
      'imh-sleep-audio-manager-test',
    );
    repo = SleepRecordRepository();
    manager = SleepAudioDeleteManager(
      resolveRoot: () async => tempRoot.path,
      repository: repo,
    );
  });

  tearDown(() async {
    await tempRoot.delete(recursive: true);
    final db = await DatabaseHelper.instance.db;
    await db.delete('sleep_segment');
    await db.delete('sleep_record');
  });

  Future<void> createSegmentFile(
    int recordId,
    int seq,
    String relativeDir,
    int byteLength,
  ) async {
    final file = File(
      '${tempRoot.path}/$relativeDir/seg_${seq.toString().padLeft(3, '0')}.m4a',
    );
    await file.parent.create(recursive: true);
    await file.writeAsBytes(List.filled(byteLength, 1));
  }

  /// 建一条已完成会话 + 两个分段：每段在临时目录下有真实文件。
  /// 段 0：1000 字节 / 900 秒；段 1：2000 字节 / 600 秒。
  Future<SleepRecord> createFinishedRecordWithTwoSegments() async {
    final created = await repo.create(
      SleepRecord(
        date: '2026-12-23',
        startedAt: 1766473200000,
        endedAt: 1766482200000,
        durationSeconds: 1500,
        audioDir: 'sleep_audio/20261223_2300',
        segmentCount: 2,
        totalSizeBytes: 3000,
        createdAt: 1766473200000,
        updatedAt: 1766482200000,
      ),
    );

    await createSegmentFile(created.id!, 0, 'sleep_audio/20261223_2300', 1000);
    await repo.addSegment(
      SleepSegment(
        sleepRecordId: created.id!,
        seq: 0,
        filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
        fileSizeBytes: 1000,
        durationSeconds: 900,
        startedAt: 1766473200000,
        createdAt: 1766474100000,
      ),
    );
    await createSegmentFile(created.id!, 1, 'sleep_audio/20261223_2300', 2000);
    await repo.addSegment(
      SleepSegment(
        sleepRecordId: created.id!,
        seq: 1,
        filePath: 'sleep_audio/20261223_2300/seg_001.m4a',
        fileSizeBytes: 2000,
        durationSeconds: 600,
        startedAt: 1766474100000,
        createdAt: 1766474400000,
      ),
    );
    return created;
  }

  Future<SleepRecord?> getRecordById(int recordId) async {
    final records = await repo.getAll();
    for (final record in records) {
      if (record.id == recordId) return record;
    }
    return null;
  }

  group('deleteSegment 删除单段', () {
    test('删除文件与分段行，并同步夜间记录聚合', () async {
      final record = await createFinishedRecordWithTwoSegments();
      final segments = await repo.getSegments(record.id!);
      final seg0Path = '${tempRoot.path}/${segments.first.filePath}';
      expect(File(seg0Path).existsSync(), isTrue);

      await manager.deleteSegment(record: record, segment: segments.first);

      // 文件真的没了
      expect(File(seg0Path).existsSync(), isFalse);
      // 行真的没了（剩段 1）
      final remaining = await repo.getSegments(record.id!);
      expect(remaining, hasLength(1));
      expect(remaining.first.seq, 1);
      // 聚合正确：按剩余分段重算
      final fresh = await getRecordById(record.id!);
      expect(fresh!.segmentCount, 1);
      expect(fresh.totalSizeBytes, 2000);
      expect(fresh.durationSeconds, 600);
      // 段 1 的文件不受影响
      final seg1Path = '${tempRoot.path}/${remaining.first.filePath}';
      expect(File(seg1Path).existsSync(), isTrue);
    });

    test('文件不存在时仍删除分段行（幂等）', () async {
      final record = await createFinishedRecordWithTwoSegments();
      final segments = await repo.getSegments(record.id!);
      File('${tempRoot.path}/${segments.first.filePath}').deleteSync();

      await manager.deleteSegment(record: record, segment: segments.first);

      final remaining = await repo.getSegments(record.id!);
      expect(remaining, hasLength(1));
      expect(remaining.first.seq, 1);
      final fresh = await getRecordById(record.id!);
      expect(fresh!.segmentCount, 1);
      expect(fresh.totalSizeBytes, 2000);
    });

    test('文件删除失败时异常上抛，分段行与聚合保持不变', () async {
      final record = await createFinishedRecordWithTwoSegments();
      final segments = await repo.getSegments(record.id!);
      final failingManager = SleepAudioDeleteManager(
        resolveRoot: () async => tempRoot.path,
        repository: repo,
        deleteFile: (_) =>
            Future.error(const FileSystemException('模拟删除失败', 'seg_000.m4a')),
      );

      await expectLater(
        failingManager.deleteSegment(record: record, segment: segments.first),
        throwsA(isA<FileSystemException>()),
      );

      final remaining = await repo.getSegments(record.id!);
      expect(remaining, hasLength(2));
      final fresh = await getRecordById(record.id!);
      expect(fresh!.segmentCount, 2);
      expect(fresh.totalSizeBytes, 3000);
    });

    test('录音中的会话拒绝删除单段，不碰任何数据', () async {
      final record = await repo.create(
        SleepRecord(
          date: '2026-12-23',
          startedAt: 1766473200000,
          audioDir: 'sleep_audio/20261223_2300',
          createdAt: 1766473200000,
          updatedAt: 1766473200000,
        ),
      );
      final segment = await repo.addSegment(
        SleepSegment(
          sleepRecordId: record.id!,
          seq: 0,
          filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
          fileSizeBytes: 1000,
          durationSeconds: 900,
          startedAt: 1766473200000,
          createdAt: 1766474100000,
        ),
      );

      await expectLater(
        manager.deleteSegment(record: record, segment: segment),
        throwsA(isA<StateError>()),
      );

      expect(await repo.getSegments(record.id!), hasLength(1));
      final fresh = await getRecordById(record.id!);
      expect(fresh!.segmentCount, 1);
    });
  });

  group('deleteRecord 删除整夜', () {
    test('该夜全部段文件与两表行级联删除', () async {
      final record = await createFinishedRecordWithTwoSegments();
      final segments = await repo.getSegments(record.id!);

      await manager.deleteRecord(record: record);

      for (final segment in segments) {
        expect(
          File('${tempRoot.path}/${segment.filePath}').existsSync(),
          isFalse,
          reason: '${segment.filePath} 应已删除',
        );
      }
      expect(await repo.getSegments(record.id!), isEmpty);
      expect(await getRecordById(record.id!), isNull);
    });

    test('部分段文件缺失时其余文件与行仍全部删除（幂等）', () async {
      final record = await createFinishedRecordWithTwoSegments();
      final segments = await repo.getSegments(record.id!);
      File('${tempRoot.path}/${segments.first.filePath}').deleteSync();

      await manager.deleteRecord(record: record);

      expect(
        File('${tempRoot.path}/${segments.last.filePath}').existsSync(),
        isFalse,
      );
      expect(await repo.getSegments(record.id!), isEmpty);
      expect(await getRecordById(record.id!), isNull);
    });

    test('段文件删除失败时异常上抛，两表行保持不变', () async {
      final record = await createFinishedRecordWithTwoSegments();
      final segments = await repo.getSegments(record.id!);
      var calls = 0;
      final failingManager = SleepAudioDeleteManager(
        resolveRoot: () async => tempRoot.path,
        repository: repo,
        deleteFile: (path) async {
          calls++;
          if (calls == 1) {
            // 第一个文件真实删除成功（先删文件再删行的顺序下允许部分成功）
            await File(path).delete();
            return;
          }
          throw const FileSystemException('模拟删除失败', 'seg_001.m4a');
        },
      );

      await expectLater(
        failingManager.deleteRecord(record: record),
        throwsA(isA<FileSystemException>()),
      );

      // 已删的文件保持已删，未删的保留
      expect(
        File('${tempRoot.path}/${segments.first.filePath}').existsSync(),
        isFalse,
      );
      expect(
        File('${tempRoot.path}/${segments.last.filePath}').existsSync(),
        isTrue,
      );
      // 两表行都在，可重试
      expect(await repo.getSegments(record.id!), hasLength(2));
      expect(await getRecordById(record.id!), isNotNull);
    });

    test('录音中的会话拒绝删除整夜，不碰任何数据', () async {
      final record = await repo.create(
        SleepRecord(
          date: '2026-12-23',
          startedAt: 1766473200000,
          audioDir: 'sleep_audio/20261223_2300',
          createdAt: 1766473200000,
          updatedAt: 1766473200000,
        ),
      );
      await repo.addSegment(
        SleepSegment(
          sleepRecordId: record.id!,
          seq: 0,
          filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
          fileSizeBytes: 1000,
          durationSeconds: 900,
          startedAt: 1766473200000,
          createdAt: 1766474100000,
        ),
      );

      await expectLater(
        manager.deleteRecord(record: record),
        throwsA(isA<StateError>()),
      );

      expect(await repo.getSegments(record.id!), hasLength(1));
      expect(await getRecordById(record.id!), isNotNull);
    });
  });
}
