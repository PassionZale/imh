import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._internal();
  static Database? _db;

  /// 仅供测试覆盖数据库文件名，使各测试文件使用独立的数据库
  /// （默认 imh.db，生产代码不要设置此字段）
  @visibleForTesting
  static String? databaseName;

  DatabaseHelper._internal();

  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final databasesPath = await getDatabasesPath();
    final path = join(databasesPath, databaseName ?? 'imh.db');

    return await openDatabase(
      path,
      version: 6,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE check_in_tasks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,     -- 主键 ID
        title TEXT NOT NULL,                      -- 任务标题
        is_enabled INTEGER NOT NULL DEFAULT 1,    -- 是否启用（0=禁用，1=启用）
        frequency INTEGER NOT NULL DEFAULT 1,     -- 每日打卡次数
        opens_at TEXT,                            -- 每日打卡开放时间（HH:mm），null=全天可打卡
        description TEXT,                         -- 任务描述（可选）
        makeup_days INTEGER NOT NULL DEFAULT 3,   -- 补卡天数窗口
        created_at INTEGER NOT NULL,              -- 创建时间（毫秒时间戳）
        updated_at INTEGER NOT NULL               -- 更新时间（毫秒时间戳）
      )
    ''');

    await db.execute('''
      CREATE TABLE check_in_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,     -- 主键 ID
        task_id INTEGER NOT NULL,                 -- 关联的任务 ID
        date TEXT NOT NULL,                       -- 打卡日期（格式：YYYY-MM-DD）
        created_at INTEGER NOT NULL               -- 创建时间（毫秒时间戳）
      )
    ''');

    await db.execute('''
      CREATE TABLE car (
        id INTEGER PRIMARY KEY AUTOINCREMENT,     -- 主键 ID
        brand TEXT NOT NULL,                      -- 车辆品牌（如：比亚迪、特斯拉）
        model TEXT NOT NULL,                      -- 车辆型号（如：汉EV、Model 3）
        plate_number TEXT NOT NULL,               -- 车牌号
        color TEXT,                               -- 车辆颜色
        year INTEGER,                             -- 生产年份
        created_at INTEGER NOT NULL,              -- 创建时间（毫秒时间戳）
        updated_at INTEGER NOT NULL               -- 更新时间（毫秒时间戳）
      )
    ''');

    await db.execute('''
      CREATE TABLE car_fuel_record (
        id INTEGER PRIMARY KEY AUTOINCREMENT,     -- 主键 ID
        car_id INTEGER NOT NULL,                  -- 关联的车辆 ID
        liters REAL NOT NULL,                     -- 加油量（L）
        unit_price REAL NOT NULL,                 -- 支付单价（元/L）
        total_cost REAL NOT NULL,                 -- 支付总额（元）
        mileage INTEGER NOT NULL,                 -- 行驶里程（km）
        mileage_delta INTEGER,                    -- 增加里程（km），本次里程 - 上次里程
        consumption REAL,                         -- 最新油耗（L/100km）
        cost_per_km REAL,                         -- 每公里油费（元）
        date TEXT NOT NULL,                       -- 加油日期（格式：YYYY-MM-DD）
        created_at INTEGER NOT NULL               -- 创建时间（毫秒时间戳）
      )
    ''');

    await db.execute('''
      CREATE TABLE sleep_record (
        id INTEGER PRIMARY KEY AUTOINCREMENT,     -- 主键 ID
        date TEXT NOT NULL,                       -- 就寝日期（格式：YYYY-MM-DD），跨零点的录音整夜归属就寝那天
        started_at INTEGER NOT NULL,              -- 开始录音时间（毫秒时间戳）
        ended_at INTEGER,                         -- 结束录音时间（毫秒时间戳），null=录音中
        duration_seconds INTEGER,                 -- 总录音时长（秒），完成会话时按分段聚合
        audio_dir TEXT NOT NULL,                  -- 音频相对目录，读取时拼接根目录
        segment_count INTEGER NOT NULL DEFAULT 0, -- 分段数量
        total_size_bytes INTEGER NOT NULL DEFAULT 0, -- 音频总大小（字节）
        created_at INTEGER NOT NULL,              -- 创建时间（毫秒时间戳）
        updated_at INTEGER NOT NULL               -- 更新时间（毫秒时间戳）
      )
    ''');

    await db.execute('''
      CREATE TABLE sleep_segment (
        id INTEGER PRIMARY KEY AUTOINCREMENT,     -- 主键 ID
        sleep_record_id INTEGER NOT NULL,         -- 关联的睡眠录音记录 ID
        seq INTEGER NOT NULL,                     -- 分段序号（从 0 起）
        file_path TEXT NOT NULL,                  -- 音频文件相对路径，读取时拼接根目录
        file_size_bytes INTEGER,                  -- 文件大小（字节）
        duration_seconds INTEGER,                 -- 分段时长（秒）
        started_at INTEGER NOT NULL,              -- 分段开始录音时间（毫秒时间戳）
        created_at INTEGER NOT NULL               -- 创建时间（毫秒时间戳）
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE car DROP COLUMN mileage');
    }
    if (oldVersion < 3) {
      // 添加增量计算字段
      await db.execute(
        'ALTER TABLE car_fuel_record ADD COLUMN mileage_delta INTEGER',
      );
      await db.execute(
        'ALTER TABLE car_fuel_record ADD COLUMN consumption REAL',
      );
      await db.execute(
        'ALTER TABLE car_fuel_record ADD COLUMN cost_per_km REAL',
      );
    }
    if (oldVersion < 4) {
      await db.execute('ALTER TABLE check_in_tasks ADD COLUMN opens_at TEXT');
    }
    if (oldVersion < 5) {
      await db.execute(
        'ALTER TABLE check_in_tasks ADD COLUMN description TEXT',
      );
      await db.execute(
        'ALTER TABLE check_in_tasks ADD COLUMN makeup_days INTEGER NOT NULL DEFAULT 3',
      );
    }
    if (oldVersion < 6) {
      // 新增睡眠录音两表
      await db.execute('''
        CREATE TABLE sleep_record (
          id INTEGER PRIMARY KEY AUTOINCREMENT,     -- 主键 ID
          date TEXT NOT NULL,                       -- 就寝日期（格式：YYYY-MM-DD），跨零点的录音整夜归属就寝那天
          started_at INTEGER NOT NULL,              -- 开始录音时间（毫秒时间戳）
          ended_at INTEGER,                         -- 结束录音时间（毫秒时间戳），null=录音中
          duration_seconds INTEGER,                 -- 总录音时长（秒），完成会话时按分段聚合
          audio_dir TEXT NOT NULL,                  -- 音频相对目录，读取时拼接根目录
          segment_count INTEGER NOT NULL DEFAULT 0, -- 分段数量
          total_size_bytes INTEGER NOT NULL DEFAULT 0, -- 音频总大小（字节）
          created_at INTEGER NOT NULL,              -- 创建时间（毫秒时间戳）
          updated_at INTEGER NOT NULL               -- 更新时间（毫秒时间戳）
        )
      ''');
      await db.execute('''
        CREATE TABLE sleep_segment (
          id INTEGER PRIMARY KEY AUTOINCREMENT,     -- 主键 ID
          sleep_record_id INTEGER NOT NULL,         -- 关联的睡眠录音记录 ID
          seq INTEGER NOT NULL,                     -- 分段序号（从 0 起）
          file_path TEXT NOT NULL,                  -- 音频文件相对路径，读取时拼接根目录
          file_size_bytes INTEGER,                  -- 文件大小（字节）
          duration_seconds INTEGER,                 -- 分段时长（秒）
          started_at INTEGER NOT NULL,              -- 分段开始录音时间（毫秒时间戳）
          created_at INTEGER NOT NULL               -- 创建时间（毫秒时间戳）
        )
      ''');
    }
  }

  Future<void> close() async {
    final db = await this.db;
    await db.close();
  }
}
