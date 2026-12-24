import 'package:sqflite/sqflite.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/database/models/sleep_segment.dart';

/// 睡眠录音 repository：夜间记录（sleep_record）与分段（sleep_segment）的全部读写
class SleepRecordRepository {
  /// 创建一个睡眠录音会话（初始为录音中状态，聚合字段为初始值）
  Future<SleepRecord> create(SleepRecord record) async {
    final db = await DatabaseHelper.instance.db;

    final id = await db.insert('sleep_record', {
      'date': record.date,
      'started_at': record.startedAt,
      'ended_at': record.endedAt,
      'duration_seconds': record.durationSeconds,
      'audio_dir': record.audioDir,
      'segment_count': record.segmentCount,
      'total_size_bytes': record.totalSizeBytes,
      'created_at': record.createdAt,
      'updated_at': record.updatedAt,
    });

    return record.copyWith(id: id);
  }

  /// 追加一个分段到指定夜间记录，并同步更新该记录的分段数与总大小
  Future<SleepSegment> addSegment(SleepSegment segment) async {
    final db = await DatabaseHelper.instance.db;

    final id = await db.insert('sleep_segment', {
      'sleep_record_id': segment.sleepRecordId,
      'seq': segment.seq,
      'file_path': segment.filePath,
      'file_size_bytes': segment.fileSizeBytes,
      'duration_seconds': segment.durationSeconds,
      'started_at': segment.startedAt,
      'created_at': segment.createdAt,
    });

    await _syncAggregates(db, segment.sleepRecordId);

    return segment.copyWith(id: id);
  }

  /// 完成会话：写入结束时间，并按分段行聚合总时长、分段数与总大小。
  /// 记录不存在时返回 null。
  Future<SleepRecord?> finishSession(
    int recordId, {
    required int endedAt,
  }) async {
    final db = await DatabaseHelper.instance.db;

    final agg = await _aggregateSegments(db, recordId);
    final updatedRows = await db.update(
      'sleep_record',
      {
        'ended_at': endedAt,
        'duration_seconds': agg.totalDuration,
        'segment_count': agg.count,
        'total_size_bytes': agg.totalSize,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [recordId],
    );
    if (updatedRows == 0) return null;

    final rows = await db.query(
      'sleep_record',
      where: 'id = ?',
      whereArgs: [recordId],
      limit: 1,
    );
    return SleepRecord.fromMap(rows.first);
  }

  /// 按分段序号升序列出指定夜间记录的全部分段
  Future<List<SleepSegment>> getSegments(int recordId) async {
    final db = await DatabaseHelper.instance.db;
    final maps = await db.query(
      'sleep_segment',
      where: 'sleep_record_id = ?',
      whereArgs: [recordId],
      orderBy: 'seq ASC',
    );
    return maps.map((map) => SleepSegment.fromMap(map)).toList();
  }

  /// 删除单个分段，并同步缩小所属夜间记录的聚合（已完成会话的时长一并重算）。
  /// 分段不存在时不做任何事。
  Future<void> deleteSegment(int segmentId) async {
    final db = await DatabaseHelper.instance.db;

    final rows = await db.query(
      'sleep_segment',
      where: 'id = ?',
      whereArgs: [segmentId],
      limit: 1,
    );
    if (rows.isEmpty) return;

    final recordId = rows.first['sleep_record_id'] as int;
    await db.delete('sleep_segment', where: 'id = ?', whereArgs: [segmentId]);

    final agg = await _aggregateSegments(db, recordId);
    final records = await db.query(
      'sleep_record',
      where: 'id = ?',
      whereArgs: [recordId],
      limit: 1,
    );
    if (records.isEmpty) return;

    // 已完成的会话时长按剩余分段重算；录音中的会话时长保持 null
    final wasFinished = records.first['ended_at'] != null;
    await db.update(
      'sleep_record',
      {
        'segment_count': agg.count,
        'total_size_bytes': agg.totalSize,
        if (wasFinished) 'duration_seconds': agg.totalDuration,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [recordId],
    );
  }

  /// 按主键查单条夜间记录，不存在时返回 null
  Future<SleepRecord?> getById(int id) async {
    final db = await DatabaseHelper.instance.db;
    final maps = await db.query(
      'sleep_record',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return SleepRecord.fromMap(maps.first);
  }

  /// 按就寝日期倒序列出全部夜间记录（同一日期按开始时间倒序）
  Future<List<SleepRecord>> getAll() async {
    final db = await DatabaseHelper.instance.db;
    final maps = await db.query(
      'sleep_record',
      orderBy: 'date DESC, started_at DESC',
    );
    return maps.map((map) => SleepRecord.fromMap(map)).toList();
  }

  /// 删除整夜记录：该夜全部分段行级联删除后再删记录行。
  /// 记录不存在时不做任何事。
  Future<void> deleteRecord(int recordId) async {
    final db = await DatabaseHelper.instance.db;

    await db.delete(
      'sleep_segment',
      where: 'sleep_record_id = ?',
      whereArgs: [recordId],
    );
    await db.delete('sleep_record', where: 'id = ?', whereArgs: [recordId]);
  }

  /// 按分段行重新聚合分段数与总大小，写回夜间记录并刷新更新时间
  Future<void> _syncAggregates(Database db, int recordId) async {
    final agg = await _aggregateSegments(db, recordId);

    await db.update(
      'sleep_record',
      {
        'segment_count': agg.count,
        'total_size_bytes': agg.totalSize,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [recordId],
    );
  }

  /// 聚合指定夜间记录的分段行：分段数、总大小（字节）、总时长（秒）
  Future<({int count, int totalSize, int totalDuration})> _aggregateSegments(
    Database db,
    int recordId,
  ) async {
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt, '
      'COALESCE(SUM(file_size_bytes), 0) AS total_size, '
      'COALESCE(SUM(duration_seconds), 0) AS total_duration '
      'FROM sleep_segment WHERE sleep_record_id = ?',
      [recordId],
    );

    return (
      count: rows.first['cnt'] as int,
      totalSize: rows.first['total_size'] as int,
      totalDuration: rows.first['total_duration'] as int,
    );
  }
}
