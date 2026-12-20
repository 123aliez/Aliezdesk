import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../models/quick_file_transfer_model.dart';

class QuickTransferProgressOverlay extends StatelessWidget {
  final QuickFileTransferModel model;

  const QuickTransferProgressOverlay({Key? key, required this.model})
      : super(key: key);

  static String _formatBytes(int bytes) {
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

  static String _formatSpeed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '';
    return '${_formatBytes(bytesPerSec.round())}/s';
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!model.panelVisible.value || model.tasks.isEmpty) {
        return const SizedBox.shrink();
      }
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final bgColor = isDark
          ? const Color.fromRGBO(24, 27, 34, 0.95)
          : const Color.fromRGBO(255, 255, 255, 0.96);
      final borderColor = isDark
          ? const Color.fromRGBO(148, 163, 184, 0.25)
          : const Color.fromRGBO(148, 163, 184, 0.35);
      final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
      final subTextColor =
          isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
      const accentColor = Color(0xFF2563EB);
      const successColor = Color(0xFF16A34A);
      const errorColor = Color(0xFFDC2626);
      const warnColor = Color(0xFFF59E0B);

      final tasks = model.tasks;
      final activeCount = tasks.where((t) => t.isActive).length;
      final doneCount =
          tasks.where((t) => t.status == QuickTransferStatus.done).length;
      final errorCount =
          tasks.where((t) => t.status == QuickTransferStatus.error).length;
      final cancelledCount =
          tasks.where((t) => t.status == QuickTransferStatus.cancelled).length;
      final collapsed = model.panelCollapsed.value;

      Widget statusIcon;
      String headerTitle;
      if (activeCount > 0) {
        statusIcon = const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: accentColor,
          ),
        );
        headerTitle = '正在接收 ($doneCount/${tasks.length})';
      } else if (errorCount > 0 && doneCount == 0) {
        statusIcon = const Icon(
          Icons.error_rounded,
          size: 18,
          color: errorColor,
        );
        headerTitle = '接收失败 ($errorCount)';
      } else if (errorCount > 0) {
        statusIcon = const Icon(
          Icons.warning_amber_rounded,
          size: 18,
          color: warnColor,
        );
        headerTitle = '完成 $doneCount · 失败 $errorCount';
      } else if (doneCount == 0 && cancelledCount > 0) {
        statusIcon = Icon(
          Icons.cancel_rounded,
          size: 18,
          color: subTextColor,
        );
        headerTitle = '已取消 ($cancelledCount)';
      } else {
        statusIcon = const Icon(
          Icons.check_circle_rounded,
          size: 18,
          color: successColor,
        );
        headerTitle = '接收完成 ($doneCount/${tasks.length})';
      }

      return Positioned(
        left: 16,
        bottom: 16,
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: collapsed ? 280 : 356,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor, width: 1),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, 0.28),
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(
                    children: [
                      statusIcon,
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          headerTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: textColor,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => model.openDownloadFolder(),
                        icon: const Icon(Icons.folder_open_rounded, size: 15),
                        label:
                            const Text('打开目录', style: TextStyle(fontSize: 12)),
                        style: TextButton.styleFrom(
                          foregroundColor: accentColor,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => model.panelCollapsed.value = !collapsed,
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            collapsed
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 18,
                            color: subTextColor,
                          ),
                        ),
                      ),
                      if (activeCount == 0)
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: model.dismissPanel,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: subTextColor,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (!collapsed) ...[
                  Divider(height: 1, color: borderColor),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      itemCount: tasks.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final task = tasks[index];
                        return _buildTaskRow(
                          task: task,
                          isDark: isDark,
                          textColor: textColor,
                          subTextColor: subTextColor,
                          accentColor: accentColor,
                          successColor: successColor,
                          errorColor: errorColor,
                        );
                      },
                    ),
                  ),
                  Divider(height: 1, color: borderColor),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            QuickFileTransferModel
                                .getDefaultDownloadDirDisplay(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: subTextColor,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        if (doneCount > 0 ||
                            errorCount > 0 ||
                            cancelledCount > 0)
                          TextButton(
                            onPressed: model.clearFinished,
                            style: TextButton.styleFrom(
                              foregroundColor: subTextColor,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              minimumSize: const Size(0, 24),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('清除记录',
                                style: TextStyle(fontSize: 11)),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _buildTaskRow({
    required QuickTransferTask task,
    required bool isDark,
    required Color textColor,
    required Color subTextColor,
    required Color accentColor,
    required Color successColor,
    required Color errorColor,
  }) {
    String subtitle;
    Color statusColor = subTextColor;
    switch (task.status) {
      case QuickTransferStatus.pending:
        subtitle = '等待连接...';
        break;
      case QuickTransferStatus.transferring:
        final speedStr = _formatSpeed(task.speed);
        final sizeStr = task.totalSize > 0
            ? '${_formatBytes(task.finishedSize)} / ${_formatBytes(task.totalSize)}'
            : _formatBytes(task.finishedSize);
        subtitle = speedStr.isEmpty ? sizeStr : '$sizeStr · $speedStr';
        break;
      case QuickTransferStatus.done:
        if (!task.isDir && task.skippedCount > 0) {
          subtitle = '已跳过（目标文件已存在）';
          statusColor = const Color(0xFFF59E0B);
        } else if (task.isDir && task.skippedCount > 0) {
          subtitle = '已完成（跳过 ${task.skippedCount} 个冲突文件）';
          statusColor = const Color(0xFFF59E0B);
        } else {
          subtitle = task.totalSize > 0
              ? '已完成 · ${_formatBytes(task.totalSize)}'
              : '已完成';
          statusColor = successColor;
        }
        break;
      case QuickTransferStatus.error:
        subtitle = task.errorMessage ?? '传输失败';
        statusColor = errorColor;
        break;
      case QuickTransferStatus.cancelled:
        subtitle = '已取消';
        break;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              task.isDir
                  ? Icons.folder_rounded
                  : Icons.insert_drive_file_rounded,
              size: 16,
              color: task.isDir ? const Color(0xFFF59E0B) : accentColor,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            if (task.isActive)
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => model.cancelTask(task.actId),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.close, size: 15, color: subTextColor),
                ),
              )
            else if (task.status == QuickTransferStatus.done &&
                task.localPath.isNotEmpty &&
                (task.isDir || task.skippedCount == 0))
              Tooltip(
                message: '在文件夹中显示',
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => model.openDownloadFolder(
                      highlightFilePath: task.localPath),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.launch_rounded,
                        size: 15, color: accentColor),
                  ),
                ),
              ),
          ],
        ),
        if (task.isActive) ...[
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              minHeight: 4,
              value: task.status == QuickTransferStatus.transferring &&
                      task.totalSize > 0
                  ? task.progress
                  : null,
              backgroundColor: isDark
                  ? const Color.fromRGBO(255, 255, 255, 0.1)
                  : const Color.fromRGBO(15, 23, 42, 0.08),
              valueColor: AlwaysStoppedAnimation<Color>(accentColor),
            ),
          ),
        ],
      ],
    );
  }
}
