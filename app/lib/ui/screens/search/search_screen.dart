import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_motion.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../widgets/nexa_components.dart';
import '../../navigation/file_opener.dart';

enum _SearchFilter { all, folders, files }

/// Focused, full-screen cloud search. Queries are debounced and request
/// generations prevent a slow earlier response from replacing a newer query.
/// Recent queries are kept locally so an empty search still has a quiet point
/// of departure.
class SearchScreen extends StatefulWidget {
  final Api api;
  final String initialQuery;
  const SearchScreen({super.key, required this.api, this.initialQuery = ''});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _recentKey = 'nexadrive.search.recent_queries';
  static const _recentLimit = 6;

  final SearchController _controller = SearchController();
  Timer? _debounce;
  List<FileEntry> _results = const [];
  bool _loading = false;
  bool _searched = false;
  String _query = '';
  String? _error;
  int _requestGeneration = 0;
  _SearchFilter _filter = _SearchFilter.all;
  List<String> _recents = const [];
  int _recentsRevision = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRecents());
    if (widget.initialQuery.trim().isNotEmpty) {
      _controller.text = widget.initialQuery;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onChanged(widget.initialQuery);
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _requestGeneration++;
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    final generation = ++_requestGeneration;
    setState(() {
      _query = q;
      _searched = q.isNotEmpty;
      _results = const [];
      _loading = q.isNotEmpty;
      _error = null;
      _filter = _SearchFilter.all;
    });
    if (q.isEmpty) return;
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _run(q, generation),
    );
  }

  Future<void> _run(String query, int generation) async {
    try {
      final raw = await widget.api.searchFiles(query);
      if (!mounted || generation != _requestGeneration || query != _query) {
        return;
      }
      final entries = raw.map(FileEntry.fromJson).toList(growable: false);
      setState(() {
        _results = entries;
        _loading = false;
        _error = null;
      });
      unawaited(_rememberRecent(query));
    } catch (_) {
      if (!mounted || generation != _requestGeneration || query != _query) {
        return;
      }
      setState(() {
        _loading = false;
        _error = 'Check your connection and try searching again.';
      });
    }
  }

  void _retry() {
    if (_query.isEmpty) return;
    _debounce?.cancel();
    final generation = ++_requestGeneration;
    setState(() {
      _loading = true;
      _error = null;
      _results = const [];
    });
    _run(_query, generation);
  }

  void _clear() {
    _controller.clear();
    _onChanged('');
  }

  List<FileEntry> get _visibleResults => switch (_filter) {
        _SearchFilter.all => _results,
        _SearchFilter.folders =>
          _results.where((entry) => entry.isFolder).toList(growable: false),
        _SearchFilter.files =>
          _results.where((entry) => !entry.isFolder).toList(growable: false),
      };

  int get _folderCount => _results.where((entry) => entry.isFolder).length;
  int get _fileCount => _results.where((entry) => !entry.isFolder).length;

  void _open(FileEntry entry) {
    FileOpener.open(
      context,
      api: widget.api,
      entry: entry,
      siblings: _results,
    );
  }

  // ------------------------------------------------------------- recents

  /// Case-insensitive de-duplication, newest first, with a hard cap. Keeps the
  /// most recent spelling of a query and drops blank entries entirely.
  static List<String> _dedupe(Iterable<String> values) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in values) {
      final value = raw.trim();
      if (value.isEmpty) continue;
      if (!seen.add(value.toLowerCase())) continue;
      result.add(value);
      if (result.length == _recentLimit) break;
    }
    return List<String>.unmodifiable(result);
  }

  Future<void> _loadRecents() async {
    final revision = _recentsRevision;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_recentKey) ?? const <String>[];
      if (!mounted || revision != _recentsRevision) return;
      setState(() => _recents = _dedupe(stored));
    } catch (_) {
      // Recents are a convenience; a storage failure must not break search.
    }
  }

  Future<void> _rememberRecent(String query) async {
    final value = query.trim();
    if (value.isEmpty) return;
    final updated = _dedupe(<String>[value, ..._recents]);
    _recentsRevision++;
    if (mounted) setState(() => _recents = updated);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentKey, updated);
    } catch (_) {
      // Keep the in-memory list usable even if persistence is unavailable.
    }
  }

  Future<void> _clearRecents() async {
    _recentsRevision++;
    setState(() => _recents = const []);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_recentKey);
    } catch (_) {
      // The visible list is already cleared.
    }
  }

  void _useRecent(String query) {
    if (query.trim().isEmpty) return;
    _controller.text = query;
    _onChanged(query);
  }

  // -------------------------------------------------------------- filters

  void _selectFilter(_SearchFilter filter) {
    if (_filter == filter) return;
    setState(() => _filter = filter);
  }

  String _filterName(_SearchFilter filter) => switch (filter) {
        _SearchFilter.all => 'All',
        _SearchFilter.folders => 'Folders',
        _SearchFilter.files => 'Files',
      };

  int _filterCount(_SearchFilter filter) => switch (filter) {
        _SearchFilter.all => _results.length,
        _SearchFilter.folders => _folderCount,
        _SearchFilter.files => _fileCount,
      };

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    Widget row(FileEntry entry) => NexaFileTile(
          entry: entry,
          grouped: true,
          onTap: _open,
          showChevron: true,
          subtitle: '${entry.isFolder ? 'Folder' : Format.bytes(entry.size)} · '
              '${entry.path == entry.name ? 'My files' : entry.path}',
        );

    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: NexaPage(
          title: 'Search',
          subtitle: _query.isEmpty
              ? 'Files, folders and photos'
              : _loading
                  ? 'Searching…'
                  : 'Results for “$_query”',
          leading: const NexaBackButton(),
          padding: const EdgeInsets.fromLTRB(
            AppDimens.pageMargin,
            0,
            AppDimens.pageMargin,
            AppDimens.space16,
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ExpressiveSearchField(
                controller: _controller,
                onChanged: _onChanged,
                onSubmitted: _onChanged,
                onClear: _clear,
              ),
              if (_query.isNotEmpty && _error == null) ...[
                const SizedBox(height: AppDimens.space12),
                _buildFilters(),
              ],
              const SizedBox(height: AppDimens.space8),
              Expanded(
                child: NexaStateSwitcher(
                  stateKey: ValueKey(_stateKey),
                  child: _buildResults(row),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One of the five explicit states used by [NexaStateSwitcher].
  String get _stateKey {
    if (!_searched || _query.isEmpty) return 'idle';
    if (_error != null) return 'error';
    if (_loading) return 'loading';
    if (_results.isEmpty || _visibleResults.isEmpty) return 'empty';
    return 'content';
  }

  Widget _buildFilters() {
    return Align(
      alignment: Alignment.centerLeft,
      child: NexaFilterBar<_SearchFilter>(
        semanticsLabel: 'Search result filters',
        selected: _filter,
        onSelected: _selectFilter,
        options: [
          for (final filter in _SearchFilter.values)
            NexaFilterOption<_SearchFilter>(
              value: filter,
              label: _filterName(filter),
              icon: switch (filter) {
                _SearchFilter.all => Icons.apps_rounded,
                _SearchFilter.folders => Icons.folder_outlined,
                _SearchFilter.files => Icons.description_outlined,
              },
              count: _loading || _results.isEmpty ? null : _filterCount(filter),
            ),
        ],
      ),
    );
  }

  Widget _buildResults(Widget Function(FileEntry) row) {
    switch (_stateKey) {
      case 'idle':
        return _buildIdle();
      case 'loading':
        return _SearchLoading(query: _query);
      case 'error':
        return _QuietState(
          icon: Icons.cloud_off_rounded,
          tone: NexaTone.error,
          title: "Search didn't finish — try again",
          message: '“$_query” · $_error',
          actionLabel: 'Retry',
          onAction: _retry,
          primaryAction: true,
        );
      case 'empty':
        return _buildEmpty();
      default:
        return _buildContent(row);
    }
  }

  Widget _buildIdle() {
    if (_recents.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          AppDimens.pageMargin,
          AppDimens.space8,
          AppDimens.pageMargin,
          AppDimens.space24,
        ),
        children: const [
          _QuietState(
            icon: Icons.search_rounded,
            tone: NexaTone.tertiary,
            title: 'Nothing here yet',
            message: 'Start typing to find files and folders. Recent searches '
                'will settle here.',
          ),
          SizedBox(height: AppDimens.space12),
          NexaContextualPanel(
            compact: true,
            icon: Icons.tune_rounded,
            tone: NexaTone.secondary,
            title: 'Search across your cloud',
            message:
                'Results include matching folders and files. Filter them after '
                'the search finishes.',
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space8,
        AppDimens.pageMargin,
        AppDimens.space24,
      ),
      children: [
        NexaIllustratedPanel(
          size: NexaIllustratedSize.compact,
          tone: NexaTone.secondary,
          icon: Icons.history_rounded,
          title: 'Recent searches',
          description: 'Tap a query to run it again.',
          action: NexaTextButton(
            onPressed: _clearRecents,
            child: const Text('Clear recent'),
          ),
        ),
        const SizedBox(height: AppDimens.space12),
        NexaGroupedSurface(
          children: [
            for (final recent in _recents)
              _RecentQueryRow(
                query: recent,
                onTap: () => _useRecent(recent),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildEmpty() {
    if (_results.isEmpty) {
      return _QuietState(
        icon: Icons.search_off_rounded,
        tone: NexaTone.warm,
        title: 'No matches for “$_query”',
        message: 'Try a shorter name or a different word.',
        actionLabel: 'Clear search',
        actionIcon: Icons.close_rounded,
        onAction: _clear,
      );
    }

    final noun = _filter == _SearchFilter.folders ? 'folders' : 'files';
    return _QuietState(
      icon: Icons.filter_list_off_rounded,
      tone: NexaTone.secondary,
      title: 'No $noun found',
      message: 'Switch the filter to see other matching items.',
      actionLabel: 'Show all results',
      onAction: () => _selectFilter(_SearchFilter.all),
    );
  }

  Widget _buildContent(Widget Function(FileEntry) row) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _visibleResults;
    final folders = visible.where((entry) => entry.isFolder).toList();
    final files = visible.where((entry) => !entry.isFolder).toList();
    final countLabel =
        '${visible.length} matching ${visible.length == 1 ? 'item' : 'items'}';

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space4,
        AppDimens.pageMargin,
        AppDimens.space24,
      ),
      children: [
        Row(
          children: [
            const NexaExpressiveBadge(
              icon: Icons.manage_search_rounded,
              tone: NexaTone.primary,
              active: true,
              size: AppDimens.iconTile,
              iconSize: 20,
              sides: 10,
            ),
            const SizedBox(width: AppDimens.space12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    label: countLabel,
                    container: true,
                    child: ExcludeSemantics(
                      child: Text(
                        countLabel,
                        style: AppTextStyle.expressiveRow.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    'for “$_query”',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodySmall.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (folders.isNotEmpty) ...[
          _SearchHeader('Folders', count: folders.length, folder: true),
          _SearchGroup(entries: folders, row: row, tone: NexaTone.warm),
        ],
        if (files.isNotEmpty) ...[
          if (folders.isNotEmpty) const SizedBox(height: AppDimens.space12),
          _SearchHeader('Files', count: files.length),
          _SearchGroup(entries: files, row: row),
        ],
      ],
    );
  }
}

/// A distinctive filled discovery field: the leading mark changes shape when
/// focused or holding a query, while the field stays a soft tonal pill.
class _ExpressiveSearchField extends StatefulWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  const _ExpressiveSearchField({
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
  });

  @override
  State<_ExpressiveSearchField> createState() => _ExpressiveSearchFieldState();
}

class _ExpressiveSearchFieldState extends State<_ExpressiveSearchField> {
  final FocusNode _focus = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    widget.controller.addListener(_onText);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    widget.controller.removeListener(_onText);
    _focus.dispose();
    super.dispose();
  }

  void _onFocus() => setState(() => _focused = _focus.hasFocus);
  void _onText() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = _focused || widget.controller.text.isNotEmpty;
    final duration = AppMotion.resolve(context, AppMotion.fast);
    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.curveFor(context, AppMotion.standard),
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space8,
        AppDimens.space6,
        AppDimens.space4,
        AppDimens.space6,
      ),
      decoration: BoxDecoration(
        color: _focused ? scheme.surfaceContainerHigh : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppShape.pill),
        border: Border.all(
          color: _focused ? scheme.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          NexaStateShape(
            active: active,
            color: active
                ? scheme.primaryContainer
                : scheme.surfaceContainerHighest,
            size: AppDimens.iconTile,
            sides: 10,
            child: Icon(
              Icons.search_rounded,
              size: AppDimens.iconMedium,
              color:
                  active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: AppDimens.space8),
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              textInputAction: TextInputAction.search,
              style: AppTextStyle.bodyLarge.copyWith(color: scheme.onSurface),
              decoration: InputDecoration(
                hintText: 'Search your files',
                hintStyle: AppTextStyle.bodyLarge.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.space4,
                  vertical: AppDimens.space12,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Clear search',
            onPressed: widget.controller.text.isEmpty ? null : widget.onClear,
            icon: Icon(
              Icons.close_rounded,
              color: widget.controller.text.isEmpty
                  ? scheme.onSurfaceVariant.withValues(alpha: 0.35)
                  : scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentQueryRow extends StatelessWidget {
  final String query;
  final VoidCallback onTap;

  const _RecentQueryRow({required this.query, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Recent search: $query',
      hint: 'Runs this search again',
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppDimens.space16,
                vertical: AppDimens.space12,
              ),
              child: Row(
                children: [
                  NexaExpressiveBadge(
                    icon: Icons.history_rounded,
                    tone: NexaTone.secondary,
                    size: AppDimens.iconTile,
                    iconSize: 20,
                  ),
                  const SizedBox(width: AppDimens.space12),
                  Expanded(
                    child: Text(
                      query,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.expressiveRow.copyWith(
                        color: scheme.onSurface,
                        fontSize: 15,
                        height: 20 / 15,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.north_west_rounded,
                    size: AppDimens.iconSmall,
                    color: scheme.onSurfaceVariant,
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

class _SearchLoading extends StatelessWidget {
  final String query;
  const _SearchLoading({required this.query});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space8,
        AppDimens.pageMargin,
        AppDimens.space24,
      ),
      children: [
        NexaContextualPanel(
          compact: true,
          icon: Icons.search_rounded,
          tone: NexaTone.tertiary,
          active: true,
          title: 'Searching your files…',
          message: 'Looking for “$query” in names, folders and paths.',
        ),
        const SizedBox(height: AppDimens.space16),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppShape.pill),
          child: const LinearProgressIndicator(minHeight: 6),
        ),
        const SizedBox(height: AppDimens.space16),
        for (var i = 0; i < 3; i++) ...[
          Container(
            height: 64,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppShape.group),
            ),
          ),
          const SizedBox(height: AppDimens.space8),
        ],
      ],
    );
  }
}

/// An expressive discovery state with a clear illustration, short explanation
/// and one meaningful next step.
class _QuietState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final bool primaryAction;
  final NexaTone tone;

  const _QuietState({
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.primaryAction = false,
    this.tone = NexaTone.secondary,
  });

  @override
  Widget build(BuildContext context) {
    final hasAction = actionLabel != null && onAction != null;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: AppDimens.space16),
        child: NexaIllustratedPanel(
          tone: tone,
          icon: icon,
          title: title,
          description: message,
          silhouette: tone == NexaTone.error
              ? NexaOrganicKind.softBurst
              : NexaOrganicKind.deepFlower,
          action: !hasAction
              ? null
              : SizedBox(
                  height: AppDimens.touchTarget,
                  child: primaryAction
                      ? NexaFilledButton(
                          onPressed: onAction,
                          icon: const Icon(
                            Icons.refresh_rounded,
                            size: AppDimens.iconSmall,
                          ),
                          child: Text(actionLabel!),
                        )
                      : NexaTextButton(
                          onPressed: onAction,
                          icon: actionIcon == null
                              ? null
                              : Icon(actionIcon!, size: AppDimens.iconSmall),
                          child: Text(actionLabel!),
                        ),
                ),
        ),
      ),
    );
  }
}

class _SearchHeader extends StatelessWidget {
  final String title;
  final int count;
  final bool folder;
  const _SearchHeader(this.title, {required this.count, this.folder = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space4,
        AppDimens.space16,
        AppDimens.space4,
        AppDimens.space8,
      ),
      child: Row(
        children: [
          NexaExpressiveBadge(
            icon: folder ? Icons.folder_rounded : Icons.description_outlined,
            tone: folder ? NexaTone.warm : NexaTone.neutral,
            active: folder,
            size: 34,
            iconSize: 18,
            sides: 10,
          ),
          const SizedBox(width: AppDimens.space8),
          Expanded(
            child: Text(
              title,
              style: AppTextStyle.groupTitle.copyWith(
                color: scheme.onSurface,
              ),
            ),
          ),
          NexaTonalPill(
            '$count',
            tone: folder ? NexaTone.warm : NexaTone.secondary,
          ),
        ],
      ),
    );
  }
}

/// A group of search hits in one continuous rounded tonal surface with quiet
/// inset seams, so a result list reads as a pane rather than stacked cards.
class _SearchGroup extends StatelessWidget {
  final List<FileEntry> entries;
  final Widget Function(FileEntry) row;
  final NexaTone? tone;

  const _SearchGroup({required this.entries, required this.row, this.tone});

  @override
  Widget build(BuildContext context) {
    return NexaGroupedSurface(
      tone: tone,
      children: [for (final entry in entries) row(entry)],
    );
  }
}
