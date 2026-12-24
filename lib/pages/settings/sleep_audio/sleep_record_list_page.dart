import 'dart:async';

import 'package:flutter/material.dart';
import 'package:imh/components/empty/empty.dart';
import 'package:imh/database/models/sleep_record.dart';
import 'package:imh/pages/settings/sleep_audio/sleep_record_detail_page.dart';
import 'package:imh/repositories/sleep_record_repository.dart';
import 'package:imh/services/sleep_audio/sleep_audio_service.dart';
import 'package:imh/services/sleep_audio/sleep_recording_session_manager.dart';
import 'package:imh/theme/app_page_route.dart';
import 'package:imh/theme/app_theme.dart';

/// 睡眠录音记录列表页：设置页入口进入的第一站。
///
/// 顶部为录音控制卡片（空闲态「开始录音」/ 录音中态「已录时长 + 停止」），
/// 下方为按夜记录列表，区分「录音中」与「已完成」两种状态；
/// 无记录时展示空状态。录音写失败（磁盘写满等）被异常收尾时弹出明确提示。
class SleepRecordListPage extends StatefulWidget {
  const SleepRecordListPage({super.key});

  @override
  State<SleepRecordListPage> createState() => _SleepRecordListPageState();
}

class _SleepRecordListPageState extends State<SleepRecordListPage> {
  final _repository = SleepRecordRepository();
  List<SleepRecord> _records = [];
  bool _loading = true;
  bool _starting = false;
  Timer? _elapsedTimer;

  /// 停止操作进行中：此期间的异常收尾交给 [_stopRecording] 统一提示，
  /// 避免与「录音已保存」重复弹出
  bool _stopInFlight = false;
  SleepRecordingFailure? _stopFailure;

  @override
  void initState() {
    super.initState();
    _loadRecords();
    SleepAudioService.instance.addListener(_onRecordingStateChanged);
    if (SleepAudioService.instance.isRecording) {
      _startElapsedTimer();
    }
    // 启动收尾或轮转失败可能先于本页产生待提示的异常收尾状态
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showPendingWriteFailure();
    });
  }

  @override
  void dispose() {
    SleepAudioService.instance.removeListener(_onRecordingStateChanged);
    _elapsedTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadRecords() async {
    final records = await _repository.getAll();
    if (mounted) {
      setState(() {
        _records = records;
        _loading = false;
      });
    }
  }

  /// 进入某夜详情；返回列表时刷新（详情页可能删除过记录或分段）
  Future<void> _openDetail(SleepRecord record) async {
    await Navigator.of(context).push(
      AppPageRoute(builder: (_) => SleepRecordDetailPage(recordId: record.id!)),
    );
    await _loadRecords();
  }

  void _onRecordingStateChanged() {
    if (!mounted) return;
    _showPendingWriteFailure();
    // 启动收尾完成后记录可能已变化（如残留会话被收尾），刷新列表
    _loadRecords();
    setState(() {});
    if (SleepAudioService.instance.isRecording) {
      _startElapsedTimer();
    } else {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
    }
  }

  /// 处理并提示待展示的录音异常收尾（展示后即清除服务侧状态）
  void _showPendingWriteFailure() {
    final failure = SleepAudioService.instance.lastWriteFailure;
    if (failure == null) return;
    SleepAudioService.instance.consumeWriteFailure();
    if (_stopInFlight) {
      _stopFailure = failure;
      return;
    }
    _showSnackBar(_writeFailureMessage(failure));
    _loadRecords();
  }

  /// 异常收尾提示文案：区分「已保住部分内容」与「本次记录未能保存」
  String _writeFailureMessage(SleepRecordingFailure failure) {
    final record = failure.record;
    if (record == null) {
      return '录音写入失败，未能保存本次记录，将在下次启动时自动恢复';
    }
    return '存储写入异常，已停止录音并保存已录内容（${record.segmentCount} 段）';
  }

  /// 录音中每秒刷新已录时长显示
  void _startElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && SleepAudioService.instance.isRecording) {
        setState(() {});
      }
    });
  }

  /// 当前正在进行的录音记录（结束时由 [SleepAudioService] 通知刷新）
  SleepRecord? get _ongoingRecord {
    if (!SleepAudioService.instance.isRecording) return null;
    for (final record in _records) {
      if (record.endedAt == null) return record;
    }
    return null;
  }

  Future<void> _startRecording() async {
    if (_starting) return;
    // UI 层先行拦截：录音中不可再次开始（会话管理器内另有双重校验）
    if (SleepAudioService.instance.isRecording) {
      _showSnackBar('已在录音中');
      return;
    }
    setState(() => _starting = true);
    try {
      // 权限时序：先取得 RECORD_AUDIO 运行时授权，授权成功后才启动录音
      final granted = await SleepAudioService.instance.requestPermission();
      if (!granted) {
        _showPermissionDeniedDialog();
        return;
      }
      await SleepAudioService.instance.start();
      await _loadRecords();
    } on StateError {
      // 会话管理器双重校验兜底
      _showSnackBar('已在录音中');
    } catch (_) {
      _showSnackBar('开始录音失败，请重试');
    } finally {
      if (mounted) {
        setState(() => _starting = false);
      }
    }
  }

  Future<void> _stopRecording() async {
    _stopInFlight = true;
    _stopFailure = null;
    try {
      await SleepAudioService.instance.stop();
      await _loadRecords();
      // 收尾最后一段写失败（磁盘写满等）时，service 已把会话异常收尾，
      // 这里给出与正常保存区分的明确提示
      final failure = _stopFailure;
      if (failure != null) {
        _showSnackBar(_writeFailureMessage(failure));
      } else {
        _showSnackBar('录音已保存');
      }
    } on StateError {
      // 未在录音：以当前落库状态为准刷新
      await _loadRecords();
    } catch (_) {
      _showSnackBar('停止录音失败，请重试');
    } finally {
      _stopInFlight = false;
      _stopFailure = null;
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// 权限被拒后的明确提示：解释用途并支持授权后重试
  void _showPermissionDeniedDialog() {
    if (!mounted) return;
    final colorScheme = Theme.of(context).colorScheme;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(Icons.mic_off_outlined, color: colorScheme.error),
        title: const Text('需要麦克风权限'),
        content: const Text(
          '睡眠录音需要麦克风权限才能录制声音。若未弹出授权窗口，'
          '请到系统设置的 应用权限 中允许 IMH 使用麦克风，然后回来重试。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              _startRecording();
            },
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final ongoing = _ongoingRecord;

    return Scaffold(
      appBar: AppBar(title: const Text('睡眠录音')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.all(AppTheme.spacing.md),
              children: [
                ongoing != null
                    ? _RecordingControlCard(
                        record: ongoing,
                        onStop: _stopRecording,
                      )
                    : _IdleControlCard(
                        starting: _starting,
                        onStart: _startRecording,
                      ),
                SizedBox(height: AppTheme.spacing.lg),
                if (_records.isEmpty)
                  const SizedBox(
                    height: 300,
                    child: EmptyWidget(
                      icon: Icons.nightlight_round,
                      message: '暂无睡眠录音',
                    ),
                  )
                else ...[
                  Padding(
                    padding: EdgeInsets.only(
                      left: AppTheme.spacing.xs,
                      bottom: AppTheme.spacing.sm,
                    ),
                    child: Text(
                      '录音记录',
                      style: textTheme.labelLarge?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  ..._records.map(
                    (record) => Padding(
                      padding: EdgeInsets.only(bottom: AppTheme.spacing.sm),
                      child: _SleepRecordCard(
                        record: record,
                        live: record.id == ongoing?.id,
                        onTap: () => _openDetail(record),
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

/// 已录时长：录音起始时间与当前时间的差值，格式 H:MM:SS
String _formatElapsed(int startedAtMs, DateTime now) {
  final elapsed = now.difference(
    DateTime.fromMillisecondsSinceEpoch(startedAtMs),
  );
  if (elapsed.isNegative) return '0:00:00';
  String two(int value) => value.toString().padLeft(2, '0');
  return '${elapsed.inHours}:${two(elapsed.inMinutes % 60)}:'
      '${two(elapsed.inSeconds % 60)}';
}

/// 已完成会话的总时长：X 小时 Y 分（不足一小时只显示分钟）
String _formatDurationSeconds(int seconds) {
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  if (hours == 0) return '$minutes 分钟';
  if (minutes == 0) return '$hours 小时';
  return '$hours 小时 $minutes 分';
}

/// 音频总大小：大于 1 MB 显示 MB（一位小数），否则显示 KB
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

/// 录音控制卡片：空闲态。开始按钮 + 用途说明。
class _IdleControlCard extends StatelessWidget {
  final bool starting;
  final Future<void> Function() onStart;

  const _IdleControlCard({required this.starting, required this.onStart});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: EdgeInsets.all(AppTheme.spacing.lg),
      decoration: AppTheme.cardDecoration(context),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.nightlight_round,
              size: 32,
              color: colorScheme.onPrimaryContainer,
            ),
          ),
          SizedBox(height: AppTheme.spacing.md),
          Text('开始今晚的睡眠录音', style: textTheme.titleLarge),
          SizedBox(height: AppTheme.spacing.sm),
          Text(
            '录音按 15 分钟自动分段保存在本机\n首次开始需要授予麦克风权限',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          SizedBox(height: AppTheme.spacing.lg),
          FilledButton.icon(
            onPressed: starting ? null : onStart,
            icon: starting
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.onPrimary,
                    ),
                  )
                : const Icon(Icons.mic_outlined, size: 20),
            label: Text(starting ? '正在开启…' : '开始录音'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
          ),
        ],
      ),
    );
  }
}

/// 录音控制卡片：录音中态。脉冲呼吸点 + 每秒刷新的已录时长 + 停止按钮。
///
/// 时长刷新依赖页面级定时器触发重建，本组件自身无定时器。
class _RecordingControlCard extends StatelessWidget {
  final SleepRecord record;
  final Future<void> Function() onStop;

  const _RecordingControlCard({required this.record, required this.onStop});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: EdgeInsets.all(AppTheme.spacing.lg),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppTheme.radius.md),
        border: Border.all(color: colorScheme.primary, width: 1.5),
        boxShadow: AppTheme.shadowFocus(colorScheme.primary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _PulsingDot(color: colorScheme.primary),
              SizedBox(width: AppTheme.spacing.sm),
              Text('录音中', style: textTheme.titleLarge),
            ],
          ),
          SizedBox(height: AppTheme.spacing.md),
          Text(
            _formatElapsed(record.startedAt, DateTime.now()),
            style: textTheme.displayLarge?.copyWith(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          SizedBox(height: AppTheme.spacing.sm),
          Text(
            '按 15 分钟自动分段 · 录音期间请保持屏幕点亮',
            style: textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          SizedBox(height: AppTheme.spacing.lg),
          FilledButton.icon(
            onPressed: onStop,
            icon: const Icon(Icons.stop_rounded, size: 20),
            label: const Text('停止录音'),
            style: FilledButton.styleFrom(
              backgroundColor: colorScheme.error,
              foregroundColor: colorScheme.onError,
              minimumSize: const Size.fromHeight(48),
            ),
          ),
        ],
      ),
    );
  }
}

/// 录音中的呼吸指示点：透明度往复动画，指示录音正在进行
class _PulsingDot extends StatefulWidget {
  final Color color;

  const _PulsingDot({required this.color});

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  late final Animation<double> _opacity = Tween<double>(
    begin: 0.3,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      ),
    );
  }
}

/// 单夜记录卡片：就寝日期 + 状态徽章 + 时长/大小/段数统计行。
/// [live] 为 true 时是正在进行的录音，时长用当前时间实时推算。
/// 点击进入该夜详情页。
class _SleepRecordCard extends StatelessWidget {
  final SleepRecord record;
  final bool live;
  final VoidCallback? onTap;

  const _SleepRecordCard({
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
        ? _formatElapsed(record.startedAt, DateTime.now())
        : _formatDurationSeconds(record.durationSeconds ?? 0);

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
                  _formatSleepDate(record.date),
                  style: textTheme.titleMedium,
                ),
              ),
              _StatusBadge(ongoing: ongoing),
            ],
          ),
          SizedBox(height: AppTheme.spacing.md),
          Divider(height: 1, color: colorScheme.outline),
          SizedBox(height: AppTheme.spacing.md),
          Row(
            children: [
              _StatCell(
                label: ongoing ? '已录时长' : '时长',
                value: durationText,
                tabular: ongoing,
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

    if (onTap == null) return card;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radius.md),
      child: card,
    );
  }
}

/// 记录状态徽章：录音中（主色高亮） / 已完成（弱化样式）
class _StatusBadge extends StatelessWidget {
  final bool ongoing;

  const _StatusBadge({required this.ongoing});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: ongoing ? colorScheme.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        border: ongoing ? null : Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            margin: const EdgeInsets.only(right: 5),
            decoration: BoxDecoration(
              color: ongoing
                  ? colorScheme.onPrimary
                  : colorScheme.onSurfaceVariant,
              shape: BoxShape.circle,
            ),
          ),
          Text(
            ongoing ? '录音中' : '已完成',
            style: textTheme.labelSmall?.copyWith(
              color: ongoing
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
