import 'dart:async';

import 'package:flutter/material.dart';
import 'package:imh/components/empty/empty.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/database/models/sleep_segment.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_manager.dart';
import 'package:imh/services/sleep_audio/sleep_segment_player.dart';
import 'package:imh/theme/app_theme.dart';

/// 睡眠录音详情页：单夜汇总 + 分段列表，支持逐段回放与删除。
///
/// 从记录列表页点某夜卡片进入；录音中的那一夜也可进入查看分段，
/// 但不提供任何删除入口（防误删进行中的会话）。
/// 回放经 [SleepSegmentPlayer]（页面持有，退出即释放），
/// 删除经 [SleepAudioManager]（先删文件再删行，均有确认对话框）。
class SleepRecordDetailPage extends StatefulWidget {
  final int recordId;

  const SleepRecordDetailPage({super.key, required this.recordId});

  @override
  State<SleepRecordDetailPage> createState() => _SleepRecordDetailPageState();
}

class _SleepRecordDetailPageState extends State<SleepRecordDetailPage> {
  final _repository = SleepRecordRepository();
  final _manager = SleepAudioManager();
  final _player = SleepSegmentPlayer();

  bool _loading = true;
  SleepRecord? _record;
  List<SleepSegment> _segments = [];
  Timer? _elapsedTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _player.addListener(_onPlayerStateChanged);
  }

  @override
  void dispose() {
    _player.removeListener(_onPlayerStateChanged);
    _player.dispose();
    _elapsedTimer?.cancel();
    super.dispose();
  }

  void _onPlayerStateChanged() {
    if (mounted) setState(() {});
  }

  /// 加载夜间记录与分段；删除分段后聚合变化也走这里刷新
  Future<void> _load() async {
    final records = await _repository.getAll();
    SleepRecord? record;
    for (final candidate in records) {
      if (candidate.id == widget.recordId) {
        record = candidate;
        break;
      }
    }

    if (record != null) {
      final segments = await _repository.getSegments(record.id!);
      if (mounted) {
        setState(() {
          _record = record;
          _segments = segments;
          _loading = false;
        });
      }
    } else if (mounted) {
      setState(() {
        _record = null;
        _segments = [];
        _loading = false;
      });
    }
    _syncElapsedTimer();
  }

  /// 录音中的那一夜：每秒刷新已录时长显示
  void _syncElapsedTimer() {
    final live = _record != null && _record!.endedAt == null;
    if (live) {
      _elapsedTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
    }
  }

  Future<void> _togglePlayback(SleepSegment segment) async {
    try {
      await _player.toggle(segment);
    } catch (_) {
      _showSnackBar('播放失败，音频文件可能已被清理');
    }
  }

  Future<void> _deleteSegment(SleepSegment segment) async {
    final record = _record;
    if (record == null || segment.id == null) return;

    final confirmed = await _confirmDelete(
      title: '删除该段录音？',
      content:
          '第 ${segment.seq + 1} 段录音及其音频文件'
          '（约 ${_formatBytes(segment.fileSizeBytes ?? 0)}）将被删除，'
          '删除后不可恢复。',
    );
    if (confirmed != true || !mounted) return;

    // 正在播放该段时先停止，避免继续播放已删除的文件
    await _player.stop();
    try {
      await _manager.deleteSegment(record: record, segment: segment);
      await _load();
      _showSnackBar('已删除该段录音');
    } catch (_) {
      _showSnackBar('删除失败，请重试');
    }
  }

  Future<void> _deleteRecord() async {
    final record = _record;
    if (record == null) return;

    final confirmed = await _confirmDelete(
      title: '删除整夜录音？',
      content:
          '${_formatSleepDate(record.date)} 的全部 ${record.segmentCount} 段录音'
          '（约 ${_formatBytes(record.totalSizeBytes)}）及音频文件将被删除，'
          '删除后不可恢复。',
    );
    if (confirmed != true || !mounted) return;

    await _player.stop();
    try {
      await _manager.deleteRecord(record: record);
      if (!mounted) return;
      _showSnackBar('已删除该夜录音');
      Navigator.of(context).pop();
    } catch (_) {
      _showSnackBar('删除失败，请重试');
    }
  }

  /// 删除确认对话框，返回用户是否确认
  Future<bool> _confirmDelete({
    required String title,
    required String content,
  }) async {
    if (!mounted) return false;
    final colorScheme = Theme.of(context).colorScheme;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(Icons.delete_outline, color: colorScheme.error),
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: colorScheme.error,
              foregroundColor: colorScheme.onError,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final record = _record;
    if (record == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('睡眠录音')),
        body: const SizedBox(
          height: 300,
          child: EmptyWidget(icon: Icons.info_outline, message: '录音记录不存在'),
        ),
      );
    }

    final live = record.endedAt == null;

    return Scaffold(
      appBar: AppBar(
        title: Text(_formatSleepDate(record.date)),
        actions: [
          if (!live)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: '删除整夜录音',
              onPressed: _deleteRecord,
            ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.all(AppTheme.spacing.md),
        children: [
          _SummaryCard(record: record, live: live),
          SizedBox(height: AppTheme.spacing.lg),
          if (_segments.isEmpty)
            const SizedBox(
              height: 240,
              child: EmptyWidget(
                icon: Icons.graphic_eq_rounded,
                message: '该夜没有分段录音',
              ),
            )
          else ...[
            Padding(
              padding: EdgeInsets.only(
                left: AppTheme.spacing.xs,
                bottom: AppTheme.spacing.sm,
              ),
              child: Text(
                '分段录音 · ${_segments.length} 段',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            ..._segments.map(
              (segment) => Padding(
                padding: EdgeInsets.only(bottom: AppTheme.spacing.sm),
                child: _SegmentTile(
                  segment: segment,
                  deletable: !live,
                  active: _player.isSegmentActive(segment.id ?? -1),
                  playing: _player.isPlaying,
                  onToggle: () => _togglePlayback(segment),
                  onDelete: () => _deleteSegment(segment),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 单夜汇总卡片：状态徽章 + 时长/大小/段数统计。
/// 录音中的那一夜时长用当前时间实时推算。
class _SummaryCard extends StatelessWidget {
  final SleepRecord record;
  final bool live;

  const _SummaryCard({required this.record, required this.live});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final durationText = live
        ? formatElapsed(record.startedAt, DateTime.now())
        : formatDurationSeconds(record.durationSeconds ?? 0);

    return Container(
      padding: EdgeInsets.all(AppTheme.spacing.md),
      decoration: AppTheme.cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _formatSleepDate(record.date),
                  style: textTheme.titleMedium,
                ),
              ),
              _StatusBadge(live: live),
            ],
          ),
          SizedBox(height: AppTheme.spacing.md),
          Divider(height: 1, color: colorScheme.outline),
          SizedBox(height: AppTheme.spacing.md),
          Row(
            children: [
              _StatCell(
                label: live ? '已录时长' : '时长',
                value: durationText,
                tabular: live,
              ),
              _StatCell(
                label: '大小',
                value: _formatBytes(record.totalSizeBytes),
              ),
              _StatCell(label: '分段', value: '${record.segmentCount} 段'),
            ],
          ),
        ],
      ),
    );
  }
}

/// 分段状态徽章：录音中（主色高亮） / 已完成（弱化样式）
class _StatusBadge extends StatelessWidget {
  final bool live;

  const _StatusBadge({required this.live});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: live ? colorScheme.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        border: live ? null : Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            margin: const EdgeInsets.only(right: 5),
            decoration: BoxDecoration(
              color: live
                  ? colorScheme.onPrimary
                  : colorScheme.onSurfaceVariant,
              shape: BoxShape.circle,
            ),
          ),
          Text(
            live ? '录音中' : '已完成',
            style: textTheme.labelSmall?.copyWith(
              color: live
                  ? colorScheme.onPrimary
                  : colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 统计单元：标签（弱化）+ 数值，等宽占位避免跳动
class _StatCell extends StatelessWidget {
  final String label;
  final String value;
  final bool tabular;

  const _StatCell({
    required this.label,
    required this.value,
    this.tabular = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          SizedBox(height: AppTheme.spacing.xs),
          Text(
            value,
            style: textTheme.bodyLarge?.copyWith(
              fontFeatures: tabular
                  ? const [FontFeature.tabularFigures()]
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// 分段行：段序号 + 时长/大小 + 播放/暂停，点击整行切换播放；
/// 播放中的分段以主色描边与浅色底高亮。删除入口仅在整夜已完成时提供。
class _SegmentTile extends StatelessWidget {
  final SleepSegment segment;
  final bool deletable;
  final bool active;
  final bool playing;
  final Future<void> Function() onToggle;
  final Future<void> Function() onDelete;

  const _SegmentTile({
    required this.segment,
    required this.deletable,
    required this.active,
    required this.playing,
    required this.onToggle,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final seqNumber = segment.seq + 1;

    return Container(
      decoration: active
          ? BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(AppTheme.radius.md),
              border: Border.all(color: colorScheme.primary, width: 1.2),
            )
          : AppTheme.cardDecoration(context),
      child: InkWell(
        onTap: onToggle,
        borderRadius: BorderRadius.circular(AppTheme.radius.md),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: AppTheme.spacing.md,
            vertical: AppTheme.spacing.sm,
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active
                      ? colorScheme.primary
                      : colorScheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$seqNumber',
                  style: textTheme.labelLarge?.copyWith(
                    color: active
                        ? colorScheme.onPrimary
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              SizedBox(width: AppTheme.spacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('第 $seqNumber 段', style: textTheme.titleSmall),
                    SizedBox(height: 2),
                    Text(
                      '${formatSegmentClock(segment.durationSeconds)} · '
                      '${_formatBytes(segment.fileSizeBytes ?? 0)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onToggle,
                tooltip: playing && active ? '暂停' : '播放',
                icon: Icon(
                  active && playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
                color: active
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
              if (deletable)
                IconButton(
                  onPressed: onDelete,
                  tooltip: '删除该段',
                  icon: const Icon(Icons.delete_outline, size: 22),
                  color: colorScheme.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 已录时长：录音起始时间与当前时间的差值，格式 H:MM:SS
String formatElapsed(int startedAtMs, DateTime now) {
  final elapsed = now.difference(
    DateTime.fromMillisecondsSinceEpoch(startedAtMs),
  );
  if (elapsed.isNegative) return '0:00:00';
  String two(int value) => value.toString().padLeft(2, '0');
  return '${elapsed.inHours}:${two(elapsed.inMinutes % 60)}:'
      '${two(elapsed.inSeconds % 60)}';
}

/// 已完成会话的总时长：X 小时 Y 分（不足一小时只显示分钟）
String formatDurationSeconds(int seconds) {
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  if (hours == 0) return '$minutes 分钟';
  if (minutes == 0) return '$hours 小时';
  return '$hours 小时 $minutes 分';
}

/// 分段时长：m:ss（满一小时 h:mm:ss），缺失时显示 —
String formatSegmentClock(int? seconds) {
  if (seconds == null) return '—';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${two(minutes)}:${two(secs)}'
      : '$minutes:${two(secs)}';
}

/// 音频大小：大于 1 MB 显示 MB（一位小数），否则显示 KB
String _formatBytes(int bytes) {
  final megaBytes = bytes / (1024 * 1024);
  if (megaBytes >= 1) return '${megaBytes.toStringAsFixed(1)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

/// 就寝日期展示：M月d日 周X（解析失败时回退为原始日期串）
String _formatSleepDate(String date) {
  final parsed = DateTime.tryParse(date);
  if (parsed == null) return date;
  const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return '${parsed.month}月${parsed.day}日 ${weekdays[parsed.weekday - 1]}';
}
