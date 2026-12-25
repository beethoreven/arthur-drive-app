import 'dart:async';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../widgets/common.dart';
import '../widgets/search.dart';
import 'account_screen.dart';
import 'browser_screen.dart';
import 'preview_screen.dart';
import 'transfers_screen.dart';

/// 首頁「阿舍雲端硬碟」：擁有者直接是整個雲端硬碟；經由連結打開的直接是那一項（不能往上）；
/// 被分享的人一律先看到這一層，分享給他的項目列在底下（路徑顯示成「阿舍雲端硬碟 / 文件」）。
class SpacesScreen extends StatelessWidget {
  const SpacesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final spaces = AppScope.of(context).spaces;
    if (spaces.length == 1 && (spaces.single.id == 'drive' || spaces.single.id == 'link')) {
      return BrowserScreen(space: spaces.single, path: '', isRoot: true);
    }
    return const _SharedWithMe();
  }
}

/// 被分享的人的最上層：分享給他的項目，上方的搜尋框打字過濾名稱，按 Enter 到每個資料夾分享裡往下找。
class _SharedWithMe extends StatefulWidget {
  const _SharedWithMe();

  @override
  State<_SharedWithMe> createState() => _SharedWithMeState();
}

class _SharedWithMeState extends State<_SharedWithMe> {
  final _searchText = TextEditingController();
  final _searchFocus = FocusNode();
  String _filter = '';
  bool _searchOpen = false;
  String? _searchQuery;
  List<SearchHit>? _hits;
  bool _truncated = false;
  List<String> _problems = const [];
  int _generation = 0;
  bool _refreshing = false;

  @override
  void dispose() {
    _searchText.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool get _searching => _searchQuery != null;

  /// 資料夾分享各打一次搜尋，檔案分享直接比對名稱；合併成一份（照分享的順序，各自淺的先列）。
  Future<void> _runSearch(String text) async {
    final query = text.trim();
    if (query.isEmpty) return;
    final state = AppScope.of(context, listen: false);
    final generation = ++_generation;
    setState(() {
      _searchQuery = query;
      _hits = null;
      _truncated = false;
      _problems = const [];
    });
    final spaces = state.spaces;
    final replies = await Future.wait([
      for (final space in spaces)
        if (space.isFile)
          Future<Object?>.value(null)
        else
          state.client.search(space.id, '', query).then<Object?>((r) => r, onError: (Object e) => e),
    ]);
    if (!mounted || generation != _generation) return;
    var hits = <SearchHit>[];
    final problems = <String>[];
    var truncated = false;
    for (var i = 0; i < spaces.length; i++) {
      final space = spaces[i];
      final reply = replies[i];
      if (space.isFile) {
        if (nameMatches(space.name, query)) {
          hits.add(SearchHit(space, Entry(name: space.name, path: '', isDir: false, typeName: ''), '（這裡）'));
        }
      } else if (reply is SearchResults) {
        truncated |= reply.truncated;
        for (final entry in reply.entries) {
          hits.add(SearchHit(space, entry, locationOf(entry.path, prefix: space.name)));
        }
      } else if (reply != null) {
        if (reply is OfflineException) state.reportOffline(reply);
        problems.add('「${space.name}」找不了：${state.describe(reply)}');
      }
    }
    // 合併：淺的先列（照路徑的層數），同一層照原本的順序；總共最多 200 筆。
    final order = [for (var i = 0; i < hits.length; i++) (i, splitPath(hits[i].entry.path).length)];
    order.sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1));
    hits = [for (final (i, _) in order) hits[i]];
    if (hits.length > searchLimit) {
      hits = hits.sublist(0, searchLimit);
      truncated = true;
    }
    setState(() {
      _hits = hits;
      _truncated = truncated;
      _problems = problems;
    });
  }

  void _endSearch() {
    _generation++;
    _searchText.clear();
    setState(() {
      _filter = '';
      _searchQuery = null;
      _hits = null;
      _problems = const [];
      if (!isDesktop) _searchOpen = false;
    });
  }

  void _openSpace(Space space, String path) {
    if (_searching) _endSearch();
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => BrowserScreen(space: space, path: path)));
  }

  void _openHit(SearchHit hit) {
    final entry = hit.entry;
    // 整個分享就是一個檔案：打開那一項（有預覽與下載）。
    if (hit.space.isFile || entry.isDir) return _openSpace(hit.space, entry.path);
    if (entry.preview != null && entry.preview != PreviewKind.video) {
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PreviewScreen(space: hit.space, entry: entry)));
    } else {
      _openSpace(hit.space, parentPath(entry.path));
    }
  }

  void _changed() {
    if (_searchQuery != null) unawaited(_runSearch(_searchQuery!));
  }

  /// 工具列的「重新整理」：重新拿一次分享給這個人的項目，搜尋中的話也重新搜尋。
  Future<void> _refresh() async {
    final state = AppScope.of(context, listen: false);
    setState(() => _refreshing = true);
    await guarded(context, state.refreshSpaces);
    if (!mounted) return;
    setState(() => _refreshing = false);
    _changed();
  }

  /// 結果的 ⋮：跟資料夾裡一樣照權限列（整個分享就是一個檔案的，只能打開與下載），另外有「打開所在資料夾」。
  void _hitActions(SearchHit hit, RenderBox button) {
    final whole = hit.space.isFile;
    EntryMenu(
      context: context,
      space: hit.space,
      role: whole ? Role.viewer : hit.space.role,
      onChanged: _changed,
      onOpen: (_) => _openHit(hit),
      onOpenFolder: whole ? null : (folder) => _openSpace(hit.space, folder),
    ).show(hit.entry, at: rectOfBox(context, button), subtitle: hit.location);
  }

  void _focusSearch() {
    if (AppScope.of(context, listen: false).spaces.isEmpty) return;
    setState(() => _searchOpen = true);
    _searchFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final spaces = state.spaces;
    final visible = spaces.where((s) => nameMatches(s.name, _filter)).toList();
    final showField = spaces.isNotEmpty && (isDesktop || _searchOpen || _searching || _filter.isNotEmpty);
    Widget list;
    if (spaces.isEmpty) {
      list = const Center(child: Text('目前沒有分享給你的東西'));
    } else if (_searching) {
      list = SearchResultsView(
        title: '在「$driveRootName」裡找「$_searchQuery」${_hits == null ? '' : '：${_hits!.length} 筆'}',
        hits: _hits ?? const [],
        truncated: _truncated,
        loading: _hits == null,
        problems: _problems,
        onClear: _endSearch,
        onOpen: _openHit,
        onMore: _hitActions,
      );
    } else if (visible.isEmpty) {
      list = Center(child: Text('沒有名稱含有「${_filter.trim()}」的分享；按 Enter 連裡面一起找', textAlign: TextAlign.center));
    } else {
      list = RefreshIndicator(
        onRefresh: state.boot,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, color: theme.colorScheme.outlineVariant),
                  _SpaceRow(
                    icon: visible[i].isFile ? Icons.insert_drive_file_outlined : Icons.folder_shared_outlined,
                    name: visible[i].name,
                    detail: '權限：${visible[i].role.label}',
                    onTap: () => _openSpace(visible[i], ''),
                  ),
                ],
              ]),
            ),
          ],
        ),
      );
    }
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _endSearch(); // 搜尋結果按返回＝回到清單
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): _focusSearch,
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _focusSearch,
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_searching || _filter.isNotEmpty) _endSearch();
          },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
      appBar: AppBar(
        title: const Text(driveRootName),
        actions: [
          // 手機用下拉重新整理。
          if (isDesktop)
            IconButton(tooltip: '重新整理', icon: const Icon(Icons.refresh), onPressed: _refreshing ? null : _refresh),
          if (!isDesktop && spaces.isNotEmpty)
            IconButton(
              tooltip: '搜尋',
              icon: const Icon(Icons.search),
              onPressed: () {
                if (_searchOpen || _searching || _filter.isNotEmpty) return _endSearch();
                setState(() => _searchOpen = true);
                _searchFocus.requestFocus();
              },
            ),
          const TransfersButton(),
          const AccountButton(),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          OfflineBanner(onRetry: state.boot),
          const UploadProgressStrip(),
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120 + 32),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (showField) ...[
                      SearchField(
                        controller: _searchText,
                        focusNode: _searchFocus,
                        hint: '在分享給你的項目裡找（按 Enter 連裡面一起找）',
                        onChanged: (value) => setState(() => _filter = value),
                        onSubmitted: _runSearch,
                        onClear: _endSearch,
                      ),
                      const SizedBox(height: 12),
                    ],
                    Expanded(child: list),
                  ]),
                ),
              ),
            ),
          ),
        ],
      ),
          ),
        ),
      ),
    );
  }
}

class _SpaceRow extends StatelessWidget {
  const _SpaceRow({required this.icon, required this.name, required this.detail, required this.onTap});
  final IconData icon;
  final String name;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 50),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(children: [
            Icon(icon, size: 24, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, overflow: TextOverflow.ellipsis),
                Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
      ),
    );
  }
}
