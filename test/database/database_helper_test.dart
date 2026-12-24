import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:imh/database/database_helper.dart';

/// 用本地真 SQLite 验证 DatabaseHelper 的版本迁移：
/// 先手工构造一个 v5 旧库并写入老数据，再经 DatabaseHelper 正常打开触发升级，
/// 断言新增的睡眠录音两表可用、且老数据无损。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-migration.db';
  });

  tearDown(() async {
    final db = await DatabaseHelper.instance.db;
    await db.delete('sleep_segment');
    await db.delete('sleep_record');
  });

  test('v5 旧库升级：新增睡眠录音两表，老数据无损', () async {
    final path = p.join(await getDatabasesPath(), DatabaseHelper.databaseName!);
    await databaseFactory.deleteDatabase(path);

    // 手工构造 v5 旧库（含升级前已存在的两张表），并写入老数据
    final old = await openDatabase(
      path,
      version: 5,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE check_in_tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            is_enabled INTEGER NOT NULL DEFAULT 1,
            frequency INTEGER NOT NULL DEFAULT 1,
            opens_at TEXT,
            description TEXT,
            makeup_days INTEGER NOT NULL DEFAULT 3,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE car_fuel_record (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            car_id INTEGER NOT NULL,
            liters REAL NOT NULL,
            unit_price REAL NOT NULL,
            total_cost REAL NOT NULL,
            mileage INTEGER NOT NULL,
            mileage_delta INTEGER,
            consumption REAL,
            cost_per_km REAL,
            date TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');
      },
    );
    await old.insert('check_in_tasks', {
      'title': '晨跑',
      'is_enabled': 1,
      'frequency': 2,
      'opens_at': '06:00',
      'description': '每天 5 公里',
      'makeup_days': 3,
      'created_at': 1000,
      'updated_at': 1000,
    });
    await old.insert('car_fuel_record', {
      'car_id': 1,
      'liters': 40.0,
      'unit_price': 7.5,
      'total_cost': 300.0,
      'mileage': 10000,
      'mileage_delta': null,
      'consumption': null,
      'cost_per_km': null,
      'date': '2026-01-01',
      'created_at': 1000,
    });
    await old.close();

    // 经 DatabaseHelper 正常打开，触发 5 → 6 升级
    final db = await DatabaseHelper.instance.db;

    // 老数据无损
    final tasks = await db.query('check_in_tasks');
    expect(tasks, hasLength(1));
    expect(tasks.first['title'], '晨跑');
    expect(tasks.first['description'], '每天 5 公里');

    final fuels = await db.query('car_fuel_record');
    expect(fuels, hasLength(1));
    expect(fuels.first['mileage'], 10000);

    // 新表已创建且可写入、可查询
    await db.insert('sleep_record', {
      'date': '2026-12-23',
      'started_at': 1000,
      'ended_at': null,
      'duration_seconds': null,
      'audio_dir': 'sleep_audio/20261223_2300',
      'segment_count': 0,
      'total_size_bytes': 0,
      'created_at': 1000,
      'updated_at': 1000,
    });
    await db.insert('sleep_segment', {
      'sleep_record_id': 1,
      'seq': 0,
      'file_path': 'sleep_audio/20261223_2300/seg_000.m4a',
      'file_size_bytes': 2048,
      'duration_seconds': 900,
      'started_at': 1000,
      'created_at': 1000,
    });

    final records = await db.query('sleep_record');
    expect(records, hasLength(1));
    expect(records.first['audio_dir'], 'sleep_audio/20261223_2300');

    final segments = await db.query('sleep_segment');
    expect(segments, hasLength(1));
    expect(segments.first['seq'], 0);
  });
}
