import 'package:arthur_drive/arthur_drive.dart';
import 'package:material_ui/material_ui.dart';

import '../services/background.dart';
import '../services/files.dart';
import '../widgets/common.dart';

/// 頂端的「傳輸」按鈕：有東西在傳時顯示數量。
class TransfersButton extends StatelessWidget {
  const TransfersButton({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return StreamBuilder<List<TransferJob>>(
      stream: state.queue.changes,
      initialData: state.queue.jobs,
      builder: (context, snapshot) {
        final jobs = snapshot.data ?? const <TransferJob>[];
        final pending = jobs.where((j) => !j.state.finished).length;
        final failed = jobs.where((j) => j.state == JobState.failed).length;
        return IconButton(
          tooltip: '傳輸',
          onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const TransfersScreen())),
          icon: Badge(
            isLabelVisible: pending > 0 || failed > 0,
            backgroundColor: failed > 0 && pending == 0 ? Theme.of(context).colorScheme.error : null,
            label: Text('${pending > 0 ? pending : failed}'),
            child: const Icon(Icons.swap_vert),
          ),
        );
      },
    );
  }
}

/// 上傳與下載的清單：進度、取消、重試、打開下載好的檔案。
class TransfersScreen extends StatelessWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final queue = state.queue;
    return Scaffold(
      appBar: AppBar(
        title: const Text('傳輸'),
        actions: [
          IconButton(tooltip: '現在重試', icon: const Icon(Icons.refresh), onPressed: queue.retryNow),
          IconButton(tooltip: '清掉已結束的', icon: const Icon(Icons.clear_all), onPressed: () async {
            queue.clearFinished();
            await cleanUploadCache({for (final j in queue.jobs) j.localPath});
          }),
        ],
      ),
      body: Column(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: Background.instance.inTray,
            builder: (context, inTray, _) => inTray
                ? const ListTile(leading: Icon(Icons.info_outline), title: Text('視窗關掉後會在系統匣繼續傳，傳完自動結束。'))
                : const SizedBox.shrink(),
          ),
          Expanded(
            child: StreamBuilder<List<TransferJob>>(
              stream: queue.changes,
              initialData: queue.jobs,
              builder: (context, snapshot) {
                final jobs = (snapshot.data ?? const <TransferJob>[]).reversed.toList();
                if (jobs.isEmpty) return const Center(child: Text('沒有傳輸'));
                return ListView.separated(
                  itemCount: jobs.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) => _JobTile(job: jobs[i]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _JobTile extends StatelessWidget {
  const _JobTile({required this.job});
  final TransferJob job;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final upload = job.kind == JobKind.upload;
    final status = switch (job.state) {
      JobState.queued => job.nextTry != null ? '等一下再試（${formatTime(job.nextTry!.toLocal())}）${job.message == null ? '' : '：${job.message}'}' : '排隊中',
      JobState.running => job.message ?? (job.total > 0 ? '${formatBytes(job.done)} / ${formatBytes(job.total)}' : '傳輸中…'),
      JobState.offline => '阿舍雲不在線上，${job.nextTry == null ? '等一下' : formatTime(job.nextTry!.toLocal())}再試',
      JobState.needsLogin => '登入已失效，重新登入後繼續',
      JobState.failed => job.message ?? '失敗',
      JobState.done => upload ? (job.result == 'unchanged' ? '完成（內容一樣，沒有變動）' : '完成') : '已下載',
      JobState.cancelled => '已取消',
    };
    return ListTile(
      leading: Icon(upload ? Icons.upload : Icons.download,
          color: job.state == JobState.failed ? scheme.error : (job.state == JobState.done ? scheme.primary : null)),
      title: Text(job.name, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${job.spaceName}／${job.remotePath}', overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
          if (job.state == JobState.running) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: LinearProgressIndicator(value: job.fraction)),
          Text(status, style: TextStyle(color: job.state == JobState.failed ? scheme.error : null)),
        ],
      ),
      isThreeLine: true,
      trailing: switch (job.state) {
        JobState.done when !upload => IconButton(
            tooltip: '打開',
            icon: const Icon(Icons.open_in_new),
            onPressed: () async {
              final problem = await openLocal(job.localPath);
              if (problem != null && context.mounted) showSnack(context, '打不開：$problem', error: true);
            },
          ),
        JobState.failed || JobState.cancelled => IconButton(tooltip: '重試', icon: const Icon(Icons.replay), onPressed: () => state.queue.retry(job.id)),
        JobState.done => null,
        _ => IconButton(tooltip: '取消', icon: const Icon(Icons.close), onPressed: () => state.queue.cancel(job.id)),
      },
    );
  }
}
