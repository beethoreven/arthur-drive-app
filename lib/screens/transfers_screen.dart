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
      JobState.waitingForAccount => job.message ?? '等原本的帳號登入後繼續',
      JobState.failed => job.message ?? '失敗',
      JobState.done => upload ? (job.result == 'unchanged' ? '完成（內容一樣，沒有變動）' : '完成') : '已下載',
      JobState.cancelled => job.message ?? '已取消',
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

/// 目前畫面上的小進度條：有上傳在進行時，所有上傳合成一條總進度（「上傳中 2 / 5」），點它打開「傳輸」頁。
/// 這一批全部結束（成功、失敗或取消）就收起來，下次上傳重新算。排進佇列之前檢查同名檔案時，顯示檢查到第幾個。
/// 這一批記在 [Uploads]（不是各頁自己記），每一頁看到的都是同一批。
class UploadProgressStrip extends StatelessWidget {
  const UploadProgressStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final uploadsState = state.uploads;
    return ListenableBuilder(
      listenable: uploadsState,
      builder: (context, _) => StreamBuilder<List<TransferJob>>(
      stream: state.queue.changes,
      initialData: state.queue.jobs,
      builder: (context, snapshot) {
        final theme = Theme.of(context);
        final checking = uploadsState.checking;
        if (checking != null) {
          return Material(
            color: theme.colorScheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Icon(Icons.upload, size: 16, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(child: Text('檢查同名檔案 ${checking.done} / ${checking.total}', style: theme.textTheme.bodySmall)),
                ]),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    minHeight: 3,
                    value: checking.total > 0 ? checking.done / checking.total : null,
                  ),
                ),
              ]),
            ),
          );
        }
        final batchIds = uploadsState.stripBatch;
        final uploads = (snapshot.data ?? const <TransferJob>[]).where((j) => j.kind == JobKind.upload).toList();
        // 等別的帳號登入的不算進這一批：現在登入的人看不到它們會動，進度條不要一直掛著。
        final active = uploads.where((j) => !j.state.finished && j.state != JobState.waitingForAccount).toList();
        if (active.isEmpty) {
          batchIds.clear();
          return const SizedBox.shrink();
        }
        batchIds.addAll(active.map((j) => j.id));
        final batch = uploads.where((j) => batchIds.contains(j.id)).toList();
        final finished = batch.where((j) => j.state.finished).length;
        final failed = batch.where((j) => j.state == JobState.failed).length;
        var total = 0, done = 0;
        var known = true;
        for (final job in batch) {
          if (job.total < 0) {
            known = false;
            continue;
          }
          total += job.total;
          done += job.state == JobState.done ? job.total : job.done.clamp(0, job.total);
        }
        final waiting = active.every((j) => j.state == JobState.offline || j.state == JobState.needsLogin);
        final label = StringBuffer(waiting ? '等待連線・已完成 $finished / ${batch.length}' : '上傳中 $finished / ${batch.length}');
        if (failed > 0) label.write('・$failed 個失敗');
        return Material(
          color: theme.colorScheme.surfaceContainerHigh,
          child: InkWell(
            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const TransfersScreen())),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Icon(Icons.upload, size: 16, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(child: Text(label.toString(), style: theme.textTheme.bodySmall)),
                  Text('查看', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary)),
                ]),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    minHeight: 3,
                    value: waiting ? 0 : (known && total > 0 ? done / total : null),
                  ),
                ),
              ]),
            ),
          ),
        );
      },
      ),
    );
  }
}
