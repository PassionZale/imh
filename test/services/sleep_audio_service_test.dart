import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_service.dart';
import 'package:imh/services/sleep_audio/sleep_recorder_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_recording_session_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 睡眠录音应用级服务单元测试。
///
/// 服务是 UI 与会话管理器之间的接线层：注入 fake gateway 与真实会话管理器
/// （真 SQLite + 临时目录 + 可控定时器），断言权限结果透传、录音状态变化
/// 与监听者通知、gateway 资源释放。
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

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp(
      'imh-sleep-audio-service-test',
    );
    gateway = _FakeRecorderGateway();
    service = SleepAudioService(
      gateway: gateway,
      manager: SleepRecordingSessionManager(
        gateway: gateway,
        resolveRoot: () async => tempRoot.path,
        scheduleTimer: _noOpScheduleTimer,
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

  test('dispose 释放 gateway 资源', () {
    service.dispose();

    expect(gateway.disposeCalls, 1);
  });
}

/// fake gateway：记录权限请求与释放次数；录音接口按真实契约占位
class _FakeRecorderGateway implements SleepAudioRecorderGateway {
  bool permissionGranted = true;
  int permissionRequests = 0;
  int disposeCalls = 0;

  @override
  Future<bool> hasPermission() async {
    permissionRequests++;
    return permissionGranted;
  }

  @override
  Future<void> start(String absoluteFilePath) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

/// 定时器工厂桩：测试内不等待真实轮转定时器
Timer _noOpScheduleTimer(Duration duration, Future<void> Function() onTick) {
  return _NoOpTimer();
}

class _NoOpTimer implements Timer {
  @override
  void cancel() {}

  @override
  bool get isActive => false;

  @override
  int get tick => 0;
}
