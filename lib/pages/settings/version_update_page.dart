import 'package:flutter/material.dart';
import 'package:ota_update/ota_update.dart';
import 'package:imh/services/version_update_service.dart';
import 'package:imh/theme/app_theme.dart';

class VersionUpdatePage extends StatefulWidget {
  const VersionUpdatePage({super.key});

  @override
  State<VersionUpdatePage> createState() => _VersionUpdatePageState();
}

class _VersionUpdatePageState extends State<VersionUpdatePage> {
  bool _isDownloading = false;
  double _downloadProgress = 0.0;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    VersionUpdateService.instance.addListener(_onUpdateChanged);
  }

  @override
  void dispose() {
    VersionUpdateService.instance.removeListener(_onUpdateChanged);
    super.dispose();
  }

  void _onUpdateChanged() {
    setState(() {});
  }

  Future<void> _downloadAndInstall() async {
    final downloadUrl = VersionUpdateService.instance.downloadUrl;
    if (downloadUrl == null) {
      setState(() {
        _errorMessage = '无法获取下载地址';
      });
      return;
    }

    setState(() {
      _isDownloading = true;
      _errorMessage = null;
      _downloadProgress = 0.0;
    });

    try {
      OtaUpdate()
          .execute(downloadUrl, destinationFilename: 'imh-update.apk')
          .listen(
            (OtaEvent event) {
              setState(() {
                switch (event.status) {
                  case OtaStatus.DOWNLOADING:
                    _isDownloading = true;
                    if (event.value != null) {
                      final progress = double.tryParse(event.value!);
                      if (progress != null) {
                        _downloadProgress = progress / 100;
                      }
                    }
                    break;
                  case OtaStatus.INSTALLING:
                    _isDownloading = false;
                    _downloadProgress = 1.0;
                    break;
                  case OtaStatus.ALREADY_RUNNING_ERROR:
                    _isDownloading = false;
                    _errorMessage = '下载已在进行中';
                    break;
                  case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
                    _isDownloading = false;
                    _errorMessage = '缺少必要权限';
                    break;
                  case OtaStatus.INTERNAL_ERROR:
                    _isDownloading = false;
                    _errorMessage = '内部错误: ${event.value ?? '未知'}';
                    break;
                  case OtaStatus.DOWNLOAD_ERROR:
                    _isDownloading = false;
                    _errorMessage = '下载失败: ${event.value ?? '未知'}';
                    break;
                  case OtaStatus.CHECKSUM_ERROR:
                    _isDownloading = false;
                    _errorMessage = '文件校验失败';
                    break;
                  case OtaStatus.CANCELED:
                    _isDownloading = false;
                    _errorMessage = '下载已取消';
                    break;
                }
              });
            },
            onError: (e) {
              setState(() {
                _isDownloading = false;
                _errorMessage = '下载失败: $e';
              });
            },
          );
    } catch (e) {
      setState(() {
        _isDownloading = false;
        _errorMessage = '下载失败: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final service = VersionUpdateService.instance;

    return Scaffold(
      appBar: AppBar(title: const Text('版本更新')),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(AppTheme.spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 当前版本
            Text(
              '当前版本',
              style: textTheme.labelLarge?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            SizedBox(height: AppTheme.spacing.xs),
            Text(
              'v${service.currentVersion ?? '未知'}',
              style: textTheme.titleMedium,
            ),
            SizedBox(height: AppTheme.spacing.lg),

            // 最新版本
            Text(
              '最新版本',
              style: textTheme.labelLarge?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            SizedBox(height: AppTheme.spacing.xs),
            Text(
              service.latestVersion != null
                  ? 'v${service.latestVersion}'
                  : '检测中...',
              style: textTheme.titleMedium,
            ),
            SizedBox(height: AppTheme.spacing.lg),

            // 更新内容
            if (service.releaseNotes != null &&
                service.releaseNotes!.isNotEmpty) ...[
              Text(
                '更新内容',
                style: textTheme.labelLarge?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              SizedBox(height: AppTheme.spacing.sm),
              Container(
                padding: EdgeInsets.all(AppTheme.spacing.md),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(service.releaseNotes!, style: textTheme.bodyMedium),
              ),
              SizedBox(height: AppTheme.spacing.xl),
            ],

            // 状态信息
            if (!service.hasUpdate &&
                !service.isLoading &&
                service.latestVersion != null) ...[
              Container(
                padding: EdgeInsets.all(AppTheme.spacing.md),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      color: colorScheme.primary,
                    ),
                    SizedBox(width: AppTheme.spacing.sm),
                    Expanded(
                      child: Text(
                        '已是最新版本',
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: AppTheme.spacing.xl),
            ],

            // 下载进度
            if (_isDownloading) ...[
              Text(
                '下载中... ${(_downloadProgress * 100).toStringAsFixed(0)}%',
                style: textTheme.labelLarge?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              SizedBox(height: AppTheme.spacing.sm),
              LinearProgressIndicator(
                value: _downloadProgress,
                backgroundColor: colorScheme.surfaceContainerHighest,
              ),
              SizedBox(height: AppTheme.spacing.xl),
            ],

            // 错误信息
            if (_errorMessage != null) ...[
              Container(
                padding: EdgeInsets.all(AppTheme.spacing.md),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.error_outline, color: colorScheme.error),
                    SizedBox(width: AppTheme.spacing.sm),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: AppTheme.spacing.xl),
            ],

            // 下载按钮
            if (service.hasUpdate && !_isDownloading)
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _downloadAndInstall,
                  child: const Text('下载新版本'),
                ),
              ),

            // 重试按钮
            if (_errorMessage != null && !_isDownloading)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _downloadAndInstall,
                  child: const Text('重试'),
                ),
              ),

            // 加载指示器
            if (service.isLoading) ...[
              const Center(child: CircularProgressIndicator()),
              SizedBox(height: AppTheme.spacing.xl),
            ],
          ],
        ),
      ),
    );
  }
}
