import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

class VersionUpdateService extends ChangeNotifier {
  VersionUpdateService._internal();
  static final VersionUpdateService instance = VersionUpdateService._internal();

  static const String _githubOwner = 'PassionZale';
  static const String _githubRepo = 'imh';
  static const String _githubApiUrl =
      'https://api.github.com/repos/$_githubOwner/$_githubRepo/releases/latest';

  String? _currentVersion;
  String? _latestVersion;
  String? _releaseNotes;
  String? _downloadUrl;
  bool _hasUpdate = false;
  bool _isLoading = false;
  String? _errorMessage;

  String? get currentVersion => _currentVersion;
  String? get latestVersion => _latestVersion;
  String? get releaseNotes => _releaseNotes;
  String? get downloadUrl => _downloadUrl;
  bool get hasUpdate => _hasUpdate;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  Future<void> init() async {
    final packageInfo = await PackageInfo.fromPlatform();
    _currentVersion = packageInfo.version;
    if (kDebugMode) {
      print('Current version: $_currentVersion');
    }
  }

  Future<void> checkForUpdate() async {
    if (_isLoading) return;

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final releaseData = await _callGitHubAPI();
      if (releaseData == null) {
        _errorMessage = '无法获取版本信息';
        _isLoading = false;
        notifyListeners();
        return;
      }

      final tagName = releaseData['tag_name'] as String?;
      if (tagName == null) {
        _errorMessage = '版本信息格式错误';
        _isLoading = false;
        notifyListeners();
        return;
      }

      _latestVersion = _normalizeVersion(tagName);
      _releaseNotes = releaseData['body'] as String?;
      _downloadUrl = _extractApkDownloadUrl(releaseData);

      if (_latestVersion != null) {
        final comparison = _compareVersions(
          _currentVersion ?? '',
          _latestVersion!,
        );
        _hasUpdate = comparison < 0;
      } else {
        _hasUpdate = false;
      }

      if (kDebugMode) {
        print('Latest version: $_latestVersion');
        print('Has update: $_hasUpdate');
        print('Download URL: $_downloadUrl');
      }

      _errorMessage = null;
    } catch (e) {
      if (kDebugMode) {
        print('Error checking for update: $e');
      }
      _errorMessage = '检查更新失败: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> _callGitHubAPI() async {
    try {
      final response = await http
          .get(
            Uri.parse(_githubApiUrl),
            headers: {'Accept': 'application/vnd.github.v3+json'},
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      } else if (response.statusCode == 403) {
        if (kDebugMode) {
          print('GitHub API rate limit exceeded');
        }
        _errorMessage = 'API 请求次数过多，请稍后再试';
        return null;
      } else {
        if (kDebugMode) {
          print('GitHub API request failed: ${response.statusCode}');
        }
        return null;
      }
    } catch (e) {
      if (kDebugMode) {
        print('Error calling GitHub API: $e');
      }
      return null;
    }
  }

  String _normalizeVersion(String version) {
    // Remove 'v' prefix and build metadata
    return version.replaceAll(RegExp(r'^v'), '').split('+')[0];
  }

  int _compareVersions(String v1, String v2) {
    final normalizedV1 = _normalizeVersion(v1);
    final normalizedV2 = _normalizeVersion(v2);

    final parts1 = normalizedV1.split('.').map(int.parse).toList();
    final parts2 = normalizedV2.split('.').map(int.parse).toList();

    // Ensure both versions have 3 parts (major.minor.patch)
    while (parts1.length < 3) {
      parts1.add(0);
    }
    while (parts2.length < 3) {
      parts2.add(0);
    }

    for (int i = 0; i < 3; i++) {
      if (parts1[i] < parts2[i]) return -1;
      if (parts1[i] > parts2[i]) return 1;
    }
    return 0;
  }

  String? _extractApkDownloadUrl(Map<String, dynamic> releaseData) {
    final assets = releaseData['assets'] as List<dynamic>?;
    if (assets == null || assets.isEmpty) {
      if (kDebugMode) {
        print('No assets found in release');
      }
      return null;
    }

    for (final asset in assets) {
      if (asset is Map<String, dynamic>) {
        final name = asset['name'] as String?;
        final browserDownloadUrl = asset['browser_download_url'] as String?;
        if (name != null &&
            browserDownloadUrl != null &&
            name.endsWith('.apk')) {
          return browserDownloadUrl;
        }
      }
    }

    return null;
  }
}
