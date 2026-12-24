/// 睡眠录音夜间记录模型（一夜一条）
class SleepRecord {
  /// 主键 ID
  final int? id;

  /// 就寝日期（格式：YYYY-MM-DD），跨零点的录音整夜归属就寝那天
  final String date;

  /// 开始录音时间（毫秒时间戳）
  final int startedAt;

  /// 结束录音时间（毫秒时间戳），null=录音中
  final int? endedAt;

  /// 总录音时长（秒），完成会话时按分段聚合
  final int? durationSeconds;

  /// 音频相对目录，读取时拼接根目录
  final String audioDir;

  /// 分段数量
  final int segmentCount;

  /// 音频总大小（字节）
  final int totalSizeBytes;

  /// 创建时间（毫秒时间戳）
  final int createdAt;

  /// 更新时间（毫秒时间戳）
  final int updatedAt;

  SleepRecord({
    this.id,
    required this.date,
    required this.startedAt,
    this.endedAt,
    this.durationSeconds,
    required this.audioDir,
    this.segmentCount = 0,
    this.totalSizeBytes = 0,
    int? createdAt,
    int? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
       updatedAt =
           updatedAt ?? createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'date': date,
      'started_at': startedAt,
      'ended_at': endedAt,
      'duration_seconds': durationSeconds,
      'audio_dir': audioDir,
      'segment_count': segmentCount,
      'total_size_bytes': totalSizeBytes,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  factory SleepRecord.fromMap(Map<String, Object?> map) {
    return SleepRecord(
      id: map['id'] as int?,
      date: map['date'] as String,
      startedAt: map['started_at'] as int,
      endedAt: map['ended_at'] as int?,
      durationSeconds: map['duration_seconds'] as int?,
      audioDir: map['audio_dir'] as String,
      segmentCount: (map['segment_count'] as num?)?.toInt() ?? 0,
      totalSizeBytes: (map['total_size_bytes'] as num?)?.toInt() ?? 0,
      createdAt: map['created_at'] as int,
      updatedAt: map['updated_at'] as int,
    );
  }

  SleepRecord copyWith({
    int? id,
    String? date,
    int? startedAt,
    int? endedAt,
    int? durationSeconds,
    String? audioDir,
    int? segmentCount,
    int? totalSizeBytes,
    int? createdAt,
    int? updatedAt,
  }) {
    return SleepRecord(
      id: id ?? this.id,
      date: date ?? this.date,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      audioDir: audioDir ?? this.audioDir,
      segmentCount: segmentCount ?? this.segmentCount,
      totalSizeBytes: totalSizeBytes ?? this.totalSizeBytes,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
