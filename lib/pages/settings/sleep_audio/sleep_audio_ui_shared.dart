import 'package:flutter/material.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/theme/app_theme.dart';

/// 睡眠录音列表页与详情页共享的展示组件与格式化函数，
/// 保证两页的记录卡片、状态徽章、统计行与时长/大小/日期展示规则一致。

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

/// 音频大小：大于 1 MB 显示 MB（一位小数），否则显示 KB
String formatBytes(int bytes) {
  final megaBytes = bytes / (1024 * 1024);
  if (megaBytes >= 1) return '${megaBytes.toStringAsFixed(1)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

/// 就寝日期展示：M月d日 周X（解析失败时回退为原始日期串）
String formatSleepDate(String date) {
  final parsed = DateTime.tryParse(date);
  if (parsed == null) return date;
  const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return '${parsed.month}月${parsed.day}日 ${weekdays[parsed.weekday - 1]}';
}

/// 单夜记录汇总卡片：就寝日期 + 状态徽章 + 时长/大小/段数统计行。
/// [live] 为 true 时是正在进行的录音，时长用当前时间实时推算；
/// record 本身未结束时同样按录音中展示（如残留的进行中会话）。
/// [onTap] 为空时卡片不可点击（详情页汇总卡），否则整卡可点（列表页入口）。
class SleepRecordSummaryCard extends StatelessWidget {
  final SleepRecord record;
  final bool live;
  final VoidCallback? onTap;

  const SleepRecordSummaryCard({
    super.key,
    required this.record,
    required this.live,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final ongoing = live || record.endedAt == null;

    final durationText = ongoing
        ? formatElapsed(record.startedAt, DateTime.now())
        : formatDurationSeconds(record.durationSeconds ?? 0);

    final card = Container(
      padding: EdgeInsets.all(AppTheme.spacing.md),
      decoration: AppTheme.cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  formatSleepDate(record.date),
                  style: textTheme.titleMedium,
                ),
              ),
              SleepStatusBadge(live: ongoing),
            ],
          ),
          SizedBox(height: AppTheme.spacing.md),
          Divider(height: 1, color: colorScheme.outline),
          SizedBox(height: AppTheme.spacing.md),
          Row(
            children: [
              SleepStatCell(
                label: ongoing ? '已录时长' : '时长',
                value: durationText,
                tabular: ongoing,
              ),
              SleepStatCell(
                label: '大小',
                value: formatBytes(record.totalSizeBytes),
              ),
              SleepStatCell(label: '分段', value: '${record.segmentCount} 段'),
            ],
          ),
        ],
      ),
    );

    if (onTap == null) return card;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radius.md),
      child: card,
    );
  }
}

/// 记录状态徽章：录音中（主色高亮） / 已完成（弱化样式）
class SleepStatusBadge extends StatelessWidget {
  final bool live;

  const SleepStatusBadge({super.key, required this.live});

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

/// 记录统计单元：标签（弱化）+ 数值，等宽占位避免跳动
class SleepStatCell extends StatelessWidget {
  final String label;
  final String value;
  final bool tabular;

  const SleepStatCell({
    super.key,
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
