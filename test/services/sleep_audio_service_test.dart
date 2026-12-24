import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_orphan_cleaner.dart';
import 'package:imh/services/sleep_audio/sleep_audio_service.dart';
import 'package:imh/services/sleep_audio/sleep_recorder_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_recording_session_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 睡眠录音应用级服务单元测试。
///
/// 服务是 UI 与会话管理器之间的接线层：注入 fake gateway 与真实会话管理器
/// （真 SQLite + 临时目录 + 可控定时器），断言权限结果透传、录音状态变化
/// 与监听者通知、录音异常收尾状态暴露、启动收尾（残留会话收尾 + 孤儿目录清理）、
/// gateway 资源释放。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享 imh.db 时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-sleep-audio-service.db';
  });

  late Directory tempRoot;
  late _FakeRecorderGateway gateway;
  late SleepAudioService service;
  late int notifications;
  late Future<void> Function()? rotationTick;

  /// 定时器工厂桩：捕获轮转回调供测试手动触发
  Timer capturingScheduleTimer(
    Duration duration,
    Future<void> Function() onTick,
  ) {
    rotationTick = onTick;
    return _NoOpTimer();
  }

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp(
      'imh-sleep-audio-service-test',
    );
    gateway = _FakeRecorderGateway();
    rotationTick = null;
    service = SleepAudioService(
      gateway: gateway,
      manager: SleepRecordingSessionManager(
        gateway: gateway,
        resolveRoot: () async => tempRoot.path,
        scheduleTimer: capturingScheduleTimer,
      ),
      orphanCleaner: SleepAudioOrphanCleaner(
        resolveRoot: () async => tempRoot.path,
      ),
    );
    notifications = 0;
    service.addListener(() => notifications++);
  });

  tearDown(() async {
    await tempRoot.delete(recursive: true);
    final db = await DatabaseHelper.instance.db;
    await db.delete('sleep_segment');
    await db.delete('sleep_record');
  });

  group('requestPermission 权限', () {
    test('透传 gateway 的授权结果', () async {
      gateway.permissionGranted = true;
      expect(await service.requestPermission(), isTrue);
      expect(gateway.permissionRequests, 1);

      gateway.permissionGranted = false;
      expect(await service.requestPermission(), isFalse);
      expect(gateway.permissionRequests, 2);
    });
  });

  group('start / stop 录音状态', () {
    test('初始空闲；start 后进入录音中并通知监听者', () async {
      expect(service.isRecording, isFalse);

      final record = await service.start();

      expect(service.isRecording, isTrue);
      expect(record.id, isNotNull);
      expect(record.endedAt, isNull);
      expect(notifications, 1);
    });

    test('stop 后回到空闲并通知监听者，记录完成落库', () async {
      await service.start();
      notifications = 0;

      final finished = await service.stop();

      expect(service.isRecording, isFalse);
      expect(finished.endedAt, isNotNull);
      expect(notifications, 1);

      final stored = await SleepRecordRepository().getAll();
      expect(stored, hasLength(1));
      expect(stored.first.endedAt, isNotNull);
    });

    test('录音中再次 start 被拒绝且状态不变', () async {
      await service.start();

      await expectLater(service.start(), throwsA(isA<StateError>()));
      expect(service.isRecording, isTrue);
      expect(notifications, 1);
    });
  });

  group('录音异常收尾状态', () {
    test('轮转写失败被优雅收尾后经 lastWriteFailure 暴露并通知监听者', () async {
      await service.start();
      gateway.stopError = Exception('模拟磁盘写满');
      notifications = 0;

      final tick = rotationTick;
      expect(tick, isNotNull, reason: '当前没有已调度的轮转回调');
      await tick!();

      expect(service.isRecording, isFalse);
      expect(service.lastWriteFailure, isNotNull);
      expect(service.lastWriteFailure!.cause, same(gateway.stopError));
      // 已成功段保留、会话聚合成完整记录
      expect(service.lastWriteFailure!.record, isNotNull);
      expect(service.lastWriteFailure!.record!.endedAt, isNotNull);
      expect(notifications, 1);

      // UI 展示提示后清除
      service.consumeWriteFailure();
      expect(service.lastWriteFailure, isNull);
    });

    test('正常开始/停止不产生异常收尾状态', () async {
      await service.start();
      await service.stop();

      expect(service.lastWriteFailure, isNull);
    });
  });

  group('recoverOnStartup 启动收尾', () {
    test('收尾残留会话并清理孤儿目录，被引用目录保留', () async {
      final repository = SleepRecordRepository();
      final startedAt = DateTime(2026, 12, 23, 23, 0);
      final record = await repository.create(
        SleepRecord(
          date: '2026-12-23',
          startedAt: startedAt.millisecondsSinceEpoch,
          audioDir: 'sleep_audio/20261223_2300',
          createdAt: startedAt.millisecondsSinceEpoch,
          updatedAt: startedAt.millisecondsSinceEpoch,
        ),
      );
      // 崩溃现场：seg_000 已关闭落盘
      File('${tempRoot.path}/sleep_audio/20261223_2300/seg_000.m4a')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(List.filled(4096, 0xCD));
      // 孤儿目录：没有任何记录引用
      final orphanDir = Directory('${tempRoot.path}/sleep_audio/20261201_2200')
        ..createSync(recursive: true);
      File(
        '${orphanDir.path}/seg_000.m4a',
      ).writeAsBytesSync(List.filled(64, 0x11));

      await service.recoverOnStartup();

      // 残留会话收尾成完整记录，收尾补出的分段指向磁盘上真实存在的文件
      final stored = await repository.getAll();
      final updated = stored.firstWhere((r) => r.id == record.id);
      expect(updated.endedAt, isNotNull);
      final segments = await repository.getSegments(record.id!);
      expect(segments, hasLength(1));
      expect(
        File('${tempRoot.path}/${segments.first.filePath}').existsSync(),
        isTrue,
      );

      // 孤儿目录被删除，被引用目录保留
      expect(orphanDir.existsSync(), isFalse);
      expect(
        Directory('${tempRoot.path}/sleep_audio/20261223_2300').existsSync(),
        isTrue,
      );
    });

    test('启动收尾失败不抛出，不影响 App 启动', () async {
      final failingService = SleepAudioService(
        gateway: gateway,
        manager: SleepRecordingSessionManager(
          gateway: gateway,
          resolveRoot: () async => throw StateError('根目录解析失败'),
          scheduleTimer: capturingScheduleTimer,
        ),
        orphanCleaner: SleepAudioOrphanCleaner(
          resolveRoot: () async => throw StateError('根目录解析失败'),
        ),
      );

      // 不抛出即为通过
      await failingService.recoverOnStartup();
    });
  });

  test('dispose 释放 gateway 资源', () {
    service.dispose();

    expect(gateway.disposeCalls, 1);
  });
}

/// fake gateway：记录权限请求与释放次数；录音接口按真实契约占位，
/// stopError 非 null 时模拟磁盘写满等写失败。
class _FakeRecorderGateway implements SleepAudioRecorderGateway {
  bool permissionGranted = true;
  int permissionRequests = 0;
  int disposeCalls = 0;
  Object? stopError;

  @override
  Future<bool> hasPermission() async {
    permissionRequests++;
    return permissionGranted;
  }

  @override
  Future<void> start(String absoluteFilePath) async {}

  @override
  Future<void> stop() async {
    if (stopError != null) throw stopError!;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _NoOpTimer implements Timer {
  @override
  void cancel() {}

  @override
  bool get isActive => false;

  @override
  int get tick => 0;
}
