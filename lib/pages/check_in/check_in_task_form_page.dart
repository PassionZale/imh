import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:imh/database/models/check_in_task.dart';
import 'package:imh/repositories/check_in_task_repository.dart';
import 'package:imh/services/notification_service.dart';
import 'package:imh/theme/app_theme.dart';

class CheckInTaskFormPage extends StatefulWidget {
  final CheckInTask? task;

  const CheckInTaskFormPage({super.key, this.task});

  @override
  State<CheckInTaskFormPage> createState() => _CheckInTaskFormPageState();
}

class _CheckInTaskFormPageState extends State<CheckInTaskFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _frequencyController = TextEditingController();
  final _makeupDaysController = TextEditingController();
  final _opensAtController = TextEditingController();
  bool _isEnabled = true;
  bool _isSubmitting = false;
  String? _opensAt;
  final _repository = CheckInTaskRepository();

  bool get _isEditing => widget.task != null;

  @override
  void initState() {
    super.initState();
    if (widget.task != null) {
      _titleController.text = widget.task!.title;
      _descriptionController.text = widget.task!.description ?? '';
      _frequencyController.text = widget.task!.frequency.toString();
      _makeupDaysController.text = widget.task!.makeupDays.toString();
      _isEnabled = widget.task!.isEnabled;
      _opensAt = widget.task!.opensAt;
      if (_opensAt != null) {
        _opensAtController.text = '每天 $_opensAt 后可打卡';
      }
    } else {
      _frequencyController.text = '1';
      _makeupDaysController.text = '3';
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _frequencyController.dispose();
    _makeupDaysController.dispose();
    _opensAtController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_isSubmitting) return;

    setState(() => _isSubmitting = true);

    if (_isEditing) {
      final updated = widget.task!.copyWith(
        title: _titleController.text,
        description: _descriptionController.text.isEmpty
            ? null
            : _descriptionController.text,
        clearDescription: _descriptionController.text.isEmpty,
        frequency: int.tryParse(_frequencyController.text) ?? 1,
        isEnabled: _isEnabled,
        opensAt: _opensAt,
        makeupDays: int.tryParse(_makeupDaysController.text) ?? 3,
      );
      await _repository.update(updated);
    } else {
      final task = CheckInTask(
        title: _titleController.text,
        description: _descriptionController.text.isEmpty
            ? null
            : _descriptionController.text,
        frequency: int.tryParse(_frequencyController.text) ?? 1,
        isEnabled: _isEnabled,
        opensAt: _opensAt,
        makeupDays: int.tryParse(_makeupDaysController.text) ?? 3,
      );
      await _repository.create(task);
    }

    if (mounted) {
      // 任务创建/编辑成功后更新常驻通知
      NotificationService.instance.pushCurrentStatus();
      Navigator.of(context).pop(true);
    }
  }

  void _showTimePicker() {
    final parts = _opensAt?.split(':');
    int initialHour = parts != null ? int.parse(parts[0]) : 8;
    int initialMinute = parts != null ? int.parse(parts[1]) : 0;
    FixedExtentScrollController hourController = FixedExtentScrollController(
      initialItem: initialHour,
    );
    FixedExtentScrollController minuteController = FixedExtentScrollController(
      initialItem: initialMinute,
    );

    showModalBottomSheet(
      context: context,
      builder: (context) {
        return Container(
          height: 280,
          color: Theme.of(context).colorScheme.surface,
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppTheme.spacing.lg,
                  vertical: AppTheme.spacing.md,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    Text(
                      '选择开放时间',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    TextButton(
                      onPressed: () {
                        final time =
                            '${initialHour.toString().padLeft(2, '0')}:${initialMinute.toString().padLeft(2, '0')}';
                        setState(() {
                          _opensAt = time;
                          _opensAtController.text = '每天 $time 后可打卡';
                        });
                        Navigator.pop(context);
                      },
                      child: const Text('确定'),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: CupertinoPicker(
                        scrollController: hourController,
                        itemExtent: 40,
                        onSelectedItemChanged: (index) => initialHour = index,
                        children: List.generate(
                          24,
                          (i) => Center(
                            child: Text(
                              i.toString().padLeft(2, '0'),
                              style: const TextStyle(fontSize: 22),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Text(':', style: TextStyle(fontSize: 22)),
                    Expanded(
                      child: CupertinoPicker(
                        scrollController: minuteController,
                        itemExtent: 40,
                        onSelectedItemChanged: (index) => initialMinute = index,
                        children: List.generate(
                          60,
                          (i) => Center(
                            child: Text(
                              i.toString().padLeft(2, '0'),
                              style: const TextStyle(fontSize: 22),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(_isEditing ? '编辑打卡任务' : '新建打卡任务')),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(AppTheme.spacing.lg),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              TextFormField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: '任务名称',
                  hintText: '请输入任务名称',
                  prefixIcon: Icon(Icons.title),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return '请输入任务名称';
                  }
                  return null;
                },
              ),
              SizedBox(height: AppTheme.spacing.md),
              TextFormField(
                controller: _descriptionController,
                decoration: const InputDecoration(
                  labelText: '任务描述',
                  hintText: '选填，简要描述任务',
                  prefixIcon: Icon(Icons.description_outlined),
                ),
                maxLines: null,
                textInputAction: TextInputAction.done,
              ),
              SizedBox(height: AppTheme.spacing.md),
              TextFormField(
                controller: _frequencyController,
                decoration: const InputDecoration(
                  labelText: '频率',
                  hintText: '请输入频率',
                  prefixIcon: Icon(Icons.repeat),
                ),
                keyboardType: TextInputType.number,
                enabled: !_isEditing,
              ),
              SizedBox(height: AppTheme.spacing.md),
              TextFormField(
                controller: _makeupDaysController,
                decoration: const InputDecoration(
                  labelText: '补卡天数',
                  hintText: '允许补卡的天数窗口',
                  prefixIcon: Icon(Icons.history),
                ),
                keyboardType: TextInputType.number,
                validator: (value) {
                  final v = int.tryParse(value ?? '');
                  if (v != null && v < 0) {
                    return '补卡天数不能为负数';
                  }
                  return null;
                },
              ),
              SizedBox(height: AppTheme.spacing.md),
              TextFormField(
                controller: _opensAtController,
                readOnly: true,
                showCursor: false,
                decoration: InputDecoration(
                  labelText: '每日开放时间',
                  hintText: '全天可打卡',
                  prefixIcon: const Icon(Icons.access_time),
                  suffixIcon: _opensAt != null
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            setState(() {
                              _opensAt = null;
                              _opensAtController.clear();
                            });
                          },
                        )
                      : null,
                ),
                onTap: () => _showTimePicker(),
              ),
              SizedBox(height: AppTheme.spacing.md),
              SwitchListTile(
                title: const Text('启用'),
                value: _isEnabled,
                onChanged: (value) => setState(() => _isEnabled = value),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius.md),
                  side: BorderSide(color: colorScheme.outline),
                ),
              ),
              SizedBox(height: AppTheme.spacing.xl),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _save,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radius.md),
                    ),
                  ),
                  child: _isSubmitting
                      ? SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colorScheme.onPrimary,
                          ),
                        )
                      : Text(
                          _isEditing ? '保存' : '创建',
                          style: textTheme.titleLarge?.copyWith(
                            color: colorScheme.onPrimary,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
