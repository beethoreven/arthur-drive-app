import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../config.dart';
import '../services/files.dart';
import '../services/thumbnails.dart';
import '../widgets/common.dart';
import '../widgets/search.dart';
import 'account_screen.dart';
import 'preview_screen.dart';
import 'transfers_screen.dart';

enum SortBy { name, mtime, size, type }

/// 版面的數字跟網頁（css/style.css）一致：內容最寬 1120 置中，清單包在圓角卡片裡，
/// 寬度 720 以下把類型、時間、大小縮到檔名下面那一行。
const double _maxContentWidth = 1120;
const double _narrowWidth = 720;
const double _typeColumn = 150, _mtimeColumn = 160, _sizeColumn = 96, _moreColumn = 44, _checkColumn = 40;

/// 空間裡的路徑拆成一層一層（空字串＝最上層）。
List<String> splitPath(String path) => path.split('/').where((s) => s.isNotEmpty).toList();

/// 一個動作（⋮ 選單與右鍵選單、手機的底部選單共用同一份）。
class _Act {
  const _Act(this.icon, this.label, this.onTap, {this.destructive = false, this.group = 0});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  /// 不同的組之間畫一條分隔線。
  final int group;
}

RelativeRect rectOfBox(BuildContext context, RenderBox box) {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  return RelativeRect.fromRect(topLeft & box.size, Offset.zero & overlay.size);
}

RelativeRect _pointRect(BuildContext context, Offset global) {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final local = overlay.globalToLocal(global);
  return RelativeRect.fromRect(local & const Size(1, 1), Offset.zero & overlay.size);
}

RelativeRect _centerRect(BuildContext context) {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  return RelativeRect.fromRect(overlay.size.center(Offset.zero) & const Size(1, 1), Offset.zero & overlay.size);
}

/// 桌面：在 at 的位置（⋮、右鍵、按鈕）跳出小選單。手機：精簡的底部選單（開著時呼叫 sheetOpen）。
Future<void> _showActs(
  BuildContext context,
  List<_Act> acts, {
  RelativeRect? at,
  String? title,
  String? subtitle,
  ValueChanged<bool>? sheetOpen,
}) async {
  final theme = Theme.of(context);
  int? chosen;
  if (isDesktop) {
    final items = <PopupMenuEntry<int>>[];
    for (var i = 0; i < acts.length; i++) {
      if (i > 0 && acts[i].group != acts[i - 1].group) items.add(const PopupMenuDivider());
      final act = acts[i];
      final color = act.destructive ? theme.colorScheme.error : null;
      items.add(PopupMenuItem<int>(
        value: i,
        height: 40,
        child: Row(children: [
          Icon(act.icon, size: 20, color: color),
          const SizedBox(width: 12),
          Text(act.label, style: TextStyle(color: color)),
        ]),
      ));
    }
    chosen = await showMenu<int>(context: context, position: at ?? _centerRect(context), items: items);
  } else {
    sheetOpen?.call(true);
    chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                if (subtitle != null) Text(subtitle, style: theme.textTheme.bodySmall),
              ]),
            ),
          for (var i = 0; i < acts.length; i++) ...[
            if (i > 0 && acts[i].group != acts[i - 1].group) const Divider(height: 8, indent: 20, endIndent: 20),
            ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: Icon(acts[i].icon, size: 20, color: acts[i].destructive ? theme.colorScheme.error : null),
              title: Text(acts[i].label, style: TextStyle(color: acts[i].destructive ? theme.colorScheme.error : null)),
              onTap: () => Navigator.pop(sheet, i),
            ),
          ],
          const SizedBox(height: 8),
        ]),
      ),
    );
    sheetOpen?.call(false);
  }
  if (chosen != null && context.mounted) acts[chosen].onTap();
}

/// 一項的動作（清單、搜尋結果、被分享的人最上層的搜尋結果共用），照權限列出；改名、搬移、刪除之後呼叫 onChanged。
class EntryMenu {
  EntryMenu({
    required this.context,
    required this.space,
    required this.role,
    required this.onChanged,
    required this.onOpen,
    this.onOpenFolder,
    this.onDownloadFolder,
    this.sheetOpen,
  });

  final BuildContext context;
  final Space space;
  final Role role;
  final VoidCallback onChanged;

  /// 預覽（檔案）或打開（資料夾）。
  final ValueChanged<Entry> onOpen;

  /// 搜尋結果才有：「打開所在資料夾」。
  final ValueChanged<String>? onOpenFolder;

  /// 桌面才有：下載整個資料夾（保留結構，跟批次選取的下載同一套）。
  final ValueChanged<Entry>? onDownloadFolder;
  final ValueChanged<bool>? sheetOpen;

  /// 位置的開頭：擁有者「阿舍雲端硬碟」、被分享的人「阿舍雲端硬碟 / 分享名稱」、經由連結的人從連結的名稱開始。
  List<String> get rootParts => space.id == 'link' ? [space.name] : [driveRootName, if (space.id != 'drive') space.name];

  String placeOf(String folder) => [...rootParts, ...splitPath(folder)].join(' / ');

  Future<void> download(Entry entry) async {
    final state = AppScope.of(context, listen: false);
    final identity = state.identity;
    final folder = await downloadFolder(chosen: state.downloadDir);
    // 選資料夾的期間換了帳號或打開了別的連結：這個項目是原本身分看到的，不排。
    if (state.identity != identity) return;
    // 佇列裡還沒下載完的也算占用：連按兩次同一個檔案會存成「a.txt」與「a (2).txt」，不會互相覆蓋。
    final target = uniquePath(folder, entry.name, taken: [
      for (final job in state.queue.jobs)
        if (job.kind == JobKind.download && !job.state.finished) job.localPath,
    ]);
    state.queue.addDownload(
      space: space.id,
      spaceName: space.name,
      remotePath: entry.path,
      localPath: target,
      link: state.linkCode,
      account: state.transferAccount,
    );
    if (context.mounted) showSnack(context, '已加入下載：${entry.name}');
  }

  /// 複製網址。登入的人複製項目的網址（#item=<代號>）：誰打開都照他自己的權限算，改名或搬移後照樣能用；
  /// 經由連結的人複製連結底下的位置。
  Future<void> copyLink(String path) async {
    final state = AppScope.of(context, listen: false);
    final DriveRoute route;
    if (state.linkCode != null) {
      route = DriveRoute(link: state.linkCode, path: path);
    } else {
      final code = await guarded(context, () => state.client.itemCode(space.id, path));
      if (code == null || !context.mounted) return;
      route = DriveRoute(item: code);
    }
    await Clipboard.setData(ClipboardData(text: '$webUrl#${route.toFragment()}'));
    if (context.mounted) showSnack(context, '已複製網址');
  }

  Future<void> rename(Entry entry) async {
    final state = AppScope.of(context, listen: false);
    final name = await askText(context, '改名', initial: entry.name, validate: (v) => checkName(normalizeName(v)));
    if (name == null || name == entry.name || !context.mounted) return;
    final ok = await guarded(context, () => state.client.rename(space.id, entry.path, normalizeName(name)));
    if (ok != null) onChanged();
  }

  Future<void> move(Entry entry) async {
    final state = AppScope.of(context, listen: false);
    final target = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => FolderPicker(space: space, start: parentPath(entry.path), moving: entry.path)),
    );
    if (target == null || target == parentPath(entry.path) || !context.mounted) return;
    final ok = await guarded(context, () => state.client.move(space.id, entry.path, target));
    if (ok != null) {
      onChanged();
      if (context.mounted) showSnack(context, '已搬到「${placeOf(target)}」');
    }
  }

  Future<void> delete(Entry entry) async {
    final state = AppScope.of(context, listen: false);
    final what = entry.isDir ? '資料夾「${entry.name}」和裡面所有的東西' : '「${entry.name}」';
    final ok = await confirm(context, '刪除', '要刪除$what嗎？\n刪除的東西會進阿舍雲的垃圾桶，擁有者可以救回。',
        ok: '刪除', destructive: true);
    if (!ok || !context.mounted) return;
    final done = await guarded(context, () async {
      await state.client.delete(space.id, entry.path);
      return true;
    });
    if (done != null) onChanged();
  }

  /// location 不給就寫它的上一層。
  void folderInfo(Entry entry, {String? location}) {
    final state = AppScope.of(context, listen: false);
    showDialog<void>(
      context: context,
      builder: (_) => _FolderInfoDialog(
        entry: entry,
        location: location ?? placeOf(parentPath(entry.path)),
        stats: state.client.stats(space.id, entry.path),
      ),
    );
  }

  List<_Act> _actionsFor(Entry entry) => [
        if (!entry.isDir && entry.preview != null && entry.preview != PreviewKind.video)
          _Act(Icons.visibility_outlined, '預覽', () => onOpen(entry)),
        if (entry.isDir) _Act(Icons.folder_open, '打開', () => onOpen(entry)),
        if (!entry.isDir) _Act(Icons.download_outlined, '下載', () => download(entry)),
        if (entry.isDir && onDownloadFolder != null) _Act(Icons.download_outlined, '下載', () => onDownloadFolder!(entry)),
        _Act(Icons.link, '複製網址', () => copyLink(entry.path)),
        if (onOpenFolder != null)
          _Act(Icons.drive_folder_upload_outlined, '打開所在資料夾', () => onOpenFolder!(parentPath(entry.path))),
        if (entry.isDir) _Act(Icons.info_outline, '資料夾資訊', () => folderInfo(entry)),
        if (role.canManage) _Act(Icons.drive_file_rename_outline, '改名', () => rename(entry), group: 1),
        if (role.canManage) _Act(Icons.drive_file_move_outline, '搬到…', () => move(entry), group: 1),
        if (role.canWrite) _Act(Icons.delete_outline, '刪除', () => delete(entry), destructive: true, group: 2),
      ];

  Future<void> show(Entry entry, {RelativeRect? at, String? subtitle}) =>
      _showActs(context, _actionsFor(entry), at: at, title: entry.name, subtitle: subtitle, sheetOpen: sheetOpen);
}

/// 一個資料夾的內容：瀏覽、預覽、下載、上傳（含拖曳）、新增資料夾、改名、搬移、刪除（照權限）。
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key, required this.space, required this.path, this.isRoot = false});

  final Space space;
  final String path;

  /// 首頁本身（擁有者的雲端硬碟、經由連結打開的那一項）：返回鍵不離開。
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
  bool _dragging = false;
  // 手機的底部選單開著時把「新增」收起來，不讓選單蓋住它。
  bool _sheetOpen = false;
  final _addKey = GlobalKey();
  // 批次選取（下載；能寫入的人另外可以刪除）：選了的項目的路徑；Shift＋點從 _anchor 連選到點的那一項。
  final _selected = <String>{};
  String? _anchor;
  // 搜尋：打字只過濾這一層（_filter），按 Enter 往下層找（_searchQuery 不是 null＝結果取代清單）。
  final _searchText = TextEditingController();
  final _searchFocus = FocusNode();
  String _filter = '';
  bool _searchOpen = false; // 手機：工具列的放大鏡打開搜尋框
  String? _searchQuery;
  SearchResults? _searchResults;
  Object? _searchError;
  int _searchGeneration = 0;
  // 斷線時沒建成的資料夾（路徑，連同當時的帳號）：重新連上時補建，不用再按一次「新增資料夾」。
  final _pendingFolders = <(String, String)>[];
  bool _retryingFolders = false;
  // 重新連上（別的請求成功、把「不在線上」清掉）時這一層也重新讀，不留斷線前的舊畫面。
  AppState? _state;
  bool _wasOffline = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context, listen: false);
    if (!identical(state, _state)) {
      _state?.removeListener(_onAppState);
      _state = state..addListener(_onAppState);
      _wasOffline = state.offline != null;
    }
  }

  void _onAppState() {
    final offline = _state?.offline != null;
    final cameBack = _wasOffline && !offline;
    _wasOffline = offline;
    // 這一層自己讀成功時（_loading 還是 true）不用再讀一次。
    if (cameBack && mounted && !_loading) unawaited(_load());
  }

  @override
  void dispose() {
    _state?.removeListener(_onAppState);
    _searchText.dispose();
    _searchFocus.dispose();
    super.dispose();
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
        // 重新讀過之後已經不在的項目不再算選了。
        _selected.retainWhere((path) => listing.entries.any((e) => e.path == path));
        if (_selected.isEmpty) _anchor = null;
      });
      if (_pendingFolders.isNotEmpty) unawaited(_retryPendingFolders());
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

  bool get _isDrive => widget.space.id == 'drive';

  String get _title => widget.path.isNotEmpty ? baseName(widget.path) : (_isDrive ? driveRootName : widget.space.name);

  /// 路徑：一律從「阿舍雲端硬碟」開始（被分享的人與連結，下一層是那一項的名稱）。
  String get _breadcrumb {
    final parts = <String>[driveRootName, if (!_isDrive) widget.space.name, ...splitPath(widget.path)];
    return parts.join(' / ');
  }

  bool get _canUpload => _role.canWrite && (_listing?.isDir ?? !widget.space.isFile);

  /// 看得到清單的人都能批次選取（下載）；刪除只給能寫入的人（擁有者、編輯）。
  bool get _canSelect => _listing?.isDir ?? false;

  bool get _selecting => _selected.isNotEmpty;

  bool get _searching => _searchQuery != null;

  /// 畫面上看得到的（照搜尋框裡的字過濾這一層）。
  List<Entry> get _visible => _filter.isEmpty ? _sorted : _sorted.where((e) => nameMatches(e.name, _filter)).toList();

  bool get _showSearchField =>
      (_listing?.isDir ?? false) && (isDesktop || _searchOpen || _searching || _filter.isNotEmpty);

  // ------------------------------------------------------------ 搜尋

  Future<void> _runSearch(String text) async {
    final query = text.trim();
    if (query.isEmpty) return;
    final state = AppScope.of(context, listen: false);
    final generation = ++_searchGeneration;
    setState(() {
      _selected.clear();
      _anchor = null;
      _searchQuery = query;
      _searchResults = null;
      _searchError = null;
    });
    try {
      final results = await state.client.search(widget.space.id, widget.path, query);
      state.clearOffline();
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _searchResults = results);
    } on Object catch (e) {
      if (e is OfflineException) state.reportOffline(e);
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _searchError = e);
    }
  }

  /// 清除搜尋：回到這一層的清單（搜尋框也清空）。
  void _endSearch() {
    _searchGeneration++;
    _searchText.clear();
    setState(() {
      _filter = '';
      _searchQuery = null;
      _searchResults = null;
      _searchError = null;
      if (!isDesktop) _searchOpen = false;
    });
  }

  /// Ctrl／⌘＋F：跳到搜尋框。
  void _focusSearch() {
    if (!(_listing?.isDir ?? false)) return;
    setState(() => _searchOpen = true);
    _searchFocus.requestFocus();
  }

  SearchHit _hitFor(Entry entry) => SearchHit(widget.space, entry, locationOf(entry.path, base: widget.path));

  /// 換資料夾就結束搜尋。
  void _openFolder(String path) {
    if (_searching) _endSearch();
    if (_selecting) _clearSelection();
    if (path == widget.path) return;
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => BrowserScreen(space: widget.space, path: path)));
  }

  void _openHit(SearchHit hit) {
    final entry = hit.entry;
    if (entry.isDir) return _openFolder(entry.path);
    if (entry.preview != null && entry.preview != PreviewKind.video) {
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PreviewScreen(space: widget.space, entry: entry)));
    } else {
      _showHitActions(hit);
    }
  }

  /// 改名、搬移、刪除之後：重新讀清單，搜尋中的話也重新搜尋一次。
  void _changed() {
    unawaited(_load());
    if (_searching) unawaited(_runSearch(_searchQuery!));
  }

  /// 工具列的「重新整理」：最上層沒有「離開再進來」可以重新讀。讀不到時留著原本的清單並說明原因
  /// （連不上的話已經有「不在線上」的橫幅）。
  Future<void> _refresh() async {
    if (_searching) unawaited(_runSearch(_searchQuery!));
    await _load();
    final error = _error;
    if (!mounted || error == null || error is OfflineException) return;
    showSnack(context, AppScope.of(context, listen: false).describe(error), error: true);
  }

  /// 一項的選單；搜尋結果的多一個「打開所在資料夾」。
  EntryMenu _menuFor({bool fromSearch = false}) => EntryMenu(
        context: context,
        space: widget.space,
        role: _role,
        onChanged: _changed,
        onOpen: fromSearch ? (entry) => _openHit(_hitFor(entry)) : _open,
        onOpenFolder: fromSearch ? _openFolder : null,
        onDownloadFolder: isDesktop ? (entry) => _downloadEntries([entry]) : null,
        sheetOpen: (open) {
          if (mounted) setState(() => _sheetOpen = open);
        },
      );

  void _showActions(Entry entry, {RelativeRect? at}) => _menuFor().show(entry, at: at, subtitle: _describe(entry));

  void _showHitActions(SearchHit hit, {RenderBox? button}) =>
      _menuFor(fromSearch: true).show(hit.entry, at: button == null ? null : rectOfBox(context, button), subtitle: hit.location);

  void _download(Entry entry) => _menuFor().download(entry);

  /// 工具列的「資料夾資訊」：目前所在的這個資料夾（含分享的起點本身）。位置寫上一層；
  /// 擁有者的最上層與連結的起點沒有上一層，寫「—」。清單沒有這個資料夾自己的修改時間，寫「—」。
  void _currentFolderInfo() {
    final menu = _menuFor();
    final String location;
    if (widget.path.isNotEmpty) {
      location = menu.placeOf(parentPath(widget.path));
    } else {
      location = _isDrive || widget.space.id == 'link' ? '—' : driveRootName;
    }
    menu.folderInfo(Entry(name: _title, path: widget.path, isDir: true, typeName: '資料夾'), location: location);
  }

  Widget _searchView() {
    final results = _searchResults;
    return SearchResultsView(
      title: '在「$_title」裡找「$_searchQuery」${results == null ? '' : '：${results.entries.length} 筆'}',
      hits: [for (final entry in results?.entries ?? const <Entry>[]) _hitFor(entry)],
      truncated: results?.truncated ?? false,
      loading: results == null && _searchError == null,
      error: _searchError,
      onRetry: () => _runSearch(_searchQuery ?? ''),
      onClear: _endSearch,
      onOpen: _openHit,
      onMore: (hit, button) => _showHitActions(hit, button: button),
    );
  }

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

  void _sortBy(SortBy value) => setState(() {
        if (_sort == value) {
          _descending = !_descending;
        } else {
          _sort = value;
          _descending = value == SortBy.mtime || value == SortBy.size;
        }
      });

  // ------------------------------------------------------------ 選取

  void _toggle(Entry entry) => setState(() {
        if (!_selected.remove(entry.path)) _selected.add(entry.path);
        _anchor = entry.path;
      });

  void _clearSelection() => setState(() {
        _selected.clear();
        _anchor = null;
      });

  void _selectAll() => setState(() => _selected.addAll(_visible.map((e) => e.path)));

  /// Shift＋點：從上一次點的那一項連選到這一項（照畫面上的順序）。
  void _selectRange(Entry entry, List<Entry> order) {
    final from = order.indexWhere((e) => e.path == _anchor);
    final to = order.indexOf(entry);
    if (from < 0 || to < 0) return _toggle(entry);
    setState(() {
      for (var i = from < to ? from : to; i <= (from < to ? to : from); i++) {
        _selected.add(order[i].path);
      }
    });
  }

  /// 點一列：桌面 Ctrl／⌘＋點多選、Shift＋點連選，其他照舊打開；手機在選取模式裡點一下＝勾選／取消。
  void _rowTap(Entry entry, List<Entry> order) {
    if (_canSelect) {
      final keys = HardwareKeyboard.instance;
      if (isDesktop && keys.isShiftPressed && _anchor != null) return _selectRange(entry, order);
      if (isDesktop && (keys.isControlPressed || keys.isMetaPressed)) return _toggle(entry);
      if (!isDesktop && _selecting) return _toggle(entry);
    }
    _open(entry);
  }

  /// 改過濾的字：選了、但不在畫面上的不再算選了（不然會刪到看不到的東西）。
  void _setFilter(String value) => setState(() {
        _filter = value;
        final shown = _visible.map((e) => e.path).toSet();
        _selected.retainWhere(shown.contains);
        if (_anchor != null && !shown.contains(_anchor)) _anchor = null;
      });

  /// 刪除選了的項目：先確認，逐項刪除並顯示進度；有失敗不中斷，最後一起說。
  /// 中途登入失效（叫出了登入畫面）就停下來，剩下的不刪：登入畫面會蓋掉這一頁與進度。
  Future<void> _deleteSelected() async {
    final state = AppScope.of(context, listen: false);
    // 確認框開著的期間或刪到一半換了帳號、打開了別的連結：這些項目是原本的身分看到的，不能用新的身分刪。
    final identity = state.identity;
    final targets = _visible.where((e) => _selected.contains(e.path)).toList();
    if (targets.isEmpty) return;
    final folders = targets.where((e) => e.isDir).length;
    final files = targets.length - folders;
    final kinds = [if (folders > 0) '$folders 個資料夾', if (files > 0) '$files 個檔案'].join('、');
    final ok = await confirm(
      context,
      '刪除',
      '要刪除 ${targets.length} 個項目嗎？（$kinds）\n'
          '${folders > 0 ? '資料夾裡面所有的東西也會一起刪除。' : ''}刪除的東西會進阿舍雲的垃圾桶，擁有者可以救回。',
      ok: '刪除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    if (state.identity != identity) return;
    final epoch = state.lockCount;
    final progress = ValueNotifier<int>(0);
    final failures = <(Entry, Object)>[];
    // 用 route 本身來關，不靠 builder 給的 context：迴圈沒等網路就結束時對話框還沒畫出來，會關不掉。
    final navigator = Navigator.of(context);
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('正在刪除'),
          content: ValueListenableBuilder<int>(
            valueListenable: progress,
            builder: (_, done, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$done / ${targets.length}'),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: done / targets.length),
            ]),
          ),
        ),
      ),
    );
    final dialog = navigator.push(route);
    var notTried = 0;
    var stoppedForIdentity = false;
    for (var i = 0; i < targets.length; i++) {
      // 登入失效過：這一項送出時還在等重新登入的不算，之後的都不刪。
      if (state.lockCount != epoch || state.identity != identity) {
        stoppedForIdentity = state.lockCount == epoch;
        notTried = targets.length - i;
        break;
      }
      final entry = targets[i];
      try {
        await state.client.delete(widget.space.id, entry.path);
        state.clearOffline();
      } on Object catch (e) {
        if (e is OfflineException) state.reportOffline(e);
        failures.add((entry, e));
        if (e is ArthurDriveException && e.status == 401) {
          stoppedForIdentity = e.code == 'account_changed';
          notTried = targets.length - i - 1;
          break;
        }
      }
      progress.value++;
    }
    // 進度框可能已經被登入畫面收掉了：只有它還在時才關它；只移除它自己，不要關到蓋在上面的別的畫面。
    if (route.isActive) navigator.removeRoute(route);
    await dialog;
    progress.dispose();
    final deleted = targets.length - failures.length - notTried;
    if (!mounted || notTried > 0) {
      showRootSnack(
        [
          '已刪除 $deleted 個',
          if (failures.isNotEmpty) '${failures.length} 個沒刪成',
          if (notTried > 0)
            stoppedForIdentity
                ?'$notTried 個沒刪：換了帳號或打開了別的連結'
                : '$notTried 個沒刪：登入已失效，重新登入後再刪一次',
        ].join('・'),
        error: failures.isNotEmpty || notTried > 0,
      );
      if (mounted) {
        _clearSelection();
        unawaited(_load());
      }
      return;
    }
    _clearSelection();
    unawaited(_load());
    if (failures.isEmpty) {
      showSnack(context, '已刪除 $deleted 個');
    } else if (failures.length == 1) {
      final (entry, error) = failures.single;
      showSnack(context, '已刪除 $deleted 個，1 個沒刪成：「${entry.name}」${state.describe(error)}', error: true);
    } else {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('已刪除 $deleted 個，${failures.length} 個沒刪成'),
          content: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              for (final (entry, error) in failures)
                Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('「${entry.name}」${state.describe(error)}')),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('關閉'))],
        ),
      );
    }
  }

  /// 下載選了的項目：選到的資料夾連裡面的東西一起下載、保留結構。同名的規則只用在最上層
  /// （本機已經有「相簿」就存成「相簿 (2)」），資料夾裡面的照原本的名稱。一批共用一個批次，活動紀錄記一筆。
  ///
  /// 存到哪裡：Windows 先問（從現在的下載資料夾開始）；Android 是「下載／阿舍雲」；Mac 是「下載項目」
  /// （沙盒裡自己選的資料夾，App 重開後就沒有權限寫，排著還沒下載的會失敗）。
  Future<void> _downloadSelected() => _downloadEntries(_visible.where((e) => _selected.contains(e.path)).toList());

  /// 下載這幾項（同一層的；選單的「下載」資料夾時只有一項，可能是搜尋結果裡別層的）。
  Future<void> _downloadEntries(List<Entry> targets) async {
    final state = AppScope.of(context, listen: false);
    final identity = state.identity;
    final epoch = state.lockCount;
    if (targets.isEmpty) return;
    final String folder;
    if (Platform.isWindows || Platform.isLinux) {
      final current = await downloadFolder(chosen: state.downloadDir);
      final picked = await chooseDownloadFolder(
          title: targets.length == 1 ? '下載「${targets.first.name}」到哪個資料夾' : '下載 ${targets.length} 個項目到哪個資料夾',
          initial: current);
      if (picked == null) return;
      folder = picked;
    } else {
      folder = await downloadFolder(chosen: state.downloadDir);
    }
    if (!mounted || state.identity != identity) return;

    // 選到的資料夾一層一層問清單，找出裡面所有的檔案（顯示找到幾個，可以取消）。
    final found = ValueNotifier<int>(0);
    var cancelled = false;
    // 用 route 本身來關：只選檔案時下面的迴圈不用等網路，對話框還沒畫出來就跑完了，
    // 等 builder 給 context 再 pop 會關不掉、一直卡在這個對話框。
    final navigator = Navigator.of(context);
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('正在整理要下載的檔案'),
          content: ValueListenableBuilder<int>(
            valueListenable: found,
            builder: (_, n, _) => Text('已找到 $n 個檔案'),
          ),
          actions: [TextButton(onPressed: () => cancelled = true, child: const Text('取消'))],
        ),
      ),
    );
    final dialog = navigator.push(route);
    final sep = Platform.pathSeparator;
    final taken = [
      for (final job in state.queue.jobs)
        if (job.kind == JobKind.download && !job.state.finished) job.localPath,
    ];
    final files = <(String, String)>[]; // （雲端的路徑, 本機的位置）
    final dirs = <String>[]; // 要建的本機資料夾（含空的）
    Object? error;
    bool stop() => cancelled || !mounted || state.identity != identity || state.lockCount != epoch;
    try {
      for (final entry in targets) {
        if (stop()) break;
        final used = [...taken, for (final f in files) f.$2, ...dirs];
        if (!entry.isDir) {
          files.add((entry.path, uniquePath(folder, entry.name, taken: used)));
          found.value++;
          continue;
        }
        final top = uniqueFolderPath(folder, entry.name, taken: used);
        dirs.add(top);
        final pending = [(entry.path, top)];
        while (pending.isNotEmpty && !stop()) {
          final (remote, local) = pending.removeLast();
          final listing = await state.client.list(widget.space.id, remote);
          for (final child in listing.entries) {
            final childLocal = '$local$sep${child.name}';
            if (child.isDir) {
              dirs.add(childLocal);
              pending.add((child.path, childLocal));
            } else {
              files.add((child.path, childLocal));
              found.value++;
            }
          }
        }
      }
      state.clearOffline();
    } on Object catch (e) {
      if (e is OfflineException) state.reportOffline(e);
      error = e;
    }
    if (route.isActive) navigator.removeRoute(route);
    await dialog;
    found.dispose();
    if (stop()) {
      if (cancelled) {
        showRootSnack('已取消，沒有下載任何東西');
      } else if (mounted) {
        showRootSnack('沒有下載：換了帳號、打開了別的連結或登入已失效', error: true);
      }
      return;
    }
    if (error != null) {
      showRootSnack('沒有下載：${state.describe(error)}', error: true);
      return;
    }
    try {
      for (final dir in dirs) {
        await Directory(dir).create(recursive: true);
      }
    } on FileSystemException catch (e) {
      showRootSnack('沒有下載：建不了本機的資料夾（${e.path ?? e.message}）', error: true);
      return;
    }
    final batch = Batch.create(parentPath(targets.first.path));
    for (final (remote, local) in files) {
      state.queue.addDownload(
        space: widget.space.id,
        spaceName: widget.space.name,
        remotePath: remote,
        localPath: local,
        link: state.linkCode,
        account: state.transferAccount,
        batch: batch,
      );
    }
    _clearSelection();
    showRootSnack(files.isEmpty
        ? '選到的資料夾都是空的：在「$folder」建好了資料夾'
        : '已加入下載：${files.length} 個檔案（存到「$folder」）');
  }

  // ------------------------------------------------------------ 動作

  void _open(Entry entry) {
    if (entry.isDir) {
      // 換資料夾就結束選取。
      if (_selecting) _clearSelection();
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => BrowserScreen(space: widget.space, path: entry.path)));
    } else if (entry.preview != null && entry.preview != PreviewKind.video) {
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PreviewScreen(space: widget.space, entry: entry)));
    } else {
      _showActions(entry);
    }
  }

  Future<void> _upload({bool folder = false}) async {
    final batch = folder ? await pickFolder() : UploadBatch(await pickFiles());
    if (batch.isEmpty && batch.unreadable == 0) return;
    await _queueBatch(batch);
  }

  /// Mac 沙盒裡拖進來的每一項的 bookmark（base64），存進佇列：重開 App 後還沒傳的才讀得到。
  final Map<String, String> _dropAccess = {};

  /// 拖進視窗的檔案與資料夾。
  Future<void> _dropped(DropDoneDetails details) async {
    final paths = <String>[];
    for (final item in details.files) {
      // Mac 的沙盒：拖進來的東西要先取得存取權才讀得到（之後上傳時也要讀，所以不放掉）。
      final bookmark = item.extraAppleBookmark;
      if (Platform.isMacOS && bookmark != null && bookmark.isNotEmpty) {
        await DesktopDrop.instance.startAccessingSecurityScopedResource(bookmark: bookmark);
        _dropAccess[item.path] = base64Encode(bookmark);
      }
      paths.add(item.path);
    }
    final batch = await collectLocal(paths);
    if (batch.isEmpty && batch.unreadable == 0) return;
    final access = {for (final p in paths) if (_dropAccess[p] != null) p: _dropAccess[p]!};
    await _queueBatch(batch, accessFor: access.isEmpty ? null : (local) => accessForPath(access, local));
  }

  /// 一批上傳交給 [Uploads]：檢查同名、詢問、排進佇列都不綁在這一頁，離開這一頁也會排完。
  Future<void> _queueBatch(UploadBatch batch, {String? Function(String localPath)? accessFor}) async {
    final state = AppScope.of(context, listen: false);
    await state.uploads.run(
      space: widget.space,
      folder: widget.path,
      batch: batch,
      onFoldersMade: () {
        if (mounted) unawaited(_load());
      },
      onQueued: (ids) => unawaited(_refreshWhenDone(state.queue, ids)),
      accessFor: accessFor,
    );
  }

  /// 這次加入的上傳全部結束（不管傳到哪一層）才重新整理清單。
  Future<void> _refreshWhenDone(TransferQueue queue, Set<String> ids) async {
    if (!mounted) return;
    bool allDone(List<TransferJob> jobs) => jobs.where((j) => ids.contains(j.id)).every((j) => j.state.finished);
    if (allDone(queue.jobs)) {
      if (mounted) unawaited(_load());
      return;
    }
    await for (final jobs in queue.changes) {
      if (allDone(jobs)) {
        if (mounted) unawaited(_load());
        return;
      }
    }
  }

  Future<void> _newFolder() async {
    final state = AppScope.of(context, listen: false);
    final name = await askText(context, '新增資料夾', hint: '資料夾名稱', validate: (v) => checkName(normalizeName(v)));
    if (name == null || !mounted) return;
    final folderName = normalizeName(name);
    final path = joinPath(widget.path, folderName);
    try {
      await state.client.mkdir(widget.space.id, path);
      state.clearOffline();
    } on OfflineException catch (e) {
      state.reportOffline(e);
      if (!_pendingFolders.any((p) => p.$1 == path)) _pendingFolders.add((path, state.identity));
      if (mounted) {
        showSnack(context, '阿舍雲現在不在線上：「$folderName」還沒建好，重新連上（或按「重試」）時會自動再建一次。', error: true);
      }
      return;
    } on ArthurDriveException catch (e) {
      if (mounted) showSnack(context, describeError(e), error: true);
      return;
    } on ArgumentError catch (e) {
      if (mounted) showSnack(context, '${e.message}', error: true);
      return;
    }
    if (mounted) unawaited(_load());
  }

  /// 補建斷線時沒建成的資料夾。換了帳號或連結的不建；又連不上就留著等下一次。
  Future<void> _retryPendingFolders() async {
    if (_retryingFolders) return;
    _retryingFolders = true;
    final state = AppScope.of(context, listen: false);
    var made = 0;
    try {
      for (final (path, identity) in List.of(_pendingFolders)) {
        if (!mounted) return;
        _pendingFolders.removeWhere((p) => p.$1 == path);
        if (identity != state.identity) continue;
        try {
          await state.client.mkdir(widget.space.id, path);
          state.clearOffline();
          made++;
        } on OfflineException catch (e) {
          _pendingFolders.insert(0, (path, identity));
          state.reportOffline(e);
          return;
        } on ArthurDriveException catch (e) {
          if (mounted) showSnack(context, '「${path.split('/').last}」沒有建好：${describeError(e)}', error: true);
        }
      }
    } finally {
      _retryingFolders = false;
      if (made > 0 && mounted) {
        showSnack(context, made == 1 ? '重新連上了：斷線時要建的資料夾建好了' : '重新連上了：斷線時要建的 $made 個資料夾建好了');
        unawaited(_load());
      }
    }
  }

  List<_Act> get _addActions => [
        _Act(Icons.upload_file, '上傳檔案', () => _upload()),
        // 手機不做上傳資料夾（Android 讀不到選到的資料夾的路徑）。
        if (isDesktop) _Act(Icons.drive_folder_upload, '上傳資料夾', () => _upload(folder: true)),
        if (_role.canManage) _Act(Icons.create_new_folder_outlined, '新增資料夾', _newFolder, group: 1),
      ];

  /// 桌面：在 ⋮ 旁邊（或滑鼠右鍵的位置）跳出小選單。手機：精簡的底部選單。
  void _showAddMenu() {
    final acts = _addActions;
    if (isDesktop) {
      final box = _addKey.currentContext?.findRenderObject() as RenderBox?;
      _showActs(context, acts, at: box == null ? null : rectOfBox(context, box));
    } else {
      _showActs(context, acts, sheetOpen: (open) {
        if (mounted) setState(() => _sheetOpen = open);
      });
    }
  }

  String _describe(Entry entry) {
    final parts = <String>[
      _typeOf(entry),
      if (entry.size != null) formatBytes(entry.size!),
      if (entry.mtime != null) formatDate(entry.mtime),
    ];
    return parts.join('・');
  }

  String _typeOf(Entry entry) => entry.typeName.isNotEmpty ? entry.typeName : (entry.isDir ? '資料夾' : '檔案');

  // ------------------------------------------------------------ 畫面

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final canUpload = _canUpload;
    Widget body = Column(
      children: [
        OfflineBanner(onRetry: _load),
        if (state.link != null) _LinkBar(onLeave: state.session != null || state.linkCode != null ? state.leaveLink : null),
        const UploadProgressStrip(),
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxContentWidth + 32),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Column(children: [
                  if (_listing?.quota != null) ...[_QuotaBar(quota: _listing!.quota!), const SizedBox(height: 12)],
                  if (_showSearchField) ...[
                    SearchField(
                      controller: _searchText,
                      focusNode: _searchFocus,
                      onChanged: _setFilter,
                      onSubmitted: _runSearch,
                      onClear: _endSearch,
                    ),
                    const SizedBox(height: 12),
                  ],
                  Expanded(child: _searching ? _searchView() : _content()),
                ]),
              ),
            ),
          ),
        ),
      ],
    );
    if (isDesktop && canUpload) {
      body = DropTarget(
        // 上面疊了別的畫面時不收（被蓋住的資料夾也會收到拖進來的東西）。
        enable: ModalRoute.of(context)?.isCurrent ?? true,
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (details) {
          setState(() => _dragging = false);
          unawaited(_dropped(details));
        },
        child: Stack(children: [
          body,
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer.withValues(alpha: 0.85),
                    border: Border.all(color: theme.colorScheme.primary, width: 2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Text('放開就上傳到「$_title」', style: theme.textTheme.titleMedium),
                ),
              ),
            ),
        ]),
      );
    }
    final selecting = _selecting;
    final normalBar = AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_title, overflow: TextOverflow.ellipsis),
              if (!(_isDrive && widget.path.isEmpty))
                Text(_breadcrumb, style: theme.textTheme.bodySmall, overflow: TextOverflow.ellipsis),
            ],
          ),
          actions: [
            if (_listing?.isDir ?? false)
              isDesktop
                  ? TextButton.icon(onPressed: _currentFolderInfo, icon: const Icon(Icons.info_outline), label: const Text('資料夾資訊'))
                  : IconButton(tooltip: '資料夾資訊', icon: const Icon(Icons.info_outline), onPressed: _currentFolderInfo),
            // 手機用下拉重新整理。
            if (isDesktop && (_listing?.isDir ?? false))
              IconButton(tooltip: '重新整理', icon: const Icon(Icons.refresh), onPressed: _loading ? null : _refresh),
            if (!isDesktop && (_listing?.isDir ?? false))
              IconButton(
                tooltip: '搜尋',
                icon: const Icon(Icons.search),
                onPressed: () {
                  if (_searchOpen || _searching || _filter.isNotEmpty) return _endSearch();
                  setState(() => _searchOpen = true);
                  _searchFocus.requestFocus();
                },
              ),
            // 搜尋結果維持清單（顯示所在位置），不切換大圖示。
            if (!_searching && (_listing?.isDir ?? false))
              IconButton(
                tooltip: state.gridView ? '改成清單' : '改成大圖示',
                icon: Icon(state.gridView ? Icons.view_list_outlined : Icons.grid_view_outlined),
                onPressed: () => state.setGridView(!state.gridView),
              ),
            // 搜尋結果照服務回的順序（淺的先列），不提供排序。
            if (!_searching)
            PopupMenuButton<SortBy>(
              tooltip: '排序',
              icon: const Icon(Icons.sort),
              onSelected: _sortBy,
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
            const SizedBox(width: 8),
          ],
        );
    final selectionBar = AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: theme.colorScheme.secondaryContainer,
      title: Text('已選 ${_selected.length} 項'),
      actions: [
        TextButton(onPressed: _selectAll, child: const Text('全選')),
        TextButton.icon(onPressed: _downloadSelected, icon: const Icon(Icons.download_outlined), label: const Text('下載')),
        if (_role.canWrite)
          TextButton.icon(
            onPressed: _deleteSelected,
            icon: Icon(Icons.delete_outline, color: theme.colorScheme.error),
            label: Text('刪除', style: TextStyle(color: theme.colorScheme.error)),
          ),
        IconButton(tooltip: '取消選取', icon: const Icon(Icons.close), onPressed: _clearSelection),
        const SizedBox(width: 8),
      ],
    );
    return PopScope(
      // 選取中按返回鍵＝取消選取，不離開這一頁。
      canPop: !widget.isRoot && !selecting && !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selecting) {
          _clearSelection();
        } else if (_searching) {
          _endSearch(); // 搜尋結果按返回＝回到清單，不離開這個資料夾
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): _focusSearch,
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _focusSearch,
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_selecting) {
              _clearSelection();
            } else if (_searching || _filter.isNotEmpty) {
              _endSearch();
            }
          },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: selecting ? selectionBar : normalBar,
            body: body,
            floatingActionButton: canUpload && !_sheetOpen && !selecting
                ? FloatingActionButton.extended(
                    key: _addKey,
                    onPressed: _showAddMenu,
                    icon: const Icon(Icons.add),
                    label: const Text('新增'),
                  )
                : null,
          ),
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
            Text(AppScope.of(context, listen: false).describe(_error!), textAlign: TextAlign.center),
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
        _Card(child: _EntryRow(entry: file, wide: false, describe: _describe(file), typeName: _typeOf(file), onTap: () => _open(file))),
        const SizedBox(height: 12),
        Wrap(spacing: 12, children: [
          if (file.preview != null) FilledButton.icon(onPressed: () => _open(file), icon: const Icon(Icons.visibility_outlined), label: const Text('預覽')),
          OutlinedButton.icon(onPressed: () => _download(file), icon: const Icon(Icons.download_outlined), label: const Text('下載')),
        ]),
      ]);
    }
    final entries = _visible;
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth > _narrowWidth;
      if (entries.isEmpty && _filter.isNotEmpty) {
        return ListView(children: [
          const SizedBox(height: 120),
          Center(child: Text('這一層沒有名稱含有「${_filter.trim()}」的項目；按 Enter 連下層一起找', textAlign: TextAlign.center)),
        ]);
      }
      if (entries.isEmpty) {
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(children: [
            const SizedBox(height: 120),
            Center(child: Text(_canUpload && isDesktop ? '這個資料夾是空的（可以把檔案拖進來上傳）' : '這個資料夾是空的')),
          ]),
        );
      }
      final theme = Theme.of(context);
      final divider = Divider(height: 1, thickness: 1, color: theme.colorScheme.outlineVariant);
      // 桌面：能選的話一直留一欄給勾選框（滑鼠移上去或選了才出現）；手機：只在選取模式裡出現。
      final checkbox = _canSelect && (isDesktop || _selecting);
      final allSelected = entries.every((e) => _selected.contains(e.path));
      final state = AppScope.of(context);
      if (state.gridView) {
        return RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(slivers: [
            SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: wide ? 180 : 140,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 0.78,
              ),
              itemCount: entries.length,
              itemBuilder: (context, i) {
                final entry = entries[i];
                return GestureDetector(
                  key: ValueKey(entry.path),
                  onSecondaryTapDown: isDesktop && !_selecting ? (d) => _showActions(entry, at: _pointRect(context, d.globalPosition)) : null,
                  child: _EntryTile(
                    entry: entry,
                    space: widget.space.id,
                    identity: state.identity,
                    onTap: () => _rowTap(entry, entries),
                    onLongPress: isDesktop ? null : () => _toggle(entry),
                    onMore: _selecting ? null : (button) => _showActions(entry, at: isDesktop ? rectOfBox(context, button) : null),
                    selected: _selected.contains(entry.path),
                    showCheck: _selecting || !isDesktop ? _selecting : null,
                    onCheck: () => _toggle(entry),
                  ),
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ]),
        );
      }
      return RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(slivers: [
          DecoratedSliver(
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            sliver: SliverList.separated(
              itemCount: entries.length + (wide ? 1 : 0),
              separatorBuilder: (_, _) => divider,
              itemBuilder: (context, i) {
                if (wide && i == 0) {
                  return _Header(
                    sort: _sort,
                    descending: _descending,
                    onSort: _sortBy,
                    checkbox: checkbox,
                    allSelected: allSelected ? true : (_selecting ? null : false),
                    onSelectAll: allSelected ? _clearSelection : _selectAll,
                  );
                }
                final entry = entries[wide ? i - 1 : i];
                return GestureDetector(
                  onSecondaryTapDown: isDesktop && !_selecting ? (d) => _showActions(entry, at: _pointRect(context, d.globalPosition)) : null,
                  child: _EntryRow(
                    entry: entry,
                    wide: wide,
                    describe: _describe(entry),
                    typeName: _typeOf(entry),
                    onTap: () => _rowTap(entry, entries),
                    // 手機長按：能選的話進入選取模式，不然打開動作選單。
                    onLongPress: isDesktop ? null : () => _canSelect ? _toggle(entry) : _showActions(entry),
                    // 選取模式裡每列的 ⋮ 收起來（動作改從上面的選取列做）。
                    onMore: _selecting ? null : (button) => _showActions(entry, at: isDesktop ? rectOfBox(context, button) : null),
                    checkbox: checkbox,
                    selected: _selected.contains(entry.path),
                    alwaysShowCheck: _selecting || !isDesktop,
                    onCheck: () => _toggle(entry),
                  ),
                );
              },
            ),
          ),
          // 底部留空間給「新增」。
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ]),
      );
    });
  }
}

/// 圓角、細邊框的卡片（只分享一個檔案時用）。
class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}

/// 寬版的欄位標題（點了照那一欄排序，再點一次反過來）。
class _Header extends StatelessWidget {
  const _Header({
    required this.sort,
    required this.descending,
    required this.onSort,
    this.checkbox = false,
    this.allSelected = false,
    this.onSelectAll,
  });
  final SortBy sort;
  final bool descending;
  final ValueChanged<SortBy> onSort;
  final bool checkbox;

  /// true＝全選了、null＝選了一部分、false＝都沒選。
  final bool? allSelected;
  final VoidCallback? onSelectAll;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    Widget cell(SortBy by, String label, {double? width, bool end = false}) {
      final text = InkWell(
        onTap: () => onSort(by),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start, children: [
            Text(label, style: style),
            if (sort == by) Text(descending ? ' ▼' : ' ▲', style: style),
          ]),
        ),
      );
      return width == null ? Expanded(child: text) : SizedBox(width: width, child: text);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(children: [
        if (checkbox)
          SizedBox(
            width: _checkColumn,
            child: Checkbox(tristate: true, value: allSelected, onChanged: (_) => onSelectAll?.call()),
          ),
        const SizedBox(width: 24 + 12),
        cell(SortBy.name, '名稱'),
        cell(SortBy.type, '類型', width: _typeColumn),
        cell(SortBy.mtime, '修改時間', width: _mtimeColumn),
        cell(SortBy.size, '大小', width: _sizeColumn, end: true),
        const SizedBox(width: _moreColumn),
      ]),
    );
  }
}

/// 一列：圖示 24、跟名稱隔 12、每列至少 50 高、左右內距 8。寬版另外有類型／修改時間／大小三欄。
class _EntryRow extends StatefulWidget {
  const _EntryRow({
    required this.entry,
    required this.wide,
    required this.describe,
    required this.typeName,
    required this.onTap,
    this.onLongPress,
    this.onMore,
    this.checkbox = false,
    this.selected = false,
    this.alwaysShowCheck = false,
    this.onCheck,
  });

  final Entry entry;
  final bool wide;
  final String describe;
  final String typeName;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final void Function(RenderBox button)? onMore;

  /// 最左邊留一欄給勾選框。
  final bool checkbox;
  final bool selected;

  /// 不用等滑鼠移上去就顯示勾選框（已經在選取、或手機的選取模式）。
  final bool alwaysShowCheck;
  final VoidCallback? onCheck;

  @override
  State<_EntryRow> createState() => _EntryRowState();
}

class _EntryRowState extends State<_EntryRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry, wide = widget.wide, describe = widget.describe, typeName = widget.typeName;
    final onMore = widget.onMore;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final icon = Icon(iconFor(entry), size: 24, color: entry.isDir ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant);
    final name = Text(entry.name, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium);
    final showCheck = widget.alwaysShowCheck || widget.selected || _hover;
    final row = Ink(
      color: widget.selected ? theme.colorScheme.secondaryContainer.withValues(alpha: 0.6) : null,
      child: InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 50),
        child: Padding(
          padding: EdgeInsets.fromLTRB(widget.checkbox ? 0 : 8, 4, 8, 4),
          child: Row(children: [
            if (widget.checkbox)
              SizedBox(
                width: _checkColumn,
                child: showCheck ? Checkbox(value: widget.selected, onChanged: (_) => widget.onCheck?.call()) : null,
              ),
            icon,
            const SizedBox(width: 12),
            if (wide) ...[
              Expanded(child: name),
              SizedBox(width: _typeColumn, child: Text(typeName, overflow: TextOverflow.ellipsis, style: small)),
              SizedBox(width: _mtimeColumn, child: Text(entry.mtime == null ? '' : formatDate(entry.mtime), style: small)),
              SizedBox(
                width: _sizeColumn,
                child: Text(entry.size == null ? '' : formatBytes(entry.size!), textAlign: TextAlign.end, style: small),
              ),
            ] else
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  name,
                  const SizedBox(height: 2),
                  Text(describe, overflow: TextOverflow.ellipsis, style: small),
                ]),
              ),
            SizedBox(
              width: _moreColumn,
              child: onMore == null
                  ? null
                  : Builder(
                      builder: (button) => IconButton(
                        icon: const Icon(Icons.more_vert, size: 20),
                        tooltip: '更多',
                        onPressed: () => onMore(button.findRenderObject()! as RenderBox),
                      ),
                    ),
            ),
          ]),
        ),
      ),
      ),
    );
    if (!widget.checkbox || !isDesktop) return row;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: row,
    );
  }
}

/// 大圖示的一格：圖片顯示服務縮好的縮圖（畫到這一格時才要，捲走了還沒送出的就不送），其他用圖示；
/// 下面是名稱。勾選框：桌面滑鼠移上去或已經在選取時出現，手機只在選取模式出現。
class _EntryTile extends StatefulWidget {
  const _EntryTile({
    required this.entry,
    required this.space,
    required this.identity,
    required this.onTap,
    this.onLongPress,
    this.onMore,
    this.selected = false,
    this.showCheck,
    this.onCheck,
  });

  final Entry entry;
  final String space;
  final String identity;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final void Function(RenderBox button)? onMore;
  final bool selected;

  /// true／false：一定顯示／不顯示勾選框；null：滑鼠移上去才顯示（桌面）。
  final bool? showCheck;
  final VoidCallback? onCheck;

  @override
  State<_EntryTile> createState() => _EntryTileState();
}

class _EntryTileState extends State<_EntryTile> {
  bool _hover = false;
  Uint8List? _thumb;
  String? _key;
  ThumbnailRequest? _request;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _start();
  }

  @override
  void didUpdateWidget(_EntryTile old) {
    super.didUpdateWidget(old);
    _start();
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  void _start() {
    final entry = widget.entry;
    if (entry.isDir || entry.preview != PreviewKind.image) return;
    final key = ThumbnailCache.keyOf(widget.identity, widget.space, entry);
    if (key == _key) return;
    _request?.cancel();
    _key = key;
    final state = AppScope.of(context, listen: false);
    final cached = state.thumbnails.peek(key);
    _thumb = cached;
    if (cached != null) return;
    final client = state.client;
    final request = _request = state.thumbnails.request(key, () async {
      try {
        return (await client.thumbnail(widget.space, entry.path))?.bytes;
      } on ArthurDriveException catch (e) {
        if (e.status == 404) return null; // 項目不在了：記成沒有縮圖，不要每次捲過都再要
        rethrow;
      }
    });
    request.future.then((bytes) {
      if (mounted && _key == key && bytes != null) setState(() => _thumb = bytes);
    });
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final theme = Theme.of(context);
    final thumb = _thumb;
    final Widget picture = thumb != null && thumb.isNotEmpty
        ? Image.memory(thumb, fit: BoxFit.contain, gaplessPlayback: true, cacheWidth: 320,
            errorBuilder: (_, _, _) => Icon(iconFor(entry), size: 48, color: theme.colorScheme.onSurfaceVariant))
        : Icon(iconFor(entry), size: 48, color: entry.isDir ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant);
    final showCheck = widget.showCheck ?? (widget.selected || _hover);
    final onMore = widget.onMore;
    final tile = Material(
      color: widget.selected ? theme.colorScheme.secondaryContainer.withValues(alpha: 0.6) : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: widget.selected ? theme.colorScheme.primary : theme.colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Stack(children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Container(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                padding: const EdgeInsets.all(4),
                alignment: Alignment.center,
                child: picture,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 0, 6),
              child: Row(children: [
                Expanded(
                  child: Text(entry.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                ),
                SizedBox(
                  width: 32,
                  height: 32,
                  child: onMore == null
                      ? null
                      : Builder(
                          builder: (button) => IconButton(
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.more_vert, size: 18),
                            tooltip: '更多',
                            onPressed: () => onMore(button.findRenderObject()! as RenderBox),
                          ),
                        ),
                ),
              ]),
            ),
          ]),
          if (showCheck)
            Positioned(
              left: 2,
              top: 2,
              child: Checkbox(value: widget.selected, onChanged: (_) => widget.onCheck?.call()),
            ),
        ]),
      ),
    );
    if (!isDesktop) return tile;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: tile,
    );
  }
}

/// 資料夾資訊：先打開，大小與內含數目回來再補（資料夾很大時要算一下）。
class _FolderInfoDialog extends StatelessWidget {
  const _FolderInfoDialog({required this.entry, required this.location, required this.stats});
  final Entry entry;
  final String location;
  final Future<FolderStats> stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    Widget row(String name, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 80, child: Text(name, style: label)),
            Expanded(child: SelectableText(value)),
          ]),
        );
    return AlertDialog(
      title: const Text('資料夾資訊'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: FutureBuilder<FolderStats>(
          future: stats,
          builder: (context, snapshot) {
            final data = snapshot.data;
            final failed = snapshot.hasError;
            final pending = data == null && !failed;
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              row('名稱', entry.name),
              row('位置', location),
              row('大小', pending ? '計算中…' : (failed ? '—' : '${data!.truncated ? '至少 ' : ''}${formatBytes(data.size)}')),
              row('內含', pending ? '計算中…' : (failed ? '—' : '${data!.truncated ? '至少 ' : ''}${data.folders} 個資料夾、${data.files} 個檔案')),
              row('修改時間', entry.mtime == null ? '—' : formatDate(entry.mtime)),
              if (data != null && data.truncated)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('東西太多，沒有算完；實際的比這裡多。', style: label),
                ),
              if (failed)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    snapshot.error is OfflineException && (snapshot.error! as OfflineException).reason == OfflineReason.timeout
                        ? '算不出來：花太久了'
                        : '算不出來：${describeError(snapshot.error!)}',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ]);
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('關閉'))],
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
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('這個資料夾的空間：${formatBytes(quota.used)} / ${formatBytes(quota.limit)}', style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 4),
      LinearProgressIndicator(value: fraction),
    ]);
  }
}

/// 選一個資料夾（搬移的目的地）。只在同一個空間裡選，不能搬出被分享的範圍。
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

  String get _label =>
      [widget.space.id == 'drive' ? driveRootName : widget.space.name, ...splitPath(_path)].join(' / ');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('搬到：$_label', overflow: TextOverflow.ellipsis),
        leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
      ),
      body: _error != null
          ? Center(child: Text(AppScope.of(context, listen: false).describe(_error!)))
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
