import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../../../../core/design/app_dimensions.dart';
import '../../../../core/design/app_motion.dart';
import '../../../../core/design/app_typography.dart';
import '../../../../core/models/file_entry.dart';
import '../../../../core/utils/file_kind.dart';
import '../../../../core/utils/format.dart';
import '../../../../services/api.dart';
import '../../../../services/temp_cleanup.dart';
import '../../widgets/nexa_components.dart';
import 'markdown_document.dart';

/// In-app text reader for .txt/.md/.log/.json and source files.
///
/// Downloads the file and renders it in a comfortable reading column. Prose
/// files use the body voice with generous leading; code files use the
/// monospace voice. The reader supports selection, copy-all and in-document
/// search with match highlighting. It does not claim syntax highlighting or
/// editing.
class TextViewerScreen extends StatefulWidget {
  final FileEntry file;
  final Api api;
  const TextViewerScreen({super.key, required this.file, required this.api});

  @override
  State<TextViewerScreen> createState() => _TextViewerScreenState();
}

class _TextViewerScreenState extends State<TextViewerScreen> {
  static const int _maxPreviewBytes = 8 * 1024 * 1024;
  String? _text;
  String? _error;

  Future<void> _load() async {
    File? temporary;
    try {
      if ((widget.file.size ?? 0) > _maxPreviewBytes) {
        throw StateError(
          'This file is larger than the 8 MB in-app text preview limit. '
          'Download it to open with a dedicated editor.',
        );
      }
      final directory = await getTemporaryDirectory();
      temporary = File(
        '${directory.path}/nexadrive-text-${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await TempCleanup.track(temporary.path);
      // Stream the response to disk first so a unexpectedly large file cannot
      // fill the Dart heap before its actual size is checked.
      await widget.api.downloadToFile(widget.file.path, temporary.path);
      final length = await temporary.length();
      if (length > _maxPreviewBytes) {
        throw StateError(
          'This file is larger than the 8 MB in-app text preview limit. '
          'Download it to open with a dedicated editor.',
        );
      }
      final bytes = await temporary.readAsBytes();
      final decoded =
          utf8.decode(bytes, allowMalformed: true).replaceAll('\uFFFD', '');
      if (!mounted) return;
      setState(() => _text = decoded);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      final path = temporary?.path;
      try {
        await temporary?.delete();
      } catch (_) {}
      if (path != null) unawaited(TempCleanup.forget(path));
    }
  }

  @override
  Widget build(BuildContext context) {
    return TextViewerView(
      file: widget.file,
      text: _text,
      error: _error,
      onRetry: () {
        setState(() {
          _text = null;
          _error = null;
        });
        _load();
      },
    );
  }
}

/// The text reader visual surface. Separated from [TextViewerScreen] so the
/// exact layout (reading column, search highlight, dark mode) can be verified
/// in screenshots without platform file-system plugins.
class TextViewerView extends StatefulWidget {
  final FileEntry file;
  final String? text;
  final String? error;
  final VoidCallback onRetry;

  const TextViewerView({
    super.key,
    required this.file,
    required this.text,
    required this.error,
    required this.onRetry,
  });

  @override
  State<TextViewerView> createState() => _TextViewerViewState();
}

class _TextViewerViewState extends State<TextViewerView> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scroll = ScrollController();
  final GlobalKey _textKey = GlobalKey();
  bool _searching = false;
  String _query = '';
  int _matchIndex = 0;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Jumps to the active match by measuring the caret position inside the
  /// rendered text. This works for both wrapped prose and monospaced code
  /// without splitting the selectable paragraph.
  void _revealMatch(int index, int count) {
    if (count <= 0 || index < 0 || index >= count) return;
    final matches = _currentMatches;
    if (index >= matches.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final ctx = _textKey.currentContext;
      if (ctx == null) return;
      RenderEditable? editable;
      void visit(RenderObject node) {
        if (editable != null) return;
        if (node is RenderEditable) {
          editable = node;
          return;
        }
        node.visitChildren(visit);
      }

      final root = ctx.findRenderObject();
      if (root != null) visit(root);
      final position = _scroll.position;
      if (editable == null) return;
      final offset = editable!
          .getLocalRectForCaret(TextPosition(offset: matches[index].$1))
          .top;
      final target = (offset + 8 - position.viewportDimension * 0.3)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();
      if (AppMotion.reducedMotion(context)) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(
          target,
          duration: AppMotion.normal,
          curve: AppMotion.standard,
        );
      }
    });
  }

  List<(int, int)> _currentMatches = const [];

  void _stepMatch(int delta, int total) {
    if (total <= 0) return;
    setState(() {
      _matchIndex = (_matchIndex + delta) % total;
      if (_matchIndex < 0) _matchIndex += total;
    });
    _revealMatch(_matchIndex, total);
  }

  Future<void> _copyText() async {
    final value = widget.text;
    if (value == null) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text('Text copied')));
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _query = '';
        _searchController.clear();
      }
    });
    if (_searching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  /// Non-overlapping case-insensitive match ranges for [query].
  List<(int, int)> _matches(String text, String query) {
    if (query.isEmpty) return const [];
    final lowerText = text.toLowerCase();
    final lowerQuery = query.toLowerCase();
    final matches = <(int, int)>[];
    var start = 0;
    while (true) {
      final index = lowerText.indexOf(lowerQuery, start);
      if (index < 0) break;
      matches.add((index, index + lowerQuery.length));
      start = index + lowerQuery.length;
    }
    return matches;
  }

  /// Builds rich spans with every match highlighted in the container role and
  /// the active match in the stronger tertiary pair.
  TextSpan _highlighted(
    String text,
    List<(int, int)> matches,
    TextStyle style,
  ) {
    if (matches.isEmpty) return TextSpan(style: style, text: text);
    final scheme = Theme.of(context).colorScheme;
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (var i = 0; i < matches.length; i++) {
      final (start, end) = matches[i];
      if (start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, start)));
      }
      final current = i == _matchIndex;
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: TextStyle(
            color: current
                ? scheme.onTertiaryContainer
                : scheme.onPrimaryContainer,
            backgroundColor:
                current ? scheme.tertiaryContainer : scheme.primaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      cursor = end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return TextSpan(style: style, children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final format = FileKind.formatOf(widget.file.name);
    final isCode = format == FileFormat.code;
    final lowerName = widget.file.name.toLowerCase();
    final isMarkdown =
        lowerName.endsWith('.md') || lowerName.endsWith('.markdown');
    final renderMarkdown = isMarkdown && _query.isEmpty;
    final text = widget.text;
    final matches =
        text == null ? const <(int, int)>[] : _matches(text, _query);
    _currentMatches = matches;
    final activeMatch =
        matches.isEmpty ? 0 : _matchIndex.clamp(0, matches.length - 1);
    if (matches.isNotEmpty && activeMatch != _matchIndex) {
      _matchIndex = activeMatch;
    }

    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: NexaPage(
          headerIcon: Icons.article_rounded,
          title: widget.file.name,
          subtitle:
              widget.file.size == null ? null : Format.bytes(widget.file.size),
          leading: const NexaBackButton(),
          actions: text == null
              ? null
              : [
                  NexaHeaderIconButton(
                    tooltip: _searching ? 'Close search' : 'Search in file',
                    onPressed: _toggleSearch,
                    icon:
                        _searching ? Icons.close_rounded : Icons.search_rounded,
                  ),
                  NexaHeaderIconButton(
                    tooltip: 'Copy all text',
                    onPressed: _copyText,
                    icon: Icons.copy_all_outlined,
                  ),
                ],
          body: switch ((text, widget.error)) {
            (null, null) => const NexaLoadingBlock(),
            (_, final String error) => NexaEmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Could not read this file',
                hint: error,
                actionLabel: 'Retry',
                actionIcon: Icons.refresh_rounded,
                onAction: widget.onRetry,
              ),
            (final String content, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_searching)
                    Padding(
                      padding: const EdgeInsets.only(
                        top: AppDimens.space4,
                        bottom: AppDimens.space8,
                      ),
                      child: NexaTextField(
                        controller: _searchController,
                        focusNode: _searchFocus,
                        hint: 'Search in this file',
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          size: AppDimens.iconSmall,
                        ),
                        dense: true,
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {
                                    _query = '';
                                    _matchIndex = 0;
                                  });
                                },
                                icon: const Icon(Icons.close_rounded),
                              ),
                        onChanged: (value) {
                          setState(() {
                            _query = value.trim();
                            _matchIndex = 0;
                          });
                          final next = _matches(content, _query);
                          _revealMatch(0, next.length);
                        },
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppDimens.space4,
                      AppDimens.space4,
                      AppDimens.space4,
                      AppDimens.space8,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _query.isEmpty
                                ? '${content.isEmpty ? 0 : '\n'.allMatches(content).length + 1} lines · '
                                    '${content.length} characters'
                                : matches.isEmpty
                                    ? '0 matches for “$_query”'
                                    : '${activeMatch + 1} of ${matches.length} '
                                        '${matches.length == 1 ? 'match' : 'matches'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption.copyWith(
                              color: _query.isNotEmpty && matches.isEmpty
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (_query.isNotEmpty) ...[
                          IconButton(
                            tooltip: 'Previous match',
                            visualDensity: VisualDensity.compact,
                            onPressed: matches.isEmpty
                                ? null
                                : () => _stepMatch(-1, matches.length),
                            icon: const Icon(
                              Icons.keyboard_arrow_up_rounded,
                              size: AppDimens.iconMedium,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Next match',
                            visualDensity: VisualDensity.compact,
                            onPressed: matches.isEmpty
                                ? null
                                : () => _stepMatch(1, matches.length),
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: AppDimens.iconMedium,
                            ),
                          ),
                        ] else
                          Icon(
                            isCode
                                ? Icons.code_rounded
                                : isMarkdown
                                    ? Icons.auto_stories_outlined
                                    : Icons.notes_rounded,
                            size: AppDimens.iconSmall,
                            color: scheme.onSurfaceVariant,
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Scrollbar(
                      controller: _scroll,
                      child: SingleChildScrollView(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(
                          AppDimens.space8,
                          AppDimens.space8,
                          AppDimens.space16,
                          AppDimens.space32,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: SizedBox(
                              width: double.infinity,
                              child: renderMarkdown
                                  ? NexaMarkdownDocument(
                                      source: content,
                                      textScaler:
                                          MediaQuery.textScalerOf(context),
                                    )
                                  : SelectableText.rich(
                                      _highlighted(
                                        content,
                                        matches,
                                        isCode
                                            ? AppTextStyle.code.copyWith(
                                                color: scheme.onSurface,
                                                fontSize: 13.5,
                                                height: 1.62,
                                              )
                                            : AppTextStyle.body.copyWith(
                                                color: scheme.onSurface,
                                                fontSize: 15.5,
                                                height: 1.62,
                                              ),
                                      ),
                                      key: _textKey,
                                      textScaler:
                                          MediaQuery.textScalerOf(context),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          },
        ),
      ),
    );
  }
}
