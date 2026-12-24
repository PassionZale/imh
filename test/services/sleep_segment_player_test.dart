import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imh/database/models/sleep_segment.dart';
import 'package:imh/services/sleep_audio/sleep_audio_playback_gateway.dart';
import 'package:imh/services/sleep_audio/sleep_segment_player.dart';

/// 睡眠录音分段播放器单元测试。
///
/// 注入 fake playback gateway 与临时目录根解析，不打真实音频，
/// 只测状态编排（播放/暂停/恢复/切换/完成/停止）与文件路径解析。
void main() {
  late Directory tempRoot;
  late _FakePlaybackGateway gateway;
  late SleepSegmentPlayer player;
  bool playerDisposed = false;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp(
      'imh-sleep-segment-player-test',
    );
    gateway = _FakePlaybackGateway();
    player = SleepSegmentPlayer(
      gateway: gateway,
      resolveRoot: () async => tempRoot.path,
    );
    playerDisposed = false;
  });

  tearDown(() async {
    if (!playerDisposed) {
      player.dispose();
    }
    await tempRoot.delete(recursive: true);
  });

  SleepSegment segment({required int id, required String filePath}) {
    return SleepSegment(
      id: id,
      sleepRecordId: 100,
      seq: 0,
      filePath: filePath,
      fileSizeBytes: 1000,
      durationSeconds: 900,
      startedAt: 1766473200000,
      createdAt: 1766473200000,
    );
  }

  group('toggle 播放/暂停编排', () {
    test('首次播放：装载根目录拼接的绝对路径并开始播放', () async {
      await player.toggle(
        segment(id: 1, filePath: 'sleep_audio/20261223_2300/seg_000.m4a'),
      );

      expect(gateway.loadedPaths, [
        '${tempRoot.path}/sleep_audio/20261223_2300/seg_000.m4a',
      ]);
      expect(gateway.playCalls, 1);
      expect(player.activeSegmentId, 1);
      expect(player.isPlaying, isTrue);
      expect(player.isSegmentActive(1), isTrue);
    });

    test('播放中再次 toggle 同段：暂停但保留该段为当前段', () async {
      final seg = segment(
        id: 1,
        filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
      );

      await player.toggle(seg);
      await player.toggle(seg);

      expect(gateway.pauseCalls, 1);
      expect(gateway.playCalls, 1);
      expect(player.isPlaying, isFalse);
      expect(player.activeSegmentId, 1);
    });

    test('暂停后再次 toggle 同段：恢复播放且不重新装载', () async {
      final seg = segment(
        id: 1,
        filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
      );

      await player.toggle(seg);
      await player.toggle(seg);
      await player.toggle(seg);

      expect(gateway.loadedPaths, hasLength(1));
      expect(gateway.playCalls, 2);
      expect(player.isPlaying, isTrue);
      expect(player.activeSegmentId, 1);
    });

    test('播放中切换到另一段：暂停当前段并装载播放新段', () async {
      final segA = segment(
        id: 1,
        filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
      );
      final segB = segment(
        id: 2,
        filePath: 'sleep_audio/20261223_2300/seg_001.m4a',
      );

      await player.toggle(segA);
      await player.toggle(segB);

      expect(gateway.pauseCalls, 1);
      expect(gateway.loadedPaths, hasLength(2));
      expect(gateway.loadedPaths.last, endsWith('seg_001.m4a'));
      expect(gateway.playCalls, 2);
      expect(player.activeSegmentId, 2);
      expect(player.isPlaying, isTrue);
    });

    test('切段时装载失败：异常上抛，播放器回到空闲', () async {
      final segA = segment(
        id: 1,
        filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
      );
      final segB = segment(
        id: 2,
        filePath: 'sleep_audio/20261223_2300/seg_001.m4a',
      );

      await player.toggle(segA);
      gateway.failOnLoad = true;

      await expectLater(
        player.toggle(segB),
        throwsA(isA<FileSystemException>()),
      );

      expect(player.activeSegmentId, isNull);
      expect(player.isPlaying, isFalse);
    });
  });

  group('播放完成与停止', () {
    test('当前段播放完成：回到空闲并通知监听者', () async {
      var notifications = 0;
      player.addListener(() => notifications++);
      final seg = segment(
        id: 1,
        filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
      );

      await player.toggle(seg);
      notifications = 0;
      gateway.emitCompleted();
      await Future<void>.delayed(Duration.zero);

      expect(player.activeSegmentId, isNull);
      expect(player.isPlaying, isFalse);
      expect(notifications, greaterThanOrEqualTo(1));
    });

    test('stop：暂停并清空当前段', () async {
      final seg = segment(
        id: 1,
        filePath: 'sleep_audio/20261223_2300/seg_000.m4a',
      );

      await player.toggle(seg);
      await player.stop();

      expect(gateway.pauseCalls, 1);
      expect(player.activeSegmentId, isNull);
      expect(player.isPlaying, isFalse);
    });

    test('空闲时 stop：不触发暂停也不抛异常', () async {
      await player.stop();

      expect(gateway.pauseCalls, 0);
      expect(player.activeSegmentId, isNull);
    });
  });

  test('dispose：释放 gateway 资源', () {
    player.dispose();
    playerDisposed = true;

    expect(gateway.disposed, isTrue);
  });
}

/// 测试替身：记录调用与装载路径，可手动派发播放完成事件、模拟装载失败。
class _FakePlaybackGateway implements SleepAudioPlaybackGateway {
  final loadedPaths = <String>[];
  int playCalls = 0;
  int pauseCalls = 0;
  bool disposed = false;
  bool failOnLoad = false;

  final StreamController<void> _completions =
      StreamController<void>.broadcast();

  void emitCompleted() {
    _completions.add(null);
  }

  @override
  Future<Duration?> load(String absolutePath) async {
    if (failOnLoad) {
      throw FileSystemException('模拟装载失败', absolutePath);
    }
    loadedPaths.add(absolutePath);
    return const Duration(minutes: 15);
  }

  @override
  Future<void> play() async {
    playCalls++;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  Stream<void> get onCompleted => _completions.stream;

  @override
  Future<void> dispose() async {
    disposed = true;
    await _completions.close();
  }
}
