import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/design/nexa_surfaces.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/file_kind.dart';
import '../../../services/api.dart';
import '../../widgets/nexa_compositions.dart';
import '../../widgets/nexa_expressive.dart';
import '../../widgets/nexa_file_glyph.dart';
import '../../widgets/nexa_text_field.dart';

/// One created share link.
class _ShareLink {
  const _ShareLink({
    required this.fileName,
    required this.url,
    required this.id,
    this.isLink = true,
  });

  final String fileName;
  final String url;
  final String id;

  /// False for a direct share with another account (no URL to copy).
  final bool isLink;
}

/// Material 3 "Share" sheet.
///
/// ## Honesty contract
///
/// Selecting four files creates four real share links — one per file. The
/// sheet never claims to share more than it actually shared, and it reports
/// per-file failures instead of hiding them.
class FileShareSheet extends StatefulWidget {
  final Api api;
  final List<FileEntry> files;
  const FileShareSheet({super.key, required this.api, required this.files});

  @override
  State<FileShareSheet> createState() => _FileShareSheetState();
}

class _FileShareSheetState extends State<FileShareSheet> {
  String _permission = 'view';
  bool _busy = false;
  bool _retrying = false;

  /// Attempts completed in the current run, including failures. The progress
  /// bar must never claim that every attempted link was created.
  int _processedCount = 0;
  int _totalToProcess = 0;
  final List<_ShareLink> _links = <_ShareLink>[];
  final Map<String, String> _failures = <String, String>{};
  String? _sharedWith;
  String? _error;

  /// `link` shares with anyone holding the URL; `person` shares with another
  /// NexaDrive account. Folders can only use `person`, because a public link
  /// resolves to a single file download.
  late String _mode = _hasFolder ? 'person' : 'link';
  final TextEditingController _recipient = TextEditingController();

  bool get _hasFolder => widget.files.any((f) => f.isFolder);

  /// Results stay on screen after creation and while retrying failed files.
  /// During the first creation pass the form stays visible with progress.
  bool get _showingResults =>
      (_links.isNotEmpty || _failures.isNotEmpty) && (!_busy || _retrying);

  @override
  void dispose() {
    _recipient.dispose();
    super.dispose();
  }

  String get _baseUrl =>
      (widget.api.session.serverUrl ?? '').replaceAll(RegExp(r'/+$'), '');

  Future<void> _create({List<FileEntry>? only}) async {
    final targets = only ?? widget.files;
    if (targets.isEmpty || _busy) return;
    final recipient = _recipient.text.trim();
    if (_mode == 'link' && _baseUrl.isEmpty) {
      setState(
          () => _error = 'No server address is configured for this session.');
      return;
    }
    if (_mode == 'person' && recipient.isEmpty) {
      setState(() => _error = 'Enter the NexaDrive username to share with.');
      return;
    }
    final retrying = only != null;
    setState(() {
      _busy = true;
      _retrying = retrying;
      _error = null;
      _processedCount = 0;
      _totalToProcess = targets.length;
      if (!retrying) {
        _links.clear();
        _failures.clear();
        _sharedWith = null;
      }
      if (_mode == 'person') _sharedWith = recipient;
    });

    final permission = _permission == 'view' ? 'read' : 'write';
    var createdNow = 0;
    for (final file in targets) {
      try {
        final result = await widget.api.createShare(
          path: file.path,
          permission: permission,
          username: _mode == 'person' ? recipient : null,
        );
        final token = result['token']?.toString() ?? '';
        final id = result['id']?.toString() ?? '';
        if (_mode == 'person') {
          _links.add(
            _ShareLink(
              fileName: file.name,
              url: 'Shared with $recipient',
              id: id,
              isLink: false,
            ),
          );
          _failures.remove(file.name);
          createdNow++;
        } else if (token.isEmpty) {
          _failures[file.name] = 'The server did not return a link token.';
        } else {
          _links.add(
            _ShareLink(
              fileName: file.name,
              url: '$_baseUrl/api/share/$token/download',
              id: id,
            ),
          );
          _failures.remove(file.name);
          createdNow++;
        }
      } catch (e) {
        _failures[file.name] = e.toString();
      }
      if (!mounted) return;
      setState(() => _processedCount++);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _retrying = false;
    });
    if (createdNow > 0) _announceCreated(createdNow);
  }

  Future<void> _retryFailed() async {
    final failed = widget.files
        .where((file) => _failures.containsKey(file.name))
        .toList(growable: false);
    if (failed.isEmpty || _busy) return;
    await _create(only: failed);
  }

  void _announceCreated(int created) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            created == 1 ? 'Share link ready' : '$created share links ready',
          ),
        ),
      );
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text('$label copied')));
  }

  /// Revokes every link created by this sheet. A revoked link stops working
  /// immediately because the server deletes the row outright.
  Future<void> _removeAll() async {
    if (_busy) return;
    setState(() => _busy = true);
    final failed = <String>[];
    for (final link in List<_ShareLink>.of(_links)) {
      if (link.id.isEmpty) {
        failed.add(link.fileName);
        continue;
      }
      try {
        await widget.api.deleteShare(link.id);
        if (mounted) setState(() => _links.removeWhere((l) => l.id == link.id));
      } catch (e) {
        failed.add(link.fileName);
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (failed.isNotEmpty) {
        _error = 'Some links could not be revoked: ${failed.join(', ')}';
      }
    });
    if (_links.isEmpty && _failures.isEmpty && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final secondary = scheme.onSurfaceVariant;
    final single = widget.files.length == 1;
    final anyLink = _links.any((l) => l.isLink);
    final failedEntries = _failures.entries.toList(growable: false);

    return SafeArea(
      child: Padding(
        // Stop the sheet above the keyboard so the recipient field stays visible.
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppDimens.pageMargin,
            AppDimens.space16,
            AppDimens.pageMargin,
            AppDimens.space20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NexaStateShape(
                    active: true,
                    color: scheme.primaryContainer,
                    size: AppDimens.iconTileLarge,
                    child: Icon(
                      Icons.share_outlined,
                      color: scheme.onPrimaryContainer,
                      size: AppDimens.iconMedium,
                    ),
                  ),
                  const SizedBox(width: AppDimens.space12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          single
                              ? 'Share "${widget.files.first.name}"'
                              : 'Share ${widget.files.length} items',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.expressiveRow.copyWith(
                            fontSize: 20,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: AppDimens.space4),
                        Text(
                          single
                              ? FileKind.label(widget.files.first.category)
                              : _mode == 'person'
                                  ? 'Each file is shared with the same person'
                                  : 'Each file gets its own link',
                          style: AppTextStyle.bodySmall.copyWith(
                            color: secondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip:
                        MaterialLocalizations.of(context).closeButtonTooltip,
                    onPressed: () => Navigator.maybePop(context),
                    icon: Icon(
                      Icons.close_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppDimens.space12),
              _SelectedItemsSummary(
                files: widget.files,
                hasFolder: _hasFolder,
              ),
              if (_hasFolder && !_showingResults) ...{
                const SizedBox(height: AppDimens.space8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.folder_outlined,
                      size: AppDimens.iconSmall,
                      color: secondary,
                    ),
                    const SizedBox(width: AppDimens.space6),
                    Expanded(
                      child: Text(
                        widget.files.length > 1
                            ? 'Includes a folder, so this selection can only be shared with a person.'
                            : 'Folders are shared privately with one NexaDrive account.',
                        style:
                            AppTextStyle.bodySmall.copyWith(color: secondary),
                      ),
                    ),
                  ],
                ),
              },
              const SizedBox(height: AppDimens.space16),
              if (_showingResults)
                _ShareResults(
                  links: _links,
                  failures: failedEntries,
                  total: widget.files.length,
                  sharedWith: _sharedWith,
                  busy: _busy && _retrying,
                  processed: _processedCount,
                  processingTotal: _totalToProcess,
                  onCopy: (link) => _copy(link.url, link.fileName),
                  onCopyAll: () => _copy(
                    _links.where((l) => l.isLink).map((l) => l.url).join('\n'),
                    '${_links.where((l) => l.isLink).length} links',
                  ),
                )
              else ...{
                if (!_hasFolder) ...{
                  SizedBox(
                    width: double.infinity,
                    child: NexaFilterBar<String>(
                      semanticsLabel: 'Share audience',
                      options: const [
                        NexaFilterOption<String>(
                          value: 'link',
                          label: 'Anyone with link',
                          icon: Icons.link_rounded,
                        ),
                        NexaFilterOption<String>(
                          value: 'person',
                          label: 'A person',
                          icon: Icons.person_outline_rounded,
                        ),
                      ],
                      selected: _mode,
                      onSelected: _busy
                          ? (_) {}
                          : (value) => setState(() => _mode = value),
                    ),
                  ),
                  const SizedBox(height: AppDimens.space12),
                },
                Text(
                  _mode == 'link'
                      ? 'Anyone with the link can '
                          '${_permission == 'view' ? 'view' : 'download'} '
                          '${single ? 'this file' : 'these files'} until you revoke it.'
                      : 'Folders and files shared this way stay private to that '
                          'NexaDrive account.',
                  style: AppTextStyle.bodySmall.copyWith(color: secondary),
                ),
                const SizedBox(height: AppDimens.space12),
                if (_mode == 'person') ...{
                  NexaTextField(
                    controller: _recipient,
                    enabled: !_busy,
                    label: 'NexaDrive username',
                    prefixIcon: const Icon(Icons.alternate_email_rounded),
                    textInputAction: TextInputAction.done,
                  ),
                  const SizedBox(height: AppDimens.space12),
                },
                SizedBox(
                  width: double.infinity,
                  child: NexaFilterBar<String>(
                    semanticsLabel: 'Link permission',
                    options: const [
                      NexaFilterOption<String>(
                        value: 'view',
                        label: 'View only',
                        icon: Icons.visibility_outlined,
                      ),
                      NexaFilterOption<String>(
                        value: 'download',
                        label: 'Download',
                        icon: Icons.download_outlined,
                      ),
                    ],
                    selected: _permission,
                    onSelected: _busy
                        ? (_) {}
                        : (value) => setState(() => _permission = value),
                  ),
                ),
              },
              if (_busy && !_showingResults && _processedCount > 0) ...{
                const SizedBox(height: AppDimens.space16),
                LinearProgressIndicator(
                  value: _totalToProcess == 0
                      ? null
                      : _processedCount / _totalToProcess,
                ),
                const SizedBox(height: AppDimens.space8),
                Text(
                  'Sharing files… ($_processedCount of $_totalToProcess)',
                  style: AppTextStyle.bodySmall.copyWith(color: secondary),
                ),
              },
              if (_failures.isNotEmpty && !_showingResults && !_busy) ...{
                const SizedBox(height: AppDimens.space12),
                for (final entry in _failures.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppDimens.space4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: AppDimens.iconSmall,
                          color: scheme.error,
                        ),
                        const SizedBox(width: AppDimens.space8),
                        Expanded(
                          child: Text(
                            '${entry.key}: ${entry.value}',
                            style: AppTextStyle.bodySmall.copyWith(
                              color: scheme.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              },
              if (_error != null) ...{
                const SizedBox(height: AppDimens.space12),
                Text(
                  _error!,
                  style: AppTextStyle.bodySmall.copyWith(color: scheme.error),
                ),
              },
              const SizedBox(height: AppDimens.space20),
              if (_showingResults) ...{
                if (failedEntries.isNotEmpty) ...{
                  FilledButton.icon(
                    onPressed: _busy ? null : _retryFailed,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: const StadiumBorder(),
                    ),
                    icon: _busy
                        ? SizedBox(
                            width: AppDimens.iconSmall,
                            height: AppDimens.iconSmall,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.onPrimary,
                            ),
                          )
                        : const Icon(Icons.refresh_rounded,
                            size: AppDimens.iconSmall),
                    label: Text(
                      'Retry ${failedEntries.length} failed '
                      '${failedEntries.length == 1 ? 'file' : 'files'}',
                    ),
                  ),
                  const SizedBox(height: AppDimens.space8),
                },
                if (_links.isNotEmpty) ...{
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _removeAll,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(
                      Icons.link_off_rounded,
                      size: AppDimens.iconSmall,
                    ),
                    label: Text(
                      anyLink
                          ? (_links.length == 1 ? 'Revoke link' : 'Revoke all')
                          : 'Remove access',
                    ),
                  ),
                  const SizedBox(height: AppDimens.space4),
                },
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('Close'),
                ),
              } else ...{
                FilledButton.icon(
                  onPressed: _busy ? null : _create,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: const StadiumBorder(),
                  ),
                  icon: _busy
                      ? SizedBox(
                          width: AppDimens.iconSmall,
                          height: AppDimens.iconSmall,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: scheme.onPrimary,
                          ),
                        )
                      : Icon(
                          _mode == 'person'
                              ? Icons.person_add_alt_rounded
                              : Icons.add_link_rounded,
                          size: AppDimens.iconSmall,
                        ),
                  label: Text(
                    _mode == 'person'
                        ? (single
                            ? 'Share with person'
                            : 'Share ${widget.files.length} files')
                        : (single
                            ? 'Create link'
                            : 'Create ${widget.files.length} links'),
                  ),
                ),
                const SizedBox(height: AppDimens.space4),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('Close'),
                ),
              },
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact selected-item identities at the top of the share sheet.
///
/// The first three rows show what is being shared; extra items collapse into
/// one honest count row. Folders carry a visible unlockable "Folder" pill.
class _SelectedItemsSummary extends StatelessWidget {
  final List<FileEntry> files;
  final bool hasFolder;

  const _SelectedItemsSummary({required this.files, required this.hasFolder});

  static const int _visibleLimit = 3;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = files.take(_visibleLimit).toList(growable: false);
    final remaining = files.length - visible.length;
    final countLabel =
        '${files.length} ${files.length == 1 ? 'item' : 'items'}';

    Widget row(FileEntry file) => Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.space10,
            vertical: AppDimens.space6,
          ),
          child: Row(
            children: [
              Container(
                width: AppDimens.iconTile,
                height: AppDimens.iconTile,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(AppShape.control),
                ),
                child: file.isFolder
                    ? NexaFileGlyph.folder(size: 24)
                    : NexaFileGlyph(
                        name: file.name,
                        type: file.type,
                        size: 28,
                      ),
              ),
              const SizedBox(width: AppDimens.space10),
              Expanded(
                child: Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.expressiveRow.copyWith(
                    color: scheme.onSurface,
                    fontSize: 14,
                  ),
                ),
              ),
              if (file.isFolder) ...{
                const SizedBox(width: AppDimens.space6),
                const NexaTonalPill('Folder', tone: NexaTone.warm),
              },
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              'SELECTED',
              style: AppTextStyle.labelMedium.copyWith(
                color: scheme.primary,
              ),
            ),
            const Spacer(),
            NexaTonalPill(
              countLabel,
              tone: hasFolder ? NexaTone.warm : NexaTone.secondary,
            ),
          ],
        ),
        const SizedBox(height: AppDimens.space8),
        _ResultGroup(
          children: [
            for (final file in visible) row(file),
            if (remaining > 0)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.space10,
                  vertical: AppDimens.space10,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.more_horiz_rounded,
                      size: AppDimens.iconSmall,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppDimens.space10),
                    Text(
                      '$remaining more selected',
                      style: AppTextStyle.bodySmall.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Deliberate post-create presentation: created links, per-file failures and
/// an honest partial-success state.
class _ShareResults extends StatelessWidget {
  final List<_ShareLink> links;
  final List<MapEntry<String, String>> failures;
  final int total;
  final String? sharedWith;
  final bool busy;
  final int processed;
  final int processingTotal;
  final ValueChanged<_ShareLink> onCopy;
  final VoidCallback onCopyAll;

  const _ShareResults({
    required this.links,
    required this.failures,
    required this.total,
    required this.sharedWith,
    required this.busy,
    required this.processed,
    required this.processingTotal,
    required this.onCopy,
    required this.onCopyAll,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final secondary = scheme.onSurfaceVariant;
    final ok = links.length;
    final failed = failures.length;
    final linkCount = links.where((l) => l.isLink).length;
    final personOnly = ok > 0 && linkCount == 0;
    final attempted = ok + failed;
    final partitionTotal = attempted > 0 ? attempted : total;

    final String headline;
    final String message;
    final IconData icon;
    final NexaTone tone;
    if (failed == 0) {
      tone = NexaTone.primary;
      icon = Icons.check_circle_outline_rounded;
      if (personOnly) {
        headline = ok == 1
            ? 'Shared with ${sharedWith ?? 'person'}'
            : 'Shared $ok files with ${sharedWith ?? 'person'}';
        message = ok == 1
            ? 'That account can now open this item.'
            : 'That account can now open these files.';
      } else {
        headline = ok == 1 ? 'Link ready to share' : '$ok links ready to share';
        message = ok == 1
            ? 'Copy the link now or find it later in Shared.'
            : 'Each file has its own link. Copy one or all of them now.';
      }
    } else if (ok == 0) {
      tone = NexaTone.error;
      icon = Icons.error_outline_rounded;
      headline = failed == 1
          ? "Couldn't share this file"
          : "Couldn't share $failed files";
      message =
          'No links were created. Check the failure details and try again.';
    } else {
      tone = NexaTone.warm;
      icon = Icons.warning_amber_rounded;
      headline = 'Shared $ok of $partitionTotal';
      message =
          '$failed ${failed == 1 ? 'file' : 'files'} could not be shared. '
          'Copy the links that were created, or retry the failed files.';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        NexaContextualPanel(
          compact: true,
          active: true,
          icon: icon,
          tone: tone,
          title: headline,
          message: message,
        ),
        if (ok > 0) ...{
          const SizedBox(height: AppDimens.space12),
          Row(
            children: [
              Expanded(
                child: Text(
                  personOnly ? 'SHARED ITEMS' : 'CREATED LINKS',
                  style: AppTextStyle.labelMedium.copyWith(
                    color: scheme.primary,
                  ),
                ),
              ),
              if (linkCount > 1)
                TextButton.icon(
                  onPressed: onCopyAll,
                  icon: const Icon(
                    Icons.copy_all_rounded,
                    size: AppDimens.iconSmall,
                  ),
                  label: const Text('Copy all'),
                ),
            ],
          ),
          const SizedBox(height: AppDimens.space4),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.3,
            ),
            child: SingleChildScrollView(
              child: _ResultGroup(
                children: [
                  for (final link in links)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppDimens.space10,
                        AppDimens.space8,
                        AppDimens.space4,
                        AppDimens.space8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  link.fileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.titleSmall.copyWith(
                                    color: scheme.onSurface,
                                  ),
                                ),
                                Text(
                                  link.url,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.bodySmall.copyWith(
                                    color: secondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (link.isLink)
                            IconButton(
                              tooltip: 'Copy link for ${link.fileName}',
                              onPressed: () => onCopy(link),
                              icon: const Icon(
                                Icons.copy_rounded,
                                size: AppDimens.iconSmall,
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppDimens.space8,
                              ),
                              child: Icon(
                                Icons.lock_outline_rounded,
                                size: AppDimens.iconSmall,
                                color: secondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        },
        if (failed > 0) ...{
          const SizedBox(height: AppDimens.space12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'NOT SHARED',
                  style: AppTextStyle.labelMedium.copyWith(
                    color: scheme.error,
                  ),
                ),
              ),
              NexaTonalPill('$failed', tone: NexaTone.error),
            ],
          ),
          const SizedBox(height: AppDimens.space4),
          _ResultGroup(
            children: [
              for (final failure in failures)
                Padding(
                  padding: const EdgeInsets.all(AppDimens.space10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NexaExpressiveBadge(
                        icon: Icons.error_outline_rounded,
                        tone: NexaTone.error,
                        active: true,
                        size: 34,
                        iconSize: 18,
                      ),
                      const SizedBox(width: AppDimens.space10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              failure.key,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.titleSmall.copyWith(
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: AppDimens.space2),
                            Text(
                              failure.value,
                              style: AppTextStyle.bodySmall.copyWith(
                                color: scheme.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        },
        if (busy) ...{
          const SizedBox(height: AppDimens.space12),
          LinearProgressIndicator(
            value: processingTotal == 0 ? null : processed / processingTotal,
          ),
          const SizedBox(height: AppDimens.space8),
          Text(
            'Retrying failed files… ($processed of $processingTotal)',
            style: AppTextStyle.bodySmall.copyWith(color: secondary),
          ),
        },
      ],
    );
  }
}

/// Stacked result rows inside one grouped pane with quiet tonal seams.
class _ResultGroup extends StatelessWidget {
  final List<Widget> children;

  const _ResultGroup({required this.children});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (children.isEmpty) return const SizedBox.shrink();
    const inset = EdgeInsets.all(3);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const SizedBox(height: 3));
      final rowRadius = AppShape.groupedRowRadius(
        outerRadius: AppShape.group,
        padding: inset,
        isFirst: i == 0,
        isLast: i == children.length - 1,
      );
      rows.add(
        ClipRRect(
          borderRadius: rowRadius,
          child: NexaGroupedRowShape(
            borderRadius: rowRadius,
            child: Material(
              color: scheme.surfaceContainerLow,
              child: children[i],
            ),
          ),
        ),
      );
    }
    return NexaSurface(
      level: NexaSurfaceLevel.grouped,
      radius: AppShape.group,
      padding: inset,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }
}
