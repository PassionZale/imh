import 'package:flutter/material.dart';
import 'package:imh/theme/app_theme.dart';

/// 日期单元格的渲染状态
enum DayState {
  /// 已完成（打卡次数 >= frequency）
  completed,

  /// 可补卡（在补卡窗口内、过去日期、未完成）
  makeupEligible,

  /// 不可补卡/无状态
  unavailable,
}

class MonthCalendar extends StatelessWidget {
  final int year;
  final int month;
  final Map<String, int> dateCountMap;
  final int frequency;
  final int makeupDays;

  /// 可补卡日期的点击回调，参数为日期字符串 'YYYY-MM-DD'
  final void Function(String date)? onMakeupTap;

  const MonthCalendar({
    super.key,
    required this.year,
    required this.month,
    required this.dateCountMap,
    required this.frequency,
    this.makeupDays = 3,
    this.onMakeupTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: AppTheme.spacing.sm),
          child: Text(
            '$year年$month月',
            style: textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
        ),
        _buildWeekHeader(colorScheme, textTheme),
        SizedBox(height: AppTheme.spacing.sm),
        ..._buildWeekRows(context, colorScheme, textTheme),
      ],
    );
  }

  Widget _buildWeekHeader(ColorScheme colorScheme, TextTheme textTheme) {
    const labels = ['日', '一', '二', '三', '四', '五', '六'];
    return Row(
      children: labels.map((label) {
        return Expanded(
          child: Center(
            child: Text(
              label,
              style: textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  List<Widget> _buildWeekRows(
    BuildContext context,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    final firstDay = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final startWeekday = firstDay.weekday % 7; // Sunday = 0
    final rows = <Widget>[];
    final cells = <Widget>[];

    final today = DateTime.now();
    final todayStr = _formatDate(today);

    // Empty cells before first day
    for (int i = 0; i < startWeekday; i++) {
      cells.add(const Expanded(child: SizedBox.shrink()));
    }

    for (int day = 1; day <= daysInMonth; day++) {
      final dateStr = _formatDate(DateTime(year, month, day));
      final count = dateCountMap[dateStr] ?? 0;
      final isCompleted = count >= frequency;

      // 判断是否为过去日期（不包含今天）
      final cellDate = DateTime(year, month, day);
      final isPast = dateStr.compareTo(todayStr) < 0;

      // 判断是否在补卡窗口内
      final isWithinMakeupWindow = isPast &&
          today.difference(cellDate).inDays <= makeupDays;

      final dayState = isCompleted
          ? DayState.completed
          : (isWithinMakeupWindow ? DayState.makeupEligible : DayState.unavailable);

      cells.add(
        Expanded(
          child: _DayCell(
            day: day,
            dayState: dayState,
            isFuture: dateStr.compareTo(todayStr) > 0,
            onTap: dayState == DayState.makeupEligible
                ? () => onMakeupTap?.call(dateStr)
                : null,
            colorScheme: colorScheme,
            textTheme: textTheme,
          ),
        ),
      );

      if (cells.length == 7) {
        rows.add(SizedBox(height: AppTheme.spacing.sm));
        rows.add(Row(children: List.from(cells)));
        cells.clear();
      }
    }

    // Pad last row
    if (cells.isNotEmpty) {
      while (cells.length < 7) {
        cells.add(const Expanded(child: SizedBox.shrink()));
      }
      rows.add(SizedBox(height: AppTheme.spacing.sm));
      rows.add(Row(children: List.from(cells)));
    }

    return rows;
  }

  String _formatDate(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }
}

class _DayCell extends StatelessWidget {
  final int day;
  final DayState dayState;
  final bool isFuture;
  final VoidCallback? onTap;
  final ColorScheme colorScheme;
  final TextTheme textTheme;

  const _DayCell({
    required this.day,
    required this.dayState,
    required this.isFuture,
    this.onTap,
    required this.colorScheme,
    required this.textTheme,
  });

  @override
  Widget build(BuildContext context) {
    final bool isCompleted = dayState == DayState.completed;
    final bool isMakeupEligible = dayState == DayState.makeupEligible;

    Color? bgColor;
    Color textColor;

    if (isCompleted) {
      bgColor = colorScheme.primary;
      textColor = colorScheme.onPrimary;
    } else if (isMakeupEligible) {
      bgColor = colorScheme.primary.withValues(alpha: 0.2);
      textColor = colorScheme.onSurface;
    } else {
      bgColor = Colors.transparent;
      textColor = isFuture
          ? colorScheme.onSurface.withValues(alpha: 0.3)
          : colorScheme.onSurface;
    }

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: Container(
          width: AppTheme.spacing.xl,
          height: AppTheme.spacing.xl,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: bgColor,
          ),
          alignment: Alignment.center,
          child: Text(
            '$day',
            style: textTheme.labelLarge?.copyWith(
              fontWeight: isCompleted ? FontWeight.w600 : FontWeight.normal,
              color: textColor,
            ),
          ),
        ),
      ),
    );
  }
}
