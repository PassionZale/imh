/// 睡眠录音分段模型（每个音频分段文件一条）
class SleepSegment {
  /// 主键 ID
  final int? id;

  /// 关联的睡眠录音记录 ID
  final int sleepRecordId;

  /// 分段序号（从 0 起）
  final int seq;

  /// 音频文件相对路径，读取时拼接根目录
  final String filePath;

  /// 文件大小（字节）
  final int? fileSizeBytes;

  /// 分段时长（秒）
  final int? durationSeconds;

  /// 分段开始录音时间（毫秒时间戳）
  final int startedAt;

  /// 创建时间（毫秒时间戳）
  final int createdAt;

  SleepSegment({
    this.id,
    required this.sleepRecordId,
    required this.seq,
    required this.filePath,
    this.fileSizeBytes,
    this.durationSeconds,
    required this.startedAt,
    int? createdAt,
  }) : createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'sleep_record_id': sleepRecordId,
      'seq': seq,
      'file_path': filePath,
      'file_size_bytes': fileSizeBytes,
      'duration_seconds': durationSeconds,
      'started_at': startedAt,
      'created_at': createdAt,
    };
  }

  factory SleepSegment.fromMap(Map<String, Object?> map) {
    return SleepSegment(
      id: map['id'] as int?,
      sleepRecordId: map['sleep_record_id'] as int,
      seq: map['seq'] as int,
      filePath: map['file_path'] as String,
      fileSizeBytes: map['file_size_bytes'] as int?,
      durationSeconds: map['duration_seconds'] as int?,
      startedAt: map['started_at'] as int,
      createdAt: map['created_at'] as int,
    );
  }

  SleepSegment copyWith({
    int? id,
    int? sleepRecordId,
    int? seq,
    String? filePath,
    int? fileSizeBytes,
    int? durationSeconds,
    int? startedAt,
    int? createdAt,
  }) {
    return SleepSegment(
      id: id ?? this.id,
      sleepRecordId: sleepRecordId ?? this.sleepRecordId,
      seq: seq ?? this.seq,
      filePath: filePath ?? this.filePath,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      startedAt: startedAt ?? this.startedAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
