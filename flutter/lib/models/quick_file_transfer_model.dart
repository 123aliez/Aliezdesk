import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/generated_bridge.dart'
    if (dart.library.html) 'package:flutter_hbb/web/bridge.dart';
import 'package:flutter_hbb/utils/download_paths.dart';
import 'model.dart';
import 'platform_model.dart';

enum QuickTransferStatus {
  pending,
  transferring,
  done,
  error,
  cancelled,
}

class QuickTransferTask {
  final int actId;
  final String remotePath;
  final String name;
  final String localPath;
  final bool isDir;
  int totalSize;
  int finishedSize;
  double speed;
  int fileCount;
  int skippedCount;
  bool fileTransferDone;
  bool emptyDirsDone;
  QuickTransferStatus status;
  String? errorMessage;

  QuickTransferTask({
    required this.actId,
    required this.remotePath,
    required this.name,
    required this.localPath,
    required this.isDir,
    required this.totalSize,
    this.finishedSize = 0,
    this.speed = 0,
    this.fileCount = 1,
    this.skippedCount = 0,
    this.fileTransferDone = false,
    bool? emptyDirsDone,
    this.status = QuickTransferStatus.pending,
    this.errorMessage,
  }) : emptyDirsDone = emptyDirsDone ?? !isDir;

  bool get isActive =>
      status == QuickTransferStatus.pending ||
      status == QuickTransferStatus.transferring;

  double get progress {
    if (status == QuickTransferStatus.done) return 1.0;
    if (totalSize <= 0) return 0.0;
    final ratio = finishedSize / totalSize;
    if (ratio < 0) return 0.0;
    if (ratio > 1) return 1.0;
    return ratio;
  }
}

class QuickFileTransferModel {
  static const int _maxBatchItems = 50;
  static const int _maxHistoryItems = 50;

  static final Set<String> _windowsReservedNames = {
    'CON',
    'PRN',
    'AUX',
    'NUL',
    'COM1',
    'COM2',
    'COM3',
    'COM4',
    'COM5',
    'COM6',
    'COM7',
    'COM8',
    'COM9',
    'COM\u00B9',
    'COM\u00B2',
    'COM\u00B3',
    'LPT1',
    'LPT2',
    'LPT3',
    'LPT4',
    'LPT5',
    'LPT6',
    'LPT7',
    'LPT8',
    'LPT9',
    'LPT\u00B9',
    'LPT\u00B2',
    'LPT\u00B3',
  };

  final WeakReference<FFI> parent;

  QuickFileTransferModel(this.parent);

  final RxList<QuickTransferTask> tasks = <QuickTransferTask>[].obs;
  final RxBool panelVisible = false.obs;
  final RxBool panelCollapsed = false.obs;

  SessionID? _ftSessionId;
  StreamSubscription<EventToUI>? _ftSubscription;
  bool _ftReady = false;
  bool _ftConnecting = false;
  bool _closed = false;
  bool _remoteIsWindows = false;
  String _saveRootDir = '';
  int _nextActId = 1000000 + Random().nextInt(100000000);
  final List<QuickTransferTask> _queuedTasks = [];
  final Set<String> _reservedDestKeys = {};
  // FIFO queue per remotePath; null entries are tombstones for timed-out/cancelled
  // requests whose late empty_dirs responses must be discarded rather than misattributed.
  final Map<String, List<QuickTransferTask?>> _pendingEmptyDirQueues = {};
  final Map<int, Timer> _emptyDirTimers = {};
  Timer? _idleCloseTimer;

  static String? resolveDefaultDownloadDir() {
    String? home;
    if (Platform.isWindows) {
      home = Platform.environment['USERPROFILE'];
    }
    home ??= Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return p.join(home, 'Downloads', 'AliezDesk');
    }
    return null;
  }

  static String getDefaultDownloadDirDisplay() {
    return resolveDefaultDownloadDir() ?? 'Downloads/AliezDesk';
  }

  static String _destReservationKey(String filePath) {
    final normalized = p.normalize(filePath);
    if (Platform.isWindows || Platform.isMacOS) {
      return normalized.toLowerCase();
    }
    return normalized;
  }

  static String _extractRemoteBasename(String remotePath, bool remoteWindows) {
    final ctx =
        p.Context(style: remoteWindows ? p.Style.windows : p.Style.posix);
    final base = ctx.basename(remotePath);
    return base.isNotEmpty ? base : 'file';
  }

  static String _sanitizeFileName(String rawName) {
    var name = rawName.replaceAll('\x00', '').trim();
    if (name.isEmpty || name == '.' || name == '..') {
      return 'file';
    }
    name = name.replaceAll(RegExp(r'[/\\]'), '_');
    if (Platform.isWindows) {
      name = name.replaceAll(RegExp(r'[<>:"|?*\x00-\x1F]'), '_');
      while (name.endsWith('.') || name.endsWith(' ')) {
        name = name.substring(0, name.length - 1);
      }
      if (name.isEmpty || name == '.' || name == '..') {
        name = 'file';
      }
      final dotIdx = name.indexOf('.');
      final firstStem =
          (dotIdx >= 0 ? name.substring(0, dotIdx) : name).trim().toUpperCase();
      if (_windowsReservedNames.contains(firstStem)) {
        name = '_$name';
      }
    }
    if (!DownloadPaths.validName(name, windows: Platform.isWindows)) {
      return 'file';
    }
    return name;
  }

  bool _isDestOccupied(String candidate) {
    if (_reservedDestKeys.contains(_destReservationKey(candidate))) {
      return true;
    }
    return FileSystemEntity.typeSync(candidate, followLinks: false) !=
        FileSystemEntityType.notFound;
  }

  String _reserveUniqueDestPath(String saveDir, String rawName, bool isDir) {
    final safeName = _sanitizeFileName(rawName);
    var candidate = p.join(saveDir, safeName);
    if (!_isDestOccupied(candidate)) {
      _reservedDestKeys.add(_destReservationKey(candidate));
      return candidate;
    }
    final ext = isDir ? '' : p.extension(safeName);
    final base = isDir ? safeName : p.basenameWithoutExtension(safeName);
    for (int i = 1; i < 10000; i++) {
      final numbered = '$base ($i)$ext';
      candidate = p.join(saveDir, numbered);
      if (!_isDestOccupied(candidate)) {
        _reservedDestKeys.add(_destReservationKey(candidate));
        return candidate;
      }
    }
    candidate = p.join(
        saveDir, '${base}_${DateTime.now().millisecondsSinceEpoch}$ext');
    _reservedDestKeys.add(_destReservationKey(candidate));
    return candidate;
  }

  void _releaseDestReservation(QuickTransferTask task) {
    _reservedDestKeys.remove(_destReservationKey(task.localPath));
  }

  void _trimFinishedHistory() {
    if (tasks.length <= _maxHistoryItems) return;
    for (int i = tasks.length - 1;
        i >= 0 && tasks.length > _maxHistoryItems;
        i--) {
      if (!tasks[i].isActive) {
        tasks.removeAt(i);
      }
    }
  }

  void _scheduleIdleCloseIfDone() {
    _idleCloseTimer?.cancel();
    if (_queuedTasks.isNotEmpty || tasks.any((t) => t.isActive)) {
      return;
    }
    _idleCloseTimer = Timer(const Duration(seconds: 4), () {
      if (_queuedTasks.isEmpty && !tasks.any((t) => t.isActive)) {
        _resetFtSession();
      }
    });
  }

  void _recordLocalError(String name, String reason) {
    tasks.insert(
      0,
      QuickTransferTask(
        actId: ++_nextActId,
        remotePath: '',
        name: name,
        localPath: '',
        isDir: false,
        totalSize: 0,
        status: QuickTransferStatus.error,
        errorMessage: reason,
      ),
    );
    _trimFinishedHistory();
    panelVisible.value = true;
    panelCollapsed.value = false;
  }

  // The peer decides what is sent, so nothing is written here until the local user accepts.
  Future<bool> _confirmIncoming(FFI ffi, List<dynamic> items) async {
    var files = 0;
    var dirs = 0;
    var bytes = 0;
    for (final entry in items) {
      if (entry is! Map) continue;
      if (entry['is_dir'] == true) {
        dirs++;
      } else {
        files++;
        final size = entry['size'];
        bytes += size is int ? size : int.tryParse(size?.toString() ?? '') ?? 0;
      }
    }
    if (files == 0 && dirs == 0) return false;
    final parts = <String>[];
    if (files > 0) parts.add('$files 个文件（${_formatSize(bytes)}）');
    if (dirs > 0) parts.add('$dirs 个文件夹（大小未知）');
    final text = '对方发来 ${parts.join('、')}，'
        '是否下载到 ${getDefaultDownloadDirDisplay()}？';
    try {
      final accepted = await ffi.dialogManager.show<bool>(
        (setState, close, context) => CustomAlertDialog(
          title: const Text('接收文件'),
          content: Text(text),
          actions: [
            dialogButton('Cancel',
                onPressed: () => close(false), isOutline: true),
            dialogButton('OK', onPressed: () => close(true)),
          ],
          onSubmit: () => close(true),
          onCancel: () => close(false),
        ),
      );
      return accepted == true;
    } catch (e) {
      debugPrint('QuickFileTransfer: confirm dialog failed: $e');
      return false;
    }
  }

  static String _formatSize(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return unit == 0
        ? '${value.toInt()} ${units[unit]}'
        : '${value.toStringAsFixed(1)} ${units[unit]}';
  }

  Future<void> onIncomingQuickTransfer(Map<String, dynamic> evt) async {
    // Only desktop remote windows expose the quick-transfer progress & cancel UI.
    if (_closed || isWeb || !(isWindows || isMacOS || isLinux)) return;
    final ffi = parent.target;
    if (ffi == null || ffi.closed || ffi.connType != ConnType.defaultConn) {
      return;
    }

    final rawItems = evt['items'];
    if (rawItems == null) return;

    List<dynamic> parsed;
    try {
      parsed = rawItems is String
          ? (jsonDecode(rawItems) as List<dynamic>)
          : (rawItems as List<dynamic>);
    } catch (e) {
      debugPrint('QuickFileTransfer: failed to parse items: $e');
      return;
    }
    if (parsed.isEmpty) return;
    if (!(isWindows || isMacOS) &&
        !await _confirmIncoming(ffi, parsed.take(_maxBatchItems).toList())) {
      return;
    }
    if (_closed || ffi.closed) return;

    final saveDir = resolveDefaultDownloadDir();
    if (saveDir == null) {
      _recordLocalError('快速接收', '无法确定本机下载目录（HOME/USERPROFILE 未设置）');
      return;
    }
    try {
      Directory(saveDir).createSync(recursive: true);
    } catch (e) {
      debugPrint(
          'QuickFileTransfer: failed to create download dir $saveDir: $e');
      _recordLocalError('快速接收', '无法创建下载目录：$saveDir');
      return;
    }
    _saveRootDir = saveDir;

    final remotePlatform = bind.sessionGetCommonSync(
            sessionId: ffi.sessionId, key: 'peer_platform', param: '') ??
        '';
    _remoteIsWindows = remotePlatform.toLowerCase().contains('windows');

    final capped = parsed.length > _maxBatchItems
        ? parsed.sublist(0, _maxBatchItems)
        : parsed;

    final newTasks = <QuickTransferTask>[];
    for (final entry in capped) {
      if (entry is! Map) continue;
      final remotePath = entry['path']?.toString() ?? '';
      if (remotePath.isEmpty || remotePath.contains('\x00')) continue;
      final rawName = entry['name']?.toString() ?? '';
      final name = rawName.isNotEmpty
          ? rawName
          : _extractRemoteBasename(remotePath, _remoteIsWindows);
      final isDir = entry['is_dir'] == true;
      final sizeVal = entry['size'];
      final size = sizeVal is int
          ? sizeVal
          : int.tryParse(sizeVal?.toString() ?? '0') ?? 0;
      final destPath = _reserveUniqueDestPath(saveDir, name, isDir);
      final task = QuickTransferTask(
        actId: ++_nextActId,
        remotePath: remotePath,
        name: p.basename(destPath),
        localPath: destPath,
        isDir: isDir,
        totalSize: isDir ? 0 : size,
      );
      newTasks.add(task);
    }

    if (newTasks.isEmpty) return;

    _idleCloseTimer?.cancel();
    tasks.insertAll(0, newTasks);
    _trimFinishedHistory();
    panelVisible.value = true;
    panelCollapsed.value = false;

    _queuedTasks.addAll(newTasks);
    await _ensureFileTransferSessionAndDispatch();
  }

  Future<void> _ensureFileTransferSessionAndDispatch() async {
    if (_ftReady && _ftSessionId != null) {
      _dispatchQueuedTasks();
      return;
    }
    if (_ftConnecting) return;

    final ffi = parent.target;
    if (ffi == null || ffi.closed || ffi.id.isEmpty) {
      _failActiveTasks('远程连接已断开');
      return;
    }

    _ftConnecting = true;
    _ftReady = false;
    final ftSessionId = Uuid().v4obj();
    _ftSessionId = ftSessionId;

    try {
      final connToken = bind.sessionGetConnToken(sessionId: ffi.sessionId);
      final forceRelay = bind.sessionGetCommonSync(
              sessionId: ffi.sessionId, key: 'force_relay', param: '') ==
          'true';
      final addRes = bind.sessionAddSync(
        sessionId: ftSessionId,
        id: ffi.id,
        isFileTransfer: true,
        isViewCamera: false,
        isPortForward: false,
        isRdp: false,
        isTerminal: false,
        switchUuid: '',
        forceRelay: forceRelay,
        password: '',
        isSharedPassword: false,
        connToken: connToken,
        loginMethod: '',
      );
      if (addRes.isNotEmpty) {
        debugPrint('QuickFileTransfer: sessionAddSync error: $addRes');
        _resetFtSession(error: addRes);
        return;
      }

      final stream = bind.sessionStart(sessionId: ftSessionId, id: ffi.id);
      _ftSubscription = stream.listen(
        (message) {
          if (_closed || _ftSessionId != ftSessionId) return;
          if (message is EventToUI_Event) {
            if (message.field0 == 'close') {
              _resetFtSession(error: '文件传输通道已关闭');
              return;
            }
            Map<String, dynamic>? evt;
            try {
              evt = jsonDecode(message.field0) as Map<String, dynamic>;
            } catch (e) {
              debugPrint('QuickFileTransfer: event decode failed: $e');
            }
            if (evt != null) {
              _handleFtEvent(ftSessionId, evt);
            }
          }
        },
        onError: (err) {
          debugPrint('QuickFileTransfer: stream error: $err');
          if (_ftSessionId == ftSessionId) {
            _resetFtSession(error: err.toString());
          }
        },
        onDone: () {
          if (_ftSessionId == ftSessionId) {
            _resetFtSession(error: '文件传输通道已断开');
          }
        },
      );

      // If attaching to an already-connected FileTransfer session, mark ready immediately.
      final alreadyReady = bind.sessionGetCommonSync(
              sessionId: ftSessionId,
              key: 'is_file_transfer_ready',
              param: '') ==
          'true';
      if (alreadyReady && !_ftReady && _ftSessionId == ftSessionId) {
        _ftReady = true;
        _ftConnecting = false;
        _dispatchQueuedTasks();
      }
    } catch (e) {
      debugPrint('QuickFileTransfer: failed to start file session: $e');
      _resetFtSession(error: e.toString());
    }
  }

  void _handleFtEvent(SessionID sessionId, Map<String, dynamic> evt) {
    final name = evt['name']?.toString() ?? '';
    if (name == 'peer_info') {
      if (!_ftReady) {
        _ftReady = true;
        _ftConnecting = false;
        _dispatchQueuedTasks();
      }
      return;
    }
    if (name == 'file_dir') {
      if (!_ftReady) {
        _ftReady = true;
        _ftConnecting = false;
        _dispatchQueuedTasks();
      }
      _handleFileDirEvent(evt);
      return;
    }
    if (name == 'empty_dirs') {
      _handleEmptyDirsEvent(evt);
      return;
    }
    if (name == 'update_folder_files') {
      try {
        final info = jsonDecode(evt['info']) as Map<String, dynamic>;
        final id = info['id'] as int?;
        final numEntries = info['num_entries'] as int? ?? 1;
        final totalSize = (info['total_size'] as num?)?.toInt() ?? 0;
        final task = _findTask(id);
        if (task != null && task.isActive) {
          task.fileCount = numEntries;
          if (totalSize > 0) {
            task.totalSize = totalSize;
          }
          tasks.refresh();
        }
      } catch (e) {
        debugPrint('QuickFileTransfer: update_folder_files err: $e');
      }
      return;
    }
    if (name == 'job_progress') {
      final id = int.tryParse(evt['id']?.toString() ?? '');
      final task = _findTask(id);
      if (task != null && task.isActive) {
        task.status = QuickTransferStatus.transferring;
        task.speed = double.tryParse(evt['speed']?.toString() ?? '0') ?? 0;
        task.finishedSize =
            int.tryParse(evt['finished_size']?.toString() ?? '0') ??
                task.finishedSize;
        tasks.refresh();
      }
      return;
    }
    if (name == 'job_done') {
      final id = int.tryParse(evt['id']?.toString() ?? '');
      final task = _findTask(id);
      if (task != null && task.isActive) {
        task.fileTransferDone = true;
        task.speed = 0;
        if (task.skippedCount == 0 && task.totalSize > 0) {
          task.finishedSize = task.totalSize;
        }
        if (task.emptyDirsDone) {
          _completeTaskSuccess(task);
        } else {
          // Wait briefly for the async empty_dirs response before timing out.
          _emptyDirTimers[task.actId]?.cancel();
          _emptyDirTimers[task.actId] = Timer(const Duration(seconds: 10), () {
            _emptyDirTimers.remove(task.actId);
            if (!task.isActive || task.emptyDirsDone) return;
            _tombstoneInEmptyDirQueue(task);
            task.status = QuickTransferStatus.error;
            task.errorMessage = '空目录同步超时';
            _releaseDestReservation(task);
            tasks.refresh();
            _scheduleIdleCloseIfDone();
          });
          tasks.refresh();
        }
      }
      return;
    }
    if (name == 'job_error') {
      final id = int.tryParse(evt['id']?.toString() ?? '');
      final task = _findTask(id);
      if (task != null && task.isActive) {
        _emptyDirTimers.remove(task.actId)?.cancel();
        _tombstoneInEmptyDirQueue(task);
        task.status = QuickTransferStatus.error;
        task.errorMessage = evt['err']?.toString() ?? '传输失败';
        task.speed = 0;
        _releaseDestReservation(task);
        tasks.refresh();
        _scheduleIdleCloseIfDone();
      }
      return;
    }
    if (name == 'override_file_confirm') {
      // Strictly ignore uploads and any jobs not owned by this QuickFileTransferModel.
      if (evt['is_upload']?.toString() == 'true') return;
      final id = int.tryParse(evt['id']?.toString() ?? '');
      final task = _findTask(id);
      if (task == null || !task.isActive || _ftSessionId == null) return;
      final fileNum = int.tryParse(evt['file_num']?.toString() ?? '0') ?? 0;
      task.skippedCount += 1;
      // Never clobber existing local files silently, and never set remember=true across batches.
      bind.sessionSetConfirmOverrideFile(
        sessionId: _ftSessionId!,
        actId: id!,
        fileNum: fileNum,
        needOverride: false,
        remember: false,
        isUpload: false,
      );
      return;
    }
    if (name == 'msgbox') {
      final type = evt['type']?.toString() ?? '';
      if (type == 'error' ||
          type == 'input-password' ||
          type == 're-input-password' ||
          type == 'input-2fa' ||
          type == 'wait-remote-accept-nook' ||
          type == 'relay-hint' ||
          type == 'relay-hint2' ||
          type == 'custom-nocancel-nook-hasclose' ||
          type.startsWith('terminal-admin-login')) {
        final rawText = evt['text']?.toString() ?? '';
        final rawTitle = evt['title']?.toString() ?? '';
        final reason = rawText.isNotEmpty
            ? rawText
            : (rawTitle.isNotEmpty ? rawTitle : '免密通道认证失败，请确认远程连接与文件权限');
        _resetFtSession(error: reason);
      }
    }
  }

  void _handleFileDirEvent(Map<String, dynamic> evt) {
    final value = evt['value']?.toString();
    if (value == null || value.isEmpty) return;
    try {
      final map = jsonDecode(value) as Map<String, dynamic>;
      final id = map['id'] is int
          ? map['id'] as int
          : int.tryParse(map['id']?.toString() ?? '');
      if (id == null || id <= 0) return;
      final task = _findTask(id);
      if (task == null || !task.isActive) return;
      final entries = map['entries'];
      if (entries is List) {
        int totalSize = 0;
        for (final entry in entries) {
          if (entry is Map) {
            final sz = entry['size'];
            totalSize += sz is int
                ? sz
                : (sz is num ? sz.toInt() : int.tryParse('$sz') ?? 0);
          }
        }
        task.fileCount = entries.length;
        if (totalSize > 0) {
          task.totalSize = totalSize;
        }
        tasks.refresh();
      }
    } catch (e) {
      debugPrint('QuickFileTransfer: file_dir parse err: $e');
    }
  }

  void _completeTaskSuccess(QuickTransferTask task) {
    _emptyDirTimers.remove(task.actId)?.cancel();
    task.status = QuickTransferStatus.done;
    task.speed = 0;
    _releaseDestReservation(task);
    tasks.refresh();
    _scheduleIdleCloseIfDone();
  }

  void _tombstoneInEmptyDirQueue(QuickTransferTask task) {
    final queue = _pendingEmptyDirQueues[task.remotePath];
    if (queue == null) return;
    for (int i = 0; i < queue.length; i++) {
      if (queue[i]?.actId == task.actId) {
        queue[i] = null;
      }
    }
  }

  Future<void> _handleEmptyDirsEvent(Map<String, dynamic> evt) async {
    if (evt['is_local']?.toString() == 'true') return;
    final value = evt['value']?.toString();
    if (value == null || value.isEmpty) return;
    try {
      final map = jsonDecode(value) as Map<String, dynamic>;
      final rootPath = map['path']?.toString() ?? '';
      final queue = _pendingEmptyDirQueues[rootPath];
      if (queue == null || queue.isEmpty) return;
      final task = queue.removeAt(0);
      if (queue.isEmpty) {
        _pendingEmptyDirQueues.remove(rootPath);
      }
      if (task == null) {
        // Late response for a timed-out/cancelled request: discard cleanly.
        return;
      }
      _emptyDirTimers.remove(task.actId)?.cancel();
      if (!task.isActive) return;

      final saveRoot = _saveRootDir;
      if (saveRoot.isEmpty) {
        task.status = QuickTransferStatus.error;
        task.errorMessage = '下载目录不可用';
        _releaseDestReservation(task);
        tasks.refresh();
        _scheduleIdleCloseIfDone();
        return;
      }

      final emptyDirs = map['empty_dirs'];
      String? dirErr;
      if (emptyDirs is List) {
        for (final item in emptyDirs) {
          if (item is! Map) continue;
          final dirPath = item['path']?.toString() ?? '';
          if (dirPath.isEmpty) continue;
          try {
            final mapped = DownloadPaths.mapDirectory(
              task.remotePath,
              dirPath,
              task.localPath,
              remoteWindows: _remoteIsWindows,
              localWindows: Platform.isWindows,
            );
            await DownloadPaths.ensureNoLinks(saveRoot, mapped);
            await Directory(mapped).create(recursive: true);
          } catch (e) {
            dirErr ??= '创建空目录失败：$e';
            debugPrint('QuickFileTransfer: failed empty dir $dirPath: $e');
          }
        }
      }

      if (!task.isActive) return;
      task.emptyDirsDone = true;
      if (dirErr != null) {
        task.status = QuickTransferStatus.error;
        task.errorMessage = dirErr;
        task.speed = 0;
        _releaseDestReservation(task);
        tasks.refresh();
        _scheduleIdleCloseIfDone();
      } else if (task.fileTransferDone) {
        _completeTaskSuccess(task);
      }
    } catch (e) {
      debugPrint('QuickFileTransfer: empty_dirs parse err: $e');
    }
  }

  QuickTransferTask? _findTask(int? actId) {
    if (actId == null) return null;
    for (final t in tasks) {
      if (t.actId == actId) return t;
    }
    return null;
  }

  void _dispatchQueuedTasks() {
    final sessionId = _ftSessionId;
    if (sessionId == null || !_ftReady) return;
    while (_queuedTasks.isNotEmpty) {
      final task = _queuedTasks.removeAt(0);
      if (task.status == QuickTransferStatus.cancelled) {
        _releaseDestReservation(task);
        continue;
      }
      task.status = QuickTransferStatus.transferring;
      if (task.isDir) {
        _pendingEmptyDirQueues
            .putIfAbsent(task.remotePath, () => [])
            .add(task);
      }
      try {
        final future = bind.sessionSendFiles(
          sessionId: sessionId,
          actId: task.actId,
          path: task.remotePath,
          to: task.localPath,
          fileNum: 0,
          includeHidden: true,
          isRemote: true,
          isDir: task.isDir,
        );
        future.catchError((e) {
          if (task.isActive) {
            _emptyDirTimers.remove(task.actId)?.cancel();
            _tombstoneInEmptyDirQueue(task);
            task.status = QuickTransferStatus.error;
            task.errorMessage = '启动传输失败：$e';
            task.speed = 0;
            _releaseDestReservation(task);
            tasks.refresh();
            _scheduleIdleCloseIfDone();
          }
        });
        if (task.isDir) {
          bind
              .sessionReadRemoteEmptyDirsRecursiveSync(
                sessionId: sessionId,
                path: task.remotePath,
                includeHidden: true,
              )
              .catchError((e) {
            if (task.isActive) {
              _emptyDirTimers.remove(task.actId)?.cancel();
              _tombstoneInEmptyDirQueue(task);
              task.status = QuickTransferStatus.error;
              task.errorMessage = '读取空目录失败：$e';
              task.speed = 0;
              _releaseDestReservation(task);
              tasks.refresh();
              _scheduleIdleCloseIfDone();
            }
          });
        }
      } catch (e) {
        _emptyDirTimers.remove(task.actId)?.cancel();
        _tombstoneInEmptyDirQueue(task);
        task.status = QuickTransferStatus.error;
        task.errorMessage = '启动传输失败：$e';
        task.speed = 0;
        _releaseDestReservation(task);
      }
    }
    tasks.refresh();
  }

  void _failActiveTasks(String reason) {
    for (final task in _queuedTasks) {
      if (task.isActive) {
        task.status = QuickTransferStatus.error;
        task.errorMessage = reason;
        task.speed = 0;
        _releaseDestReservation(task);
      }
    }
    _queuedTasks.clear();
    _pendingEmptyDirQueues.clear();
    for (final timer in _emptyDirTimers.values) {
      timer.cancel();
    }
    _emptyDirTimers.clear();
    for (final task in tasks) {
      if (task.isActive) {
        task.status = QuickTransferStatus.error;
        task.errorMessage = reason;
        task.speed = 0;
        _releaseDestReservation(task);
      }
    }
    tasks.refresh();
  }

  void _resetFtSession({String? error}) {
    _idleCloseTimer?.cancel();
    final sid = _ftSessionId;
    _ftSessionId = null;
    _ftReady = false;
    _ftConnecting = false;
    _ftSubscription?.cancel();
    _ftSubscription = null;
    _pendingEmptyDirQueues.clear();
    for (final timer in _emptyDirTimers.values) {
      timer.cancel();
    }
    _emptyDirTimers.clear();
    if (sid != null) {
      bind.sessionClose(sessionId: sid);
    }
    if (error != null) {
      _failActiveTasks(error);
    }
  }

  void cancelTask(int actId) {
    final task = _findTask(actId);
    if (task == null || !task.isActive) return;
    task.status = QuickTransferStatus.cancelled;
    task.speed = 0;
    _queuedTasks.removeWhere((t) => t.actId == actId);
    _emptyDirTimers.remove(actId)?.cancel();
    _tombstoneInEmptyDirQueue(task);
    _releaseDestReservation(task);
    if (_ftSessionId != null) {
      bind.sessionCancelJob(sessionId: _ftSessionId!, actId: actId);
    }
    tasks.refresh();
    _scheduleIdleCloseIfDone();
  }

  void clearFinished() {
    tasks.removeWhere((t) => !t.isActive);
    if (tasks.isEmpty) {
      panelVisible.value = false;
    }
  }

  void dismissPanel() {
    if (tasks.any((t) => t.isActive)) {
      panelCollapsed.value = true;
    } else {
      panelVisible.value = false;
    }
  }

  Future<void> openDownloadFolder({String? highlightFilePath}) async {
    final dir = resolveDefaultDownloadDir();
    if (dir == null) return;
    try {
      Directory(dir).createSync(recursive: true);
      if (Platform.isWindows) {
        if (highlightFilePath != null &&
            highlightFilePath.isNotEmpty &&
            (File(highlightFilePath).existsSync() ||
                Directory(highlightFilePath).existsSync())) {
          await Process.start('explorer.exe', ['/select,$highlightFilePath']);
        } else {
          await Process.start('explorer.exe', [dir]);
        }
      } else if (Platform.isMacOS) {
        if (highlightFilePath != null &&
            highlightFilePath.isNotEmpty &&
            (File(highlightFilePath).existsSync() ||
                Directory(highlightFilePath).existsSync())) {
          await Process.start('open', ['-R', highlightFilePath]);
        } else {
          await Process.start('open', [dir]);
        }
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [dir]);
      }
    } catch (e) {
      debugPrint('QuickFileTransfer: failed to open folder: $e');
    }
  }

  void close() {
    _closed = true;
    _queuedTasks.clear();
    _reservedDestKeys.clear();
    _resetFtSession();
  }
}
