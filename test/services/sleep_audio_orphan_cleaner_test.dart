import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_directory_store.dart';
import 'package:imh/services/sleep_audio/sleep_audio_orphan_cleaner.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 睡眠录音孤儿音频目录清理单元测试。
///
/// seam 为清理器公开方法 + 注入接口（目录操作 / 根目录解析 / repository）：
/// 断言删除调用的目标路径与返回值；数据库行走真 SQLite，
/// 目录列举/删除走 fake 文件系统，不直接依赖 dart:io。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享 imh.db 时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-sleep-orphan-cleaner.db';
  });

  final repository = SleepRecordRepository();
  final db = DatabaseHelper.instance;

  /// fake 文件系统中的固定根目录
  const rootPath = '/data/app/files';

  late _FakeDirectoryStore directories;
  late SleepAudioOrphanCleaner cleaner;

  setUp(() {
    directories = _FakeDirectoryStore();
    cleaner = SleepAudioOrphanCleaner(
      resolveRoot: () async => rootPath,
      repository: repository,
      directories: directories,
    );
  });

  tearDown(() async {
    final d = await db.db;
    await d.delete('sleep_segment');
    await d.delete('sleep_record');
  });

  /// 造一条引用指定音频目录的夜间记录
  Future<SleepRecord> seedRecord({required String audioDir}) {
    final startedAt = DateTime(2026, 12, 23, 23);
    return repository.create(
      SleepRecord(
        date: '2026-12-23',
        startedAt: startedAt.millisecondsSinceEpoch,
        audioDir: audioDir,
        createdAt: startedAt.millisecondsSinceEpoch,
        updatedAt: startedAt.millisecondsSinceEpoch,
      ),
    );
  }

  group('cleanOrphanDirectories 孤儿目录清理', () {
    test('无行引用的会话目录被递归删除并计入返回值', () async {
      directories.addDirectory('$rootPath/sleep_audio', '20261223_2300');

      final deleted = await cleaner.cleanOrphanDirectories();

      expect(deleted, 1);
      expect(directories.deletedPaths, ['$rootPath/sleep_audio/20261223_2300']);
    });

    test('有行引用的目录保留（已完成与录音中的记录都算引用）', () async {
      await seedRecord(audioDir: 'sleep_audio/20261222_2300');
      final ongoing = await seedRecord(audioDir: 'sleep_audio/20261223_2300');
      // 录音中的记录：ended_at 仍为 null
      expect(ongoing.endedAt, isNull);
      directories
        ..addDirectory('$rootPath/sleep_audio', '20261222_2300')
        ..addDirectory('$rootPath/sleep_audio', '20261223_2300');

      final deleted = await cleaner.cleanOrphanDirectories();

      expect(deleted, 0);
      expect(directories.deletedPaths, isEmpty);
    });

    test('孤儿与被引用目录并存时只删孤儿', () async {
      await seedRecord(audioDir: 'sleep_audio/20261223_2300');
      directories
        ..addDirectory('$rootPath/sleep_audio', '20261223_2300')
        ..addDirectory('$rootPath/sleep_audio', '20261201_2200')
        ..addDirectory('$rootPath/sleep_audio', '20261202_2200');

      final deleted = await cleaner.cleanOrphanDirectories();

      expect(deleted, 2);
      expect(directories.deletedPaths, [
        '$rootPath/sleep_audio/20261201_2200',
        '$rootPath/sleep_audio/20261202_2200',
      ]);
    });

    test('DB 有行但目录缺失（数据不一致）时不做投机修复', () async {
      await seedRecord(audioDir: 'sleep_audio/20261223_2300');
      // 磁盘上没有任何会话目录

      final deleted = await cleaner.cleanOrphanDirectories();

      expect(deleted, 0);
      expect(directories.deletedPaths, isEmpty);
    });

    test('sleep_audio 根目录下没有会话目录时返回 0', () async {
      final deleted = await cleaner.cleanOrphanDirectories();

      expect(deleted, 0);
      expect(directories.deletedPaths, isEmpty);
    });

    test('根目录路径以 / 结尾时同样能定位音频根目录', () async {
      final trailingSlashCleaner = SleepAudioOrphanCleaner(
        resolveRoot: () async => '$rootPath/',
        repository: repository,
        directories: directories,
      );
      directories.addDirectory('$rootPath/sleep_audio', '20261223_2300');

      final deleted = await trailingSlashCleaner.cleanOrphanDirectories();

      expect(deleted, 1);
      expect(directories.deletedPaths, ['$rootPath/sleep_audio/20261223_2300']);
    });
  });

  group('IoSleepAudioDirectoryStore 真实文件系统实现', () {
    late Directory tempRoot;
    late IoSleepAudioDirectoryStore store;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp(
        'imh-sleep-directory-store-test',
      );
      store = IoSleepAudioDirectoryStore();
    });

    tearDown(() async {
      await tempRoot.delete(recursive: true);
    });

    test('listDirectories 返回子目录名并忽略文件', () async {
      Directory('${tempRoot.path}/20261223_2300').createSync();
      Directory('${tempRoot.path}/20261224_2300').createSync();
      File('${tempRoot.path}/seg_000.m4a').writeAsBytesSync([1]);

      final names = await store.listDirectories(tempRoot.path);

      expect(names, containsAll(['20261223_2300', '20261224_2300']));
      expect(names, isNot(contains('seg_000.m4a')));
    });

    test('listDirectories 目录不存在时返回空列表', () async {
      final names = await store.listDirectories('${tempRoot.path}/missing');

      expect(names, isEmpty);
    });

    test('deleteDirectory 递归删除整个目录及其内容', () async {
      final sessionDir = Directory('${tempRoot.path}/20261223_2300')
        ..createSync();
      File(
        '${sessionDir.path}/seg_000.m4a',
      ).writeAsBytesSync(List.filled(8, 1));
      File(
        '${sessionDir.path}/seg_001.m4a',
      ).writeAsBytesSync(List.filled(8, 2));

      await store.deleteDirectory(sessionDir.path);

      expect(sessionDir.existsSync(), isFalse);
    });

    test('deleteDirectory 目录不存在时不做任何事', () async {
      await store.deleteDirectory('${tempRoot.path}/missing');

      expect(Directory('${tempRoot.path}/missing').existsSync(), isFalse);
    });
  });
}

/// fake 文件系统：内存维护「父目录 → 子目录名」映射并记录删除调用
class _FakeDirectoryStore implements SleepAudioDirectoryStore {
  final Map<String, Set<String>> _children = {};
  final List<String> deletedPaths = [];

  void addDirectory(String parentPath, String name) {
    (_children[parentPath] ??= {}).add(name);
  }

  @override
  Future<List<String>> listDirectories(String path) async {
    return List<String>.of(_children[path] ?? const {});
  }

  @override
  Future<void> deleteDirectory(String path) async {
    deletedPaths.add(path);
    _children.remove(path);
    _children.updateAll((parent, names) {
      names.removeWhere((name) => '$parent/$name' == path);
      return names;
    });
  }
}
