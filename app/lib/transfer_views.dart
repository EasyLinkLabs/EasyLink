import 'package:file_selector/file_selector.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'inbox.dart' show FileThumbnail;
import 'device_settings.dart';
import 'motion_photos.dart';
import 'motion_view.dart';
import 'strings.dart';
import 'transfer.dart';
import 'v2.dart';

const _maxWidth = 520.0;

/// Keep the decision within reach even when the batch has hundreds of files.
class TransferReview extends StatelessWidget {
  const TransferReview({
    super.key,
    required this.name,
    required this.kind,
    required this.files,
    required this.pin,
    required this.approve,
    required this.decline,
    this.selections,
    this.motion,
    this.motionMessage,
    this.destination,
    this.changeFolder,
    this.warning,
    this.retry = false,
    this.trusted = false,
  });
  final String name, kind;
  final List<XFile>? selections;
  final List<MotionPhoto?>? motion;
  final String? pin, destination, motionMessage;
  final List<({String name, int size})> files;
  final VoidCallback? approve, decline, changeFolder;
  final Widget? warning;
  final bool retry, trusted;

  Widget _motionBadge(BuildContext context, MotionPhoto photo) {
    final label = photo.staged
        ? motionFormats[photo.format]
        : motionMessage == null
        ? null
        : '保留原件';
    if (label == null) return MotionBadge(photo);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        MotionBadge(photo),
        Text(tr(label), style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final incoming = destination != null;
    final c = Theme.of(context).colorScheme;
    final total = files.fold<int>(0, (a, f) => a + f.size);
    final compact = MediaQuery.sizeOf(context).height < 590;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        centerTitle: true,
        title: Text(
          incoming ? tr('收到文件请求') : tr('确认发送'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        actions: [
          if (pin != null)
            IconButton(
              tooltip: tr('核对设备指纹'),
              icon: Icon(
                trusted ? Icons.verified_user_outlined : Icons.fingerprint,
                color: trusted ? c.primary : c.onSurfaceVariant,
              ),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  scrollable: true,
                  title: Text(name),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(tr('请在对方的「设置 → 高级选项 → 文件传输身份」中核对指纹。')),
                      PinText(pin!),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(tr('关闭')),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxWidth),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Column(
                children: [
                  Expanded(
                    child: ListView.builder(
                      key: ValueKey(name),
                      padding: EdgeInsets.only(
                        top: compact ? 6 : 32,
                        bottom: 12,
                      ),
                      itemCount: files.length + 1,
                      itemBuilder: (ctx, index) {
                        if (index == 0) {
                          return Column(
                            children: [
                              Portrait(
                                name,
                                kind: kind,
                                size: compact ? 68 : 108,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                name,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (files.length > 1)
                                Text(
                                  tr('{0} 个文件 · {1}', [
                                    files.length,
                                    sizeLabel(total),
                                  ]),
                                  style: TextStyle(color: c.onSurfaceVariant),
                                ),
                              ?warning,
                              if (motionMessage != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Text(
                                    motionMessage!,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              if (pin == null)
                                Text(
                                  tr('对方未提供设备指纹，请仅接收来自可信设备的文件。'),
                                  style: TextStyle(color: c.error),
                                ),
                              if (retry)
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Text(
                                    tr('仅重传未确认的文件，可能产生副本。'),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              SizedBox(height: compact ? 16 : 32),
                            ],
                          );
                        }
                        final file = files[index - 1];
                        final photo = motion?[index - 1];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: c.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Row(
                            children: [
                              FileThumbnail(
                                name: file.name,
                                size: file.size,
                                selection: incoming
                                    ? null
                                    : selections?[index - 1],
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      file.name,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      sizeLabel(file.size),
                                      style: TextStyle(
                                        color: c.onSurfaceVariant,
                                      ),
                                    ),
                                    if (photo != null)
                                      _motionBadge(context, photo),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  if (destination != null)
                    TextButton.icon(
                      onPressed: changeFolder,
                      style: TextButton.styleFrom(
                        disabledForegroundColor: c.onSurfaceVariant,
                      ),
                      icon: const Icon(Icons.folder_outlined, size: 18),
                      label: Text(
                        destination!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 20),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: decline,
                            child: Text(incoming ? tr('拒绝') : tr('取消')),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: approve,
                            child: Text(
                              incoming ? tr('接收文件') : tr('发送'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TransferActivity extends StatelessWidget {
  const TransferActivity({
    super.key,
    required this.task,
    required this.send,
    required this.collapse,
  });
  final Transfer task;
  final bool send;
  final VoidCallback collapse;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final progress = task.progress;
    final fraction = progress?.fraction;
    final compact = MediaQuery.sizeOf(context).height < 560;
    final phase = progress?.phase == 'hash'
        ? tr('正在检查文件')
        : send
        ? tr('正在发送')
        : tr('正在接收');
    final status = task.cancelling || progress == null || progress.name.isEmpty
        ? task.status
        : progress.name;
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(
          phase,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        leading: IconButton(
          tooltip: tr('收起进度页'),
          onPressed: collapse,
          icon: const Icon(Icons.keyboard_arrow_down),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxWidth),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox.square(
                              dimension: compact ? 108 : 172,
                              child: Stack(
                                alignment: Alignment.center,
                                fit: StackFit.expand,
                                children: [
                                  CircularProgressIndicator(
                                    value: fraction,
                                    strokeWidth: 9,
                                    strokeCap: StrokeCap.round,
                                    backgroundColor: c.primaryContainer,
                                    semanticsLabel: phase,
                                  ),
                                  Center(
                                    child: fraction == null
                                        ? Glyph(
                                            send ? 'upload' : 'download',
                                            size: 46,
                                          )
                                        : Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Text(
                                                '${(fraction * 100).floor()}%',
                                                textDirection:
                                                    TextDirection.ltr,
                                                style: const TextStyle(
                                                  fontSize: 38,
                                                  fontWeight: FontWeight.w700,
                                                  fontFeatures: [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(height: compact ? 20 : 36),
                            if (status != null)
                              Text(
                                status,
                                textAlign: TextAlign.center,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (progress != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                '${sizeLabel(progress.bytes)} / ${sizeLabel(progress.total)}',
                                textAlign: TextAlign.center,
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              if (progress.phase != 'hash' &&
                                  progress.count > 1)
                                Text(
                                  tr('已完成 {0}/{1} 个', [
                                    task.completedFiles,
                                    progress.count,
                                  ]),
                                  textAlign: TextAlign.center,
                                ),
                              const SizedBox(height: 6),
                              Text(
                                progress.detail ?? ' ',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: c.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: FilledButton.tonal(
                            onPressed: task.cancelling
                                ? null
                                : task.cancelTransfer,
                            child: Text(
                              send ? tr('取消发送') : tr('取消接收'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
