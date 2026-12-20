import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../models/platform_model.dart';
import '../../utils/platform_channel.dart';

class _DroppedItem {
  final String path;
  final String name;
  final bool isDir;
  final int size;

  _DroppedItem({
    required this.path,
    required this.name,
    required this.isDir,
    required this.size,
  });

  Map<String, dynamic> toJson() => {
        'path': path,
        'name': name,
        'is_dir': isDir,
        'size': size,
      };
}

class _QuickTargetClient {
  final int id;
  final String name;
  final String peerId;

  _QuickTargetClient({
    required this.id,
    required this.name,
    required this.peerId,
  });

  String get displayLabel {
    if (name.isNotEmpty && peerId.isNotEmpty) {
      return '$name ($peerId)';
    }
    return name.isNotEmpty ? name : peerId;
  }
}

enum _QuickDropStage {
  idle,
  dragging,
  confirming,
  sent,
}

class QuickDropPage extends StatefulWidget {
  const QuickDropPage({Key? key}) : super(key: key);

  @override
  State<QuickDropPage> createState() => _QuickDropPageState();
}

class _QuickDropPageState extends State<QuickDropPage> {
  static const double _dragWidth = 264;
  static const double _dragHeight = 148;
  static const double _confirmWidth = 344;
  static const int _maxItems = 50;

  _QuickDropStage _stage = _QuickDropStage.idle;
  bool _isHovering = false;
  bool _isSending = false;
  String? _noticeMessage;
  final List<_DroppedItem> _items = [];
  List<_QuickTargetClient> _targets = [];
  int? _selectedTargetId;
  Timer? _hideTimer;
  Timer? _sentTimer;

  @override
  void initState() {
    super.initState();
    RdPlatformChannel.instance.hideQuickDropWindow();
    RdPlatformChannel.instance.setQuickDropDragHandler(_onNativeDragChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startMonitorWithRetry();
    });
  }

  Future<void> _startMonitorWithRetry() async {
    for (int attempt = 0; attempt < 4; attempt++) {
      if (!mounted) return;
      final ok = await RdPlatformChannel.instance.startQuickDropMonitor();
      if (ok) return;
      await Future.delayed(const Duration(milliseconds: 250));
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _sentTimer?.cancel();
    RdPlatformChannel.instance.setQuickDropDragHandler(null);
    RdPlatformChannel.instance.stopQuickDropMonitor();
    super.dispose();
  }

  Future<void> _refreshTargets({bool preserveSelection = true}) async {
    try {
      final stateStr = await bind.cmGetClientsState();
      if (stateStr.isEmpty) {
        if (mounted) {
          setState(() {
            _targets = [];
            _selectedTargetId = null;
          });
        }
        return;
      }
      final decoded = jsonDecode(stateStr);
      final rawList = decoded is List
          ? decoded
          : (decoded is Map && decoded['clients'] is List
              ? decoded['clients'] as List
              : const []);
      final eligible = <_QuickTargetClient>[];
      for (final raw in rawList) {
        if (raw is! Map) continue;
        final authorized = raw['authorized'] == true;
        final disconnected = raw['disconnected'] == true;
        final isFileTransfer = raw['is_file_transfer'] == true;
        final isTerminal = raw['is_terminal'] == true;
        final isViewCamera = raw['is_view_camera'] == true;
        final portForward = raw['port_forward']?.toString() ?? '';
        final fileAllowed = raw['file'] == true;
        if (!authorized ||
            disconnected ||
            isFileTransfer ||
            isTerminal ||
            isViewCamera ||
            portForward.isNotEmpty ||
            !fileAllowed) {
          continue;
        }
        final id = raw['id'] is int
            ? raw['id'] as int
            : int.tryParse(raw['id']?.toString() ?? '') ?? 0;
        if (id <= 0) continue;
        eligible.add(_QuickTargetClient(
          id: id,
          name: raw['name']?.toString() ?? '',
          peerId: raw['peer_id']?.toString() ?? '',
        ));
      }
      eligible.sort((a, b) => a.id.compareTo(b.id));
      if (!mounted) return;
      setState(() {
        final previousSelected = _selectedTargetId;
        _targets = eligible;
        if (preserveSelection && previousSelected != null) {
          if (!eligible.any((t) => t.id == previousSelected)) {
            // Previously pinned recipient disappeared or lost permission:
            // never silently switch to another controller.
            _selectedTargetId = null;
          }
        } else if (eligible.length == 1) {
          _selectedTargetId = eligible.first.id;
        } else {
          _selectedTargetId = null;
        }
      });
    } catch (e) {
      debugPrint('QuickDrop: refreshTargets failed: $e');
    }
  }

  void _onNativeDragChanged(bool dragging) {
    if (!mounted) return;
    if (dragging) {
      _hideTimer?.cancel();
      _sentTimer?.cancel();
      if (_stage == _QuickDropStage.idle || _stage == _QuickDropStage.sent) {
        setState(() {
          _stage = _QuickDropStage.dragging;
          _isHovering = false;
          _noticeMessage = null;
        });
        RdPlatformChannel.instance.showQuickDropWindow(
          width: _dragWidth,
          height: _dragHeight,
          activate: false,
          transparent: true,
        );
      }
    } else {
      if (_stage == _QuickDropStage.dragging) {
        _hideTimer?.cancel();
        _hideTimer = Timer(const Duration(milliseconds: 240), () {
          if (!mounted) return;
          if (_stage == _QuickDropStage.dragging && _items.isEmpty) {
            _resetToIdle();
          }
        });
      }
    }
  }

  double _calcConfirmHeight() {
    final listHeight = (_items.length * 42.0).clamp(48.0, 172.0);
    final noticeExtra = _noticeMessage != null ? 24.0 : 0.0;
    return 152.0 + listHeight + noticeExtra;
  }

  Future<void> _handleDragDone(DropDoneDetails details) async {
    _hideTimer?.cancel();
    _sentTimer?.cancel();
    if (_isSending) return;
    if (details.files.isEmpty) {
      if (_items.isEmpty) _resetToIdle();
      return;
    }

    final existingPaths = _items.map((e) => e.path).toSet();
    int skippedCount = 0;
    int truncatedCount = 0;

    for (final xfile in details.files) {
      final filePath = xfile.path;
      if (filePath.isEmpty || existingPaths.contains(filePath)) continue;
      if (_items.length >= _maxItems) {
        truncatedCount++;
        continue;
      }
      try {
        final stat = await FileStat.stat(filePath);
        if (stat.type == FileSystemEntityType.notFound) {
          skippedCount++;
          continue;
        }
        final isDir = stat.type == FileSystemEntityType.directory;
        if (!isDir && stat.type != FileSystemEntityType.file) {
          skippedCount++;
          continue;
        }
        final name = xfile.name.isNotEmpty ? xfile.name : p.basename(filePath);
        _items.add(_DroppedItem(
          path: filePath,
          name: name,
          isDir: isDir,
          size: isDir ? 0 : stat.size,
        ));
        existingPaths.add(filePath);
      } catch (e) {
        debugPrint('QuickDrop: stat failed for $filePath: $e');
        skippedCount++;
      }
    }

    if (!mounted) return;
    if (_items.isEmpty) {
      _resetToIdle();
      return;
    }

    await _refreshTargets(preserveSelection: true);
    if (!mounted) return;

    String? notice;
    if (skippedCount > 0 && truncatedCount > 0) {
      notice = '已跳过 $skippedCount 个不可读项，单次最多 $_maxItems 项';
    } else if (skippedCount > 0) {
      notice = '已跳过 $skippedCount 个不存在或不可读的项目';
    } else if (truncatedCount > 0) {
      notice = '单次最多传输 $_maxItems 项，已忽略其余 $truncatedCount 项';
    }

    setState(() {
      _isHovering = false;
      _noticeMessage = notice;
      _stage = _QuickDropStage.confirming;
    });
    RdPlatformChannel.instance.showQuickDropWindow(
      width: _confirmWidth,
      height: _calcConfirmHeight(),
      activate: true,
    );
  }

  void _removeItem(int index) {
    if (_isSending || index < 0 || index >= _items.length) return;
    setState(() {
      _items.removeAt(index);
    });
    if (_items.isEmpty) {
      _resetToIdle();
    } else {
      RdPlatformChannel.instance.showQuickDropWindow(
        width: _confirmWidth,
        height: _calcConfirmHeight(),
        activate: false,
      );
    }
  }

  void _resetToIdle() {
    _hideTimer?.cancel();
    _sentTimer?.cancel();
    setState(() {
      _items.clear();
      _isHovering = false;
      _isSending = false;
      _noticeMessage = null;
      _stage = _QuickDropStage.idle;
    });
    RdPlatformChannel.instance.hideQuickDropWindow();
  }

  Future<void> _confirmTransfer() async {
    if (_isSending) return;
    if (_items.isEmpty) {
      _resetToIdle();
      return;
    }
    final targetId = _selectedTargetId;
    if (targetId == null || targetId <= 0) {
      setState(() {
        _noticeMessage = '没有可用的接收端或文件权限已关闭';
      });
      RdPlatformChannel.instance.showQuickDropWindow(
        width: _confirmWidth,
        height: _calcConfirmHeight(),
        activate: false,
      );
      return;
    }

    setState(() {
      _isSending = true;
      _noticeMessage = null;
    });

    final payload = jsonEncode(_items.map((e) => e.toJson()).toList());
    String errMsg = '';
    try {
      errMsg = await bind.cmSendQuickFileTransfer(
          connId: targetId, itemsJson: payload);
    } catch (e) {
      errMsg = '发送请求失败：$e';
      debugPrint('QuickDrop: cmSendQuickFileTransfer error: $e');
    }
    if (!mounted) return;

    if (errMsg.isNotEmpty) {
      await _refreshTargets(preserveSelection: true);
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _noticeMessage = errMsg;
      });
      RdPlatformChannel.instance.showQuickDropWindow(
        width: _confirmWidth,
        height: _calcConfirmHeight(),
        activate: false,
      );
      return;
    }

    setState(() {
      _items.clear();
      _isHovering = false;
      _isSending = false;
      _noticeMessage = null;
      _stage = _QuickDropStage.sent;
    });
    RdPlatformChannel.instance.showQuickDropWindow(
      width: 240,
      height: 84,
      activate: false,
    );
    _sentTimer?.cancel();
    _sentTimer = Timer(const Duration(milliseconds: 950), () {
      if (!mounted) return;
      if (_stage == _QuickDropStage.sent) {
        _resetToIdle();
      }
    });
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double value = bytes.toDouble();
    int unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return unit == 0
        ? '${value.toInt()} ${units[unit]}'
        : '${value.toStringAsFixed(1)} ${units[unit]}';
  }

  int get _totalFileSize =>
      _items.fold<int>(0, (sum, item) => sum + (item.isDir ? 0 : item.size));

  bool get _hasAnyDir => _items.any((item) => item.isDir);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDragging = _stage == _QuickDropStage.dragging;
    final transparentDrag = isDragging && Platform.isMacOS;
    final bgColor = isDark
        ? Color.fromRGBO(28, 31, 38, transparentDrag ? 0.12 : 0.96)
        : Color.fromRGBO(250, 251, 254, transparentDrag ? 0.12 : 0.97);
    const accentColor = Color(0xFF2563EB);
    final borderColor = _isHovering
        ? accentColor
        : (isDark
            ? const Color.fromRGBO(148, 163, 184, 0.35)
            : const Color.fromRGBO(100, 116, 139, 0.3));
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subTextColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: DropTarget(
        onDragDone: _handleDragDone,
        onDragEntered: (_) {
          _hideTimer?.cancel();
          if (mounted) {
            setState(() {
              _isHovering = true;
            });
          }
        },
        onDragExited: (_) {
          if (mounted) {
            setState(() {
              _isHovering = false;
            });
          }
        },
        child: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: BoxDecoration(
            color: _isHovering
                ? (isDark
                    ? Color.fromRGBO(30, 58, 138, transparentDrag ? 0.18 : 0.94)
                    : Color.fromRGBO(239, 246, 255, transparentDrag ? 0.18 : 0.98))
                : bgColor,
            borderRadius: BorderRadius.circular(14),
            border: isDragging
                ? null
                : Border.all(
                    color: borderColor,
                    width: _isHovering ? 2.0 : 1.2,
                  ),
            boxShadow: [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, transparentDrag ? 0.05 : 0.24),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: _buildStageContent(
            isDark: isDark,
            accentColor: accentColor,
            textColor: textColor,
            subTextColor: subTextColor,
          ),
        ),
      ),
    );
  }

  Widget _buildTargetRow({
    required bool isDark,
    required Color textColor,
    required Color subTextColor,
  }) {
    if (_targets.isEmpty) {
      return const Text(
        '当前无可用接收端或文件权限已关闭',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: Color(0xFFDC2626), fontSize: 11.5),
      );
    }
    if (_targets.length == 1 && _selectedTargetId == _targets.first.id) {
      return Text(
        '接收端：${_targets.first.displayLabel}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: subTextColor, fontSize: 11.5),
      );
    }
    return Row(
      children: [
        Text('接收端：', style: TextStyle(color: subTextColor, fontSize: 11.5)),
        Expanded(
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: _selectedTargetId,
              hint: Text(
                '请选择接收端',
                style: TextStyle(color: subTextColor, fontSize: 11.5),
              ),
              isDense: true,
              isExpanded: true,
              dropdownColor:
                  isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF),
              style: TextStyle(color: textColor, fontSize: 12),
              items: _targets
                  .map((t) => DropdownMenuItem<int>(
                        value: t.id,
                        child: Text(
                          t.displayLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ))
                  .toList(),
              onChanged: _isSending
                  ? null
                  : (val) {
                      setState(() {
                        _selectedTargetId = val;
                      });
                    },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStageContent({
    required bool isDark,
    required Color accentColor,
    required Color textColor,
    required Color subTextColor,
  }) {
    if (_stage == _QuickDropStage.sent) {
      return Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.check_circle_rounded,
                color: Color(0xFF16A34A), size: 24),
            const SizedBox(width: 8),
            Text(
              '传输请求已发送',
              style: TextStyle(
                color: textColor,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    if (_stage == _QuickDropStage.confirming) {
      final sizeLabel = _hasAnyDir
          ? (_totalFileSize > 0
              ? '${_formatBytes(_totalFileSize)} + 文件夹'
              : '包含文件夹')
          : _formatBytes(_totalFileSize);
      final canSend = !_isSending &&
          _items.isNotEmpty &&
          _selectedTargetId != null &&
          _targets.isNotEmpty;

      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.file_upload_rounded, color: accentColor, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '传回本机 (${_items.length} 项 · $sizeLabel)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _isSending ? null : _resetToIdle,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(Icons.close_rounded,
                        size: 16, color: subTextColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _buildTargetRow(
              isDark: isDark,
              textColor: textColor,
              subTextColor: subTextColor,
            ),
            if (_noticeMessage != null) ...[
              const SizedBox(height: 4),
              Text(
                _noticeMessage!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFFDC2626),
                  fontSize: 11,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color.fromRGBO(15, 23, 42, 0.55)
                      : const Color.fromRGBO(241, 245, 249, 0.85),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ListView.separated(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => Divider(
                    height: 1,
                    color: isDark
                        ? const Color.fromRGBO(255, 255, 255, 0.06)
                        : const Color.fromRGBO(0, 0, 0, 0.06),
                  ),
                  itemBuilder: (context, index) {
                    final item = _items[index];
                    return SizedBox(
                      height: 38,
                      child: Row(
                        children: [
                          Icon(
                            item.isDir
                                ? Icons.folder_rounded
                                : Icons.insert_drive_file_rounded,
                            size: 16,
                            color: item.isDir
                                ? const Color(0xFFF59E0B)
                                : accentColor,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: textColor,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            item.isDir ? '文件夹' : _formatBytes(item.size),
                            style: TextStyle(
                              color: subTextColor,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: _isSending ? null : () => _removeItem(index),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(Icons.close,
                                  size: 14, color: subTextColor),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _isSending ? null : _resetToIdle,
                  style: TextButton.styleFrom(
                    foregroundColor: subTextColor,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Text('取消', style: TextStyle(fontSize: 13)),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: canSend ? _confirmTransfer : null,
                  icon: _isSending
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.send_rounded, size: 15),
                  label: Text(_isSending ? '发送中...' : '确认传输',
                      style: const TextStyle(fontSize: 13)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    minimumSize: const Size(0, 32),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: _isHovering
                  ? accentColor
                  : const Color.fromRGBO(37, 99, 235, 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.file_upload_rounded,
              size: 22,
              color: _isHovering ? Colors.white : accentColor,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _isHovering ? '松开鼠标以选择传输' : '拖放到此处传回本机',
            style: TextStyle(
              color: textColor,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '支持文件与文件夹，松手后确认',
            style: TextStyle(
              color: subTextColor,
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }
}
