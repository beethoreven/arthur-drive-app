import 'dart:async';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../config.dart';
import '../services/files.dart';
import '../widgets/common.dart';
import 'account_screen.dart';
import 'preview_screen.dart';
import 'transfers_screen.dart';

enum SortBy { name, mtime, size, type }

/// 一個資料夾的內容：瀏覽、預覽、下載、上傳、新增資料夾、改名、搬移、刪除（照權限）。
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key, required this.space, required this.path, this.isRoot = false});

  final Space space;
  final String path;

  /// 首頁本身（只有一個空間時直接打開它）：返回鍵不離開。
  final bool isRoot;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  Listing? _listing;
  Object? _error;
  bool _loading = true;
  // 每次重新讀清單加一；比較慢回來的舊回應不能蓋掉新的。
  int _generation = 0;
  SortBy _sort = SortBy.name;
  bool _descending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.of(context, listen: false);
    final generation = ++_generation;
    setState(() => _loading = true);
    try {
      final listing = await state.client.list(widget.space.id, widget.path);
      state.clearOffline();
      if (!mounted || generation != _generation) return;
      setState(() {
        _listing = listing;
        _error = null;
        _loading = false;
      });
    } on Object catch (e) {
      if (e is OfflineException) state.reportOffline(e);
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Role get _role => _listing?.role ?? widget.space.role;

  String get _title => widget.path.isEmpty ? widget.space.name : baseName(widget.path);

  List<Entry> get _sorted {
    final entries = List<Entry>.of(_listing?.entries ?? const []);
    int byField(Entry a, Entry b) => switch (_sort) {
          SortBy.name => naturalCompare(a.name, b.name),
          SortBy.mtime => (a.mtime ?? DateTime(0)).compareTo(b.mtime ?? DateTime(0)),
          SortBy.size => (a.size ?? -1).compareTo(b.size ?? -1),
          SortBy.type => a.typeName.compareTo(b.typeName),
        };
    entries.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1; // 資料夾一律在前面
      final c = byField(a, b);
      return _descending ? -c : (c == 0 ? naturalCompare(a.name, b.name) : c);
    });
    return entries;
  }

  // ------------------------------------------------------------ 動作

  void _open(Entry entry) {
    if (entry.isDir) {
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => BrowserScreen(space: widget.space, path: entry.path)));
    } else if (entry.preview != null && entry.preview != PreviewKind.video) {
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PreviewScreen(space: widget.space, entry: entry)));
    } else {
      _showActions(entry);
    }
  }

  Future<void> _download(Entry entry) async {
    final state = AppScope.of(context, listen: false);
    final folder = await downloadFolder(chosen: state.downloadDir);
    final target = await uniquePath(folder, entry.name);
    state.queue.addDownload(
      space: widget.space.id,
      spaceName: widget.space.name,
      remotePath: entry.path,
      localPath: target,
      link: state.linkCode,
    );
    if (mounted) showSnack(context, '已加入下載：${entry.name}');
  }

  Future<void> _upload({bool folder = false}) async {
    final state = AppScope.of(context, listen: false);
    final picked = folder ? await pickFolder() : await pickFiles();
    if (picked.isEmpty || !mounted) return;
    // 同名的檔案：先問一次要不要覆蓋（覆蓋時舊的進垃圾桶，擁有者可以救回）。
    final existing = {for (final e in _listing?.entries ?? const <Entry>[]) e.name};
    final clashes = picked.where((p) => !p.relativePath.contains('/') && existing.contains(p.relativePath)).toList();
    var overwrite = false;
    if (clashes.isNotEmpty) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('已經有同名的檔案'),
          content: Text('${clashes.map((c) => c.relativePath).take(5).join('、')}${clashes.length > 5 ? ' 等 ${clashes.length} 個' : ''}'
              ' 已經在這個資料夾裡。要覆蓋嗎？（舊的會進垃圾桶）'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('跳過同名的')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('覆蓋')),
          ],
        ),
      );
      if (choice == null) return;
      overwrite = choice;
    }
    var added = 0;
    for (final item in picked) {
      final clash = clashes.contains(item);
      if (clash && !overwrite) continue;
      state.queue.addUpload(
        space: widget.space.id,
        spaceName: widget.space.name,
        remotePath: joinPath(widget.path, item.relativePath),
        localPath: item.localPath,
        link: state.linkCode,
        overwrite: clash,
      );
      added++;
    }
    if (mounted && added > 0) showSnack(context, '已加入上傳：$added 個檔案');
    unawaited(_refreshWhenUploaded());
  }

  /// 這個資料夾的上傳完成時重新整理清單。
  Future<void> _refreshWhenUploaded() async {
    final state = AppScope.of(context, listen: false);
    await for (final jobs in state.queue.changes) {
      final mine = jobs.where((j) => j.kind == JobKind.upload && j.space == widget.space.id && parentPath(j.remotePath) == widget.path);
      if (mine.every((j) => j.state.finished)) {
        if (mounted) unawaited(_load());
        return;
      }
    }
  }

  Future<void> _newFolder() async {
    final state = AppScope.of(context, listen: false);
    final name = await askText(context, '新增資料夾', hint: '資料夾名稱', validate: (v) => checkName(normalizeName(v)));
    if (name == null || !mounted) return;
    final ok = await guarded(context, () => state.client.mkdir(widget.space.id, joinPath(widget.path, normalizeName(name))));
    if (ok != null) unawaited(_load());
  }

  Future<void> _rename(Entry entry) async {
    final state = AppScope.of(context, listen: false);
    final name = await askText(context, '改名', initial: entry.name, validate: (v) => checkName(normalizeName(v)));
    if (name == null || name == entry.name || !mounted) return;
    final ok = await guarded(context, () => state.client.rename(widget.space.id, entry.path, name));
    if (ok != null) unawaited(_load());
  }

  Future<void> _move(Entry entry) async {
    final state = AppScope.of(context, listen: false);
    final target = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => FolderPicker(space: widget.space, start: parentPath(entry.path), moving: entry.path)),
    );
    if (target == null || target == parentPath(entry.path) || !mounted) return;
    final ok = await guarded(context, () => state.client.move(widget.space.id, entry.path, target));
    if (ok != null) {
      unawaited(_load());
      if (mounted) showSnack(context, '已搬到 /${target.isEmpty ? '' : target}');
    }
  }

  Future<void> _delete(Entry entry) async {
    final state = AppScope.of(context, listen: false);
    final what = entry.isDir ? '資料夾「${entry.name}」和裡面所有的東西' : '「${entry.name}」';
    final ok = await confirm(context, '刪除', '要刪除$what嗎？\n刪除的東西會進阿舍雲的垃圾桶，擁有者可以救回。',
        ok: '刪除', destructive: true);
    if (!ok || !mounted) return;
    final done = await guarded(context, () async {
      await state.client.delete(widget.space.id, entry.path);
      return true;
    });
    if (done != null) unawaited(_load());
  }

  Future<void> _copyLink(Entry? entry) async {
    final state = AppScope.of(context, listen: false);
    final route = DriveRoute(
      link: state.linkCode,
      space: state.linkCode == null ? widget.space.id : null,
      path: entry?.path ?? widget.path,
    );
    await Clipboard.setData(ClipboardData(text: '$webUrl#${route.toFragment()}'));
    if (mounted) showSnack(context, '已複製網址');
  }

  void _showActions(Entry entry) {
    final role = _role;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(entry.name, maxLines: 2), subtitle: Text(_describe(entry))),
            const Divider(height: 1),
            if (!entry.isDir && entry.preview != null && entry.preview != PreviewKind.video)
              _action(context, Icons.visibility_outlined, '預覽', () => _open(entry)),
            if (!entry.isDir) _action(context, Icons.download_outlined, '下載', () => _download(entry)),
            if (entry.isDir) _action(context, Icons.folder_open, '打開', () => _open(entry)),
            _action(context, Icons.link, '複製網址', () => _copyLink(entry)),
            if (role.canManage) _action(context, Icons.drive_file_rename_outline, '改名', () => _rename(entry)),
            if (role.canManage) _action(context, Icons.drive_file_move_outline, '搬到…', () => _move(entry)),
            if (role.canWrite) _action(context, Icons.delete_outline, '刪除', () => _delete(entry), destructive: true),
          ],
        ),
      ),
    );
  }

  Widget _action(BuildContext sheet, IconData icon, String label, VoidCallback onTap, {bool destructive = false}) {
    final color = destructive ? Theme.of(sheet).colorScheme.error : null;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: () {
        Navigator.pop(sheet);
        onTap();
      },
    );
  }

  String _describe(Entry entry) {
    final parts = <String>[
      entry.typeName.isNotEmpty ? entry.typeName : (entry.isDir ? '資料夾' : '檔案'),
      if (entry.size != null) formatBytes(entry.size!),
      if (entry.mtime != null) formatDate(entry.mtime),
    ];
    return parts.join('・');
  }

  // ------------------------------------------------------------ 畫面

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final role = _role;
    final canUpload = role.canWrite && (_listing?.isDir ?? !widget.space.isFile);
    return PopScope(
      canPop: !widget.isRoot,
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_title, overflow: TextOverflow.ellipsis),
              if (widget.path.isNotEmpty)
                Text('${widget.space.name}／${widget.path}',
                    style: Theme.of(context).textTheme.bodySmall, overflow: TextOverflow.ellipsis),
            ],
          ),
          actions: [
            PopupMenuButton<Object>(
              tooltip: '排序',
              icon: const Icon(Icons.sort),
              onSelected: (value) => setState(() {
                if (value is SortBy) {
                  if (_sort == value) {
                    _descending = !_descending;
                  } else {
                    _sort = value;
                    _descending = value == SortBy.mtime || value == SortBy.size;
                  }
                }
              }),
              itemBuilder: (_) => [
                for (final (value, label) in [
                  (SortBy.name, '名稱'),
                  (SortBy.mtime, '修改時間'),
                  (SortBy.size, '大小'),
                  (SortBy.type, '類型'),
                ])
                  CheckedPopupMenuItem(value: value, checked: _sort == value, child: Text(label + (_sort == value ? (_descending ? ' ▼' : ' ▲') : ''))),
              ],
            ),
            const TransfersButton(),
            if (widget.isRoot) const AccountButton(),
          ],
        ),
        body: Column(
          children: [
            OfflineBanner(onRetry: _load),
            if (state.link != null) _LinkBar(onLeave: state.session != null || state.linkCode != null ? state.leaveLink : null),
            if (_listing?.quota != null) _QuotaBar(quota: _listing!.quota!),
            Expanded(child: _content()),
          ],
        ),
        floatingActionButton: canUpload
            ? FloatingActionButton.extended(
                onPressed: () => _showAddMenu(role),
                icon: const Icon(Icons.add),
                label: const Text('新增'),
              )
            : null,
      ),
    );
  }

  void _showAddMenu(Role role) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _action(sheet, Icons.upload_file, '上傳檔案', () => _upload()),
            if (isDesktop) _action(sheet, Icons.drive_folder_upload, '上傳資料夾', () => _upload(folder: true)),
            if (role.canManage) _action(sheet, Icons.create_new_folder_outlined, '新增資料夾', _newFolder),
          ],
        ),
      ),
    );
  }

  Widget _content() {
    if (_loading && _listing == null) return const Center(child: CircularProgressIndicator());
    if (_error != null && _listing == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(describeError(_error!), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('重試')),
          ]),
        ),
      );
    }
    final listing = _listing!;
    if (!listing.isDir && listing.file != null) {
      // 只分享了一個檔案。
      final file = listing.file!;
      return ListView(children: [
        ListTile(leading: Icon(iconFor(file)), title: Text(file.name), subtitle: Text(_describe(file)), onTap: () => _open(file)),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(spacing: 12, children: [
            if (file.preview != null) FilledButton.icon(onPressed: () => _open(file), icon: const Icon(Icons.visibility_outlined), label: const Text('預覽')),
            OutlinedButton.icon(onPressed: () => _download(file), icon: const Icon(Icons.download_outlined), label: const Text('下載')),
          ]),
        ),
      ]);
    }
    final entries = _sorted;
    return RefreshIndicator(
      onRefresh: _load,
      child: entries.isEmpty
          ? ListView(children: const [SizedBox(height: 120), Center(child: Text('這個資料夾是空的'))])
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: entries.length,
              itemBuilder: (context, i) {
                final entry = entries[i];
                return ListTile(
                  leading: Icon(iconFor(entry), color: entry.isDir ? Theme.of(context).colorScheme.primary : null),
                  title: Text(entry.name, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_describe(entry), overflow: TextOverflow.ellipsis),
                  trailing: IconButton(icon: const Icon(Icons.more_vert), tooltip: '更多', onPressed: () => _showActions(entry)),
                  onTap: () => _open(entry),
                  onLongPress: () => _showActions(entry),
                );
              },
            ),
    );
  }
}

class _LinkBar extends StatelessWidget {
  const _LinkBar({this.onLeave});
  final VoidCallback? onLeave;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final link = state.link!;
    final text = link.access == 'signed_in' ? '不公開連結${link.email == null ? '' : '（${link.email}）'}' : '公開連結';
    return Material(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.link),
        title: Text('經由$text・${link.role.label}'),
        trailing: onLeave == null ? null : TextButton(onPressed: onLeave, child: const Text('離開')),
      ),
    );
  }
}

class _QuotaBar extends StatelessWidget {
  const _QuotaBar({required this.quota});
  final Quota quota;

  @override
  Widget build(BuildContext context) {
    final fraction = quota.limit <= 0 ? 0.0 : (quota.used / quota.limit).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('這個資料夾的空間：${formatBytes(quota.used)} / ${formatBytes(quota.limit)}', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: fraction),
      ]),
    );
  }
}

/// 選一個資料夾（搬移的目的地）。
class FolderPicker extends StatefulWidget {
  const FolderPicker({super.key, required this.space, required this.start, required this.moving});
  final Space space;
  final String start;

  /// 正在搬的項目（不能搬進它自己裡面）。
  final String moving;

  @override
  State<FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<FolderPicker> {
  late String _path = widget.start;
  List<Entry>? _folders;
  Object? _error;
  // 切換資料夾時加一：慢回來的上一個資料夾的清單不能顯示在新的位置。
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _folders = null;
      _error = null;
    });
    try {
      final listing = await AppScope.of(context, listen: false).client.list(widget.space.id, _path);
      if (mounted && generation == _generation) {
        setState(() => _folders = listing.entries.where((e) => e.isDir && e.path != widget.moving).toList());
      }
    } on Object catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('搬到：/${_path.isEmpty ? '' : _path}'),
        leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
      ),
      body: _error != null
          ? Center(child: Text(describeError(_error!)))
          : _folders == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(children: [
                  if (_path.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.arrow_upward),
                      title: const Text('上一層'),
                      onTap: () {
                        _path = parentPath(_path);
                        _load();
                      },
                    ),
                  for (final folder in _folders!)
                    ListTile(
                      leading: const Icon(Icons.folder),
                      title: Text(folder.name),
                      onTap: () {
                        _path = folder.path;
                        _load();
                      },
                    ),
                ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(onPressed: () => Navigator.pop(context, _path), child: const Text('搬到這裡')),
        ),
      ),
    );
  }
}
