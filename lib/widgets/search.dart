import 'package:arthur_drive/arthur_drive.dart';
import 'package:material_ui/material_ui.dart';

import 'common.dart';

/// 服務接受的搜尋字數上限。
const maxSearchLength = 200;

/// 一次最多列幾筆（跟服務一樣；被分享的人最上層合併好幾個分享的結果時也照這個數）。
const searchLimit = 200;

/// 名稱是否含有過濾的字（轉成 NFC、不分大小寫；跟服務的搜尋同一套比法）。
bool nameMatches(String name, String filter) {
  final f = normalizeName(filter).toLowerCase();
  return f.isEmpty || normalizeName(name).toLowerCase().contains(f);
}

/// 結果所在的位置，從搜尋的起點算起，例如「2026 / 春」；就在起點那一層寫「（這裡）」。
/// prefix 是被分享的人最上層那一層的分享名稱（「遺囑 / 2026」）。
String locationOf(String path, {String base = '', String? prefix}) {
  var parent = parentPath(path);
  if (base.isNotEmpty) {
    parent = parent == base ? '' : (parent.startsWith('$base/') ? parent.substring(base.length + 1) : parent);
  }
  final parts = [?prefix, ...parent.split('/').where((s) => s.isNotEmpty)];
  return parts.isEmpty ? '（這裡）' : parts.join(' / ');
}

/// 一筆結果：在哪個空間、哪一項、顯示的位置。
class SearchHit {
  const SearchHit(this.space, this.entry, this.location);
  final Space space;
  final Entry entry;
  final String location;
}

/// 清單上方的搜尋框：打字只過濾目前這一層，按 Enter（手機鍵盤的搜尋鍵）往下層找。
class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    this.focusNode,
    this.hint = '在這個資料夾裡找（按 Enter 連下層一起找）',
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        controller: controller,
        focusNode: focusNode,
        textInputAction: TextInputAction.search,
        maxLength: maxSearchLength,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          hintText: hint,
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(tooltip: '清除搜尋', icon: const Icon(Icons.close, size: 20), onPressed: onClear),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }
}

/// 往下層搜尋的結果，取代清單：標題、一列一筆（名稱＋所在位置）、結果太多時最下面說明。
class SearchResultsView extends StatelessWidget {
  const SearchResultsView({
    super.key,
    required this.title,
    required this.hits,
    required this.truncated,
    required this.loading,
    required this.onClear,
    required this.onOpen,
    required this.onMore,
    this.error,
    this.onRetry,
    this.problems = const [],
  });

  final String title;
  final List<SearchHit> hits;
  final bool truncated;
  final bool loading;
  final Object? error;
  final VoidCallback? onRetry;
  final VoidCallback onClear;
  final ValueChanged<SearchHit> onOpen;
  final void Function(SearchHit hit, RenderBox button) onMore;

  /// 合併好幾個空間的結果時，找不了的那幾個（「遺囑」：原因）。
  final List<String> problems;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    Widget body;
    if (loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(AppScope.of(context, listen: false).describe(error!), textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('重試')),
            ],
          ]),
        ),
      );
    } else {
      final divider = Divider(height: 1, thickness: 1, color: theme.colorScheme.outlineVariant);
      body = CustomScrollView(slivers: [
        if (hits.isEmpty)
          const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.only(top: 80), child: Center(child: Text('沒有找到'))))
        else
          DecoratedSliver(
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            sliver: SliverList.separated(
              itemCount: hits.length,
              separatorBuilder: (_, _) => divider,
              itemBuilder: (context, i) => _HitRow(hit: hits[i], onTap: () => onOpen(hits[i]), onMore: (b) => onMore(hits[i], b)),
            ),
          ),
        if (truncated)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('結果太多，只列出前 $searchLimit 筆；請把字打得更完整，或到下一層資料夾再找', style: small),
            ),
          ),
        // 合併好幾個分享時，沒找成的寫在最下面。
        for (final problem in problems)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(problem, style: TextStyle(color: theme.colorScheme.error)),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(title, style: theme.textTheme.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis)),
        TextButton.icon(onPressed: onClear, icon: const Icon(Icons.close, size: 18), label: const Text('清除搜尋')),
      ]),
      const SizedBox(height: 8),
      Expanded(child: body),
    ]);
  }
}

class _HitRow extends StatelessWidget {
  const _HitRow({required this.hit, required this.onTap, required this.onMore});
  final SearchHit hit;
  final VoidCallback onTap;
  final ValueChanged<RenderBox> onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = hit.entry;
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final details = [
      hit.location,
      if (entry.size != null) formatBytes(entry.size!),
      if (entry.mtime != null) formatDate(entry.mtime),
    ].join('・');
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 50),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
          child: Row(children: [
            Icon(iconFor(entry), size: 24, color: entry.isDir ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(entry.name, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(details, overflow: TextOverflow.ellipsis, style: small),
              ]),
            ),
            SizedBox(
              width: 44,
              child: Builder(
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
    );
  }
}
