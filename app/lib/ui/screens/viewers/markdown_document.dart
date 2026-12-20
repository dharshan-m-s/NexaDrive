import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/design/app_dimensions.dart';
import '../../../../core/design/app_shape.dart';
import '../../../../core/design/app_typography.dart';

/// A focused, dependency-free Markdown renderer for the in-app reader.
///
/// It renders the block structure a reader actually needs — headings,
/// paragraphs, lists, quotes, fenced code, links and simple tables — using
/// NexaDrive's tonal surfaces and expressive type. It does not attempt syntax
/// highlighting, HTML, or editing.
class NexaMarkdownDocument extends StatelessWidget {
  final String source;
  final TextScaler textScaler;

  const NexaMarkdownDocument({
    super.key,
    required this.source,
    required this.textScaler,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blocks = _parseBlocks(source);
    final widgets = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      if (i > 0) {
        widgets.add(SizedBox(height: _gapBefore(blocks[i])));
      }
      widgets.add(_buildBlock(context, scheme, blocks[i]));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }

  double _gapBefore(_MdBlock block) {
    if (block is _HeadingBlock) {
      return block.level <= 2 ? AppDimens.space20 : AppDimens.space16;
    }
    if (block is _RuleBlock) return AppDimens.space8;
    return AppDimens.space12;
  }

  Widget _buildBlock(BuildContext context, ColorScheme scheme, _MdBlock block) {
    if (block is _HeadingBlock) {
      final style = switch (block.level) {
        1 => AppTextStyle.title1.copyWith(
            color: scheme.onSurface,
            fontWeight: FontWeight.w800,
            height: 1.16,
          ),
        2 => AppTextStyle.title3.copyWith(
            color: scheme.onSurface,
            fontWeight: FontWeight.w800,
            height: 1.2,
          ),
        3 => AppTextStyle.headline.copyWith(
            color: scheme.onSurface,
            fontWeight: FontWeight.w700,
          ),
        _ => AppTextStyle.callout.copyWith(
            color: scheme.onSurface,
            fontWeight: FontWeight.w700,
          ),
      };
      return _InlineText(
        text: block.text,
        style: style,
        textScaler: textScaler,
      );
    }
    if (block is _ParagraphBlock) {
      return _InlineText(
        text: block.text,
        style: AppTextStyle.body.copyWith(
          color: scheme.onSurface,
          fontSize: 15.5,
          height: 1.62,
        ),
        textScaler: textScaler,
      );
    }
    if (block is _CodeBlock) {
      return _CodeSurface(
        code: block.code,
        language: block.language,
        textScaler: textScaler,
      );
    }
    if (block is _QuoteBlock) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppShape.control),
        child: ColoredBox(
          color: scheme.secondaryContainer.withValues(alpha: 0.48),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The accent bar meets the surface edges and is clipped by the
                // outer radius, so it never floats inside the rounded corner.
                Container(width: 4, color: scheme.secondary),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppDimens.space12,
                      AppDimens.space12,
                      AppDimens.space12,
                      AppDimens.space12,
                    ),
                    child: _InlineText(
                      text: block.text,
                      style: AppTextStyle.callout.copyWith(
                        color: scheme.onSurface,
                        height: 1.5,
                      ),
                      textScaler: textScaler,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (block is _ListBlock) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < block.items.length; i++) ...[
            if (i > 0) const SizedBox(height: AppDimens.space6),
            _ListRow(
              item: block.items[i],
              textScaler: textScaler,
            ),
          ],
        ],
      );
    }
    if (block is _TableBlock) {
      return _MarkdownTable(block: block, textScaler: textScaler);
    }
    if (block is _RuleBlock) {
      return Container(
        height: 1.5,
        color: scheme.outlineVariant.withValues(alpha: 0.7),
      );
    }
    return const SizedBox.shrink();
  }

  // ------------------------------------------------------------------ parser

  static List<_MdBlock> _parseBlocks(String source) {
    final lines =
        source.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final blocks = <_MdBlock>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        i++;
        continue;
      }

      // Fenced code block.
      final fence = RegExp(r'^(```+|~~~+)\s*([\w+-]*)\s*$').firstMatch(trimmed);
      if (fence != null) {
        final marker = fence.group(1)!;
        final language = fence.group(2) ?? '';
        final code = <String>[];
        i++;
        while (i < lines.length && lines[i].trim() != marker) {
          code.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        blocks.add(_CodeBlock(code.join('\n'), language));
        continue;
      }

      // ATX heading.
      final heading = RegExp(r'^(#{1,6})\s+(.*?)\s*#*\s*$').firstMatch(line);
      if (heading != null) {
        final level = heading.group(1)!.length;
        blocks.add(_HeadingBlock(level, heading.group(2)!.trim()));
        i++;
        continue;
      }

      // Horizontal rule.
      if (RegExp(r'^((\*\s*){3,}|(-\s*){3,}|(_\s*){3,})$').hasMatch(trimmed)) {
        blocks.add(const _RuleBlock());
        i++;
        continue;
      }

      // Blockquote: consecutive quoted lines.
      if (RegExp(r'^\s*>\s?').hasMatch(line)) {
        final quote = <String>[];
        while (i < lines.length && RegExp(r'^\s*>\s?').hasMatch(lines[i])) {
          quote.add(lines[i].replaceFirst(RegExp(r'^\s*>\s?'), ''));
          i++;
        }
        final text = quote.join('\n').trim();
        if (text.isNotEmpty) blocks.add(_QuoteBlock(text));
        continue;
      }

      // Table: a header row followed by a dashed separator row.
      if (_looksLikeTableRow(line) &&
          i + 1 < lines.length &&
          _isTableSeparator(lines[i + 1])) {
        final header = _splitTableRow(line);
        i += 2;
        final rows = <List<String>>[];
        while (i < lines.length &&
            lines[i].trim().isNotEmpty &&
            _looksLikeTableRow(lines[i]) &&
            !_isTableSeparator(lines[i])) {
          rows.add(_splitTableRow(lines[i]));
          i++;
        }
        blocks.add(_TableBlock(header, rows));
        continue;
      }

      // Unordered and ordered lists.
      final listFirst = _matchListLine(line);
      if (listFirst != null) {
        final topOrdered = listFirst.$1 != null;
        final baseIndent = listFirst.$4;
        final items = <_ListItem>[];
        while (i < lines.length) {
          final matched = _matchListLine(lines[i]);
          if (matched == null) break;
          final indent = matched.$4;
          final itemOrdered = matched.$1 != null;
          // A different top-level marker opens a new list block; nested items
          // may mix markers under their parent.
          if (indent <= baseIndent && itemOrdered != topOrdered) break;
          var content = matched.$3;
          bool? checked;
          final task = RegExp(r'^\[([ xX])\]\s+(.*)$').firstMatch(content);
          if (task != null) {
            checked = task.group(1)!.toLowerCase() == 'x';
            content = task.group(2)!;
          }
          i++;
          // Lazy continuation lines that belong to this item.
          while (i < lines.length &&
              lines[i].trim().isNotEmpty &&
              _matchListLine(lines[i]) == null &&
              !_startsBlock(lines[i], lines, i)) {
            content = '${content.trim()} ${lines[i].trim()}';
            i++;
          }
          final depth = indent <= baseIndent
              ? 0
              : ((indent - baseIndent) ~/ 2).clamp(1, 3);
          items.add(
            _ListItem(
              content.trim(),
              checked,
              depth: depth,
              ordinal: itemOrdered ? matched.$1 : null,
            ),
          );
        }
        blocks.add(_ListBlock(items: items));
        continue;
      }

      // Paragraph: gather until a blank line or the start of another block.
      final paragraph = <String>[];
      while (i < lines.length) {
        final current = lines[i];
        if (current.trim().isEmpty) break;
        if (paragraph.isNotEmpty && _startsBlock(current, lines, i)) break;
        paragraph.add(current.trim());
        i++;
      }
      if (paragraph.isNotEmpty) {
        blocks.add(_ParagraphBlock(paragraph.join(' ')));
      }
    }
    return blocks;
  }

  static bool _startsBlock(String line, List<String> lines, int index) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return true;
    if (RegExp(r'^(```+|~~~+)').hasMatch(trimmed)) return true;
    if (RegExp(r'^#{1,6}\s+').hasMatch(line)) return true;
    if (RegExp(r'^((\*\s*){3,}|(-\s*){3,}|(_\s*){3,})$').hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'^\s*>\s?').hasMatch(line)) return true;
    if (_matchListLine(line) != null) return true;
    if (_looksLikeTableRow(line) &&
        index + 1 < lines.length &&
        _isTableSeparator(lines[index + 1])) {
      return true;
    }
    return false;
  }

  static (int?, String, String, int)? _matchListLine(String line) {
    final match = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$').firstMatch(line);
    if (match == null) return null;
    final marker = match.group(2)!;
    final ordered = RegExp(r'^\d').hasMatch(marker);
    final number =
        ordered ? int.tryParse(marker.replaceAll(RegExp(r'[.)]'), '')) : null;
    return (
      ordered ? (number ?? 1) : null,
      marker,
      match.group(3)!,
      match.group(1)!.length,
    );
  }

  static bool _looksLikeTableRow(String line) {
    final trimmed = line.trim();
    if (!trimmed.contains('|')) return false;
    if (trimmed.startsWith('```')) return false;
    return _splitTableRow(trimmed).length >= 2;
  }

  static bool _isTableSeparator(String line) {
    final trimmed = line.trim();
    if (!trimmed.contains('-')) return false;
    final cells = _splitTableRow(trimmed);
    if (cells.length < 2) return false;
    return cells.every(
      (cell) => RegExp(r'^:?-{2,}:?$').hasMatch(cell.replaceAll(' ', '')),
    );
  }

  static List<String> _splitTableRow(String line) {
    var value = line.trim();
    if (value.startsWith('|')) value = value.substring(1);
    if (value.endsWith('|')) value = value.substring(0, value.length - 1);
    return value.split('|').map((cell) => cell.trim()).toList();
  }
}

// ------------------------------------------------------------------- blocks

sealed class _MdBlock {
  const _MdBlock();
}

class _HeadingBlock extends _MdBlock {
  final int level;
  final String text;
  const _HeadingBlock(this.level, this.text);
}

class _ParagraphBlock extends _MdBlock {
  final String text;
  const _ParagraphBlock(this.text);
}

class _CodeBlock extends _MdBlock {
  final String code;
  final String language;
  const _CodeBlock(this.code, this.language);
}

class _QuoteBlock extends _MdBlock {
  final String text;
  const _QuoteBlock(this.text);
}

class _ListBlock extends _MdBlock {
  final List<_ListItem> items;
  const _ListBlock({required this.items});
}

class _ListItem {
  final String text;
  final bool? checked;
  final int depth;
  final int? ordinal;
  const _ListItem(
    this.text,
    this.checked, {
    this.depth = 0,
    this.ordinal,
  });
}

class _TableBlock extends _MdBlock {
  final List<String> header;
  final List<List<String>> rows;
  const _TableBlock(this.header, this.rows);
}

class _RuleBlock extends _MdBlock {
  const _RuleBlock();
}

// ------------------------------------------------------------------ widgets

class _ListRow extends StatelessWidget {
  final _ListItem item;
  final TextScaler textScaler;

  const _ListRow({
    required this.item,
    required this.textScaler,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ordinal = item.ordinal;
    final Widget marker;
    if (item.checked != null) {
      marker = Icon(
        item.checked! ? Icons.check_circle_rounded : Icons.circle_outlined,
        size: 19,
        color: item.checked! ? scheme.primary : scheme.outline,
      );
    } else if (ordinal != null) {
      marker = Text(
        '$ordinal.',
        textAlign: TextAlign.right,
        style: AppTextStyle.numeric.copyWith(
          color: scheme.primary,
          fontSize: 14,
          height: 1.5,
        ),
      );
    } else {
      marker = Padding(
        padding: const EdgeInsets.only(top: 9),
        child: Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: scheme.primary,
            shape: BoxShape.circle,
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(left: item.depth * AppDimens.space20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 26,
            child: Padding(
              padding: EdgeInsets.only(
                  top: ordinal != null || item.checked == null ? 0 : 2),
              child: Align(alignment: Alignment.topLeft, child: marker),
            ),
          ),
          const SizedBox(width: AppDimens.space8),
          Expanded(
            child: _InlineText(
              text: item.text,
              style: AppTextStyle.body.copyWith(
                color: scheme.onSurface,
                fontSize: 15.5,
                height: 1.55,
              ),
              textScaler: textScaler,
            ),
          ),
        ],
      ),
    );
  }
}

class _CodeSurface extends StatelessWidget {
  final String code;
  final String language;
  final TextScaler textScaler;

  const _CodeSurface({
    required this.code,
    required this.language,
    required this.textScaler,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // One clipped tonal surface: the header and code body share one background
    // and one outer radius, separated only by a quiet hairline.
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppShape.control),
      child: ColoredBox(
        color: scheme.surfaceContainer,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(
                AppDimens.space12,
                AppDimens.space6,
                AppDimens.space6,
                AppDimens.space6,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.code_rounded,
                    size: AppDimens.iconSmall,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppDimens.space6),
                  Expanded(
                    child: Text(
                      language.isEmpty ? 'CODE' : language.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.expressiveCaption.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy code',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: code));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context)
                        ..clearSnackBars()
                        ..showSnackBar(
                          const SnackBar(content: Text('Code copied')),
                        );
                    },
                    icon: Icon(
                      Icons.copy_rounded,
                      size: 17,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppDimens.space12,
                AppDimens.space10,
                AppDimens.space12,
                AppDimens.space12,
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(
                  code,
                  textScaler: textScaler,
                  style: AppTextStyle.code.copyWith(
                    color: scheme.onSurface,
                    fontSize: 13.2,
                    height: 1.6,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MarkdownTable extends StatelessWidget {
  final _TableBlock block;
  final TextScaler textScaler;

  const _MarkdownTable({required this.block, required this.textScaler});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final columns = block.header.length;
    List<String> normalize(List<String> row) {
      if (row.length == columns) return row;
      if (row.length > columns) return row.sublist(0, columns);
      return [...row, ...List.filled(columns - row.length, '')];
    }

    final headerStyle = AppTextStyle.caption.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w700,
    );
    final cellStyle = AppTextStyle.footnote.copyWith(
      color: scheme.onSurface,
      height: 1.4,
    );

    // The outer ClipRRect stays outside the horizontal scroll view, so the
    // rounded corners remain fixed to the container while the table scrolls
    // inside them. Header and body share that one clipped boundary.
    return LayoutBuilder(
      builder: (context, constraints) => ClipRRect(
        borderRadius: BorderRadius.circular(AppShape.control),
        child: ColoredBox(
          color: scheme.surfaceContainer,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const ClampingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(flex: 1.0),
                border: TableBorder(
                  horizontalInside: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.6),
                    width: 1,
                  ),
                ),
                children: [
                  TableRow(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                    ),
                    children: [
                      for (final cell in block.header)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppDimens.space12,
                            vertical: AppDimens.space10,
                          ),
                          child: Text.rich(
                            _parseInlineSpans(cell, headerStyle),
                            textScaler: textScaler,
                          ),
                        ),
                    ],
                  ),
                  for (final row in block.rows)
                    TableRow(
                      children: [
                        for (final cell in normalize(row))
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppDimens.space12,
                              vertical: AppDimens.space10,
                            ),
                            child: _InlineText(
                              text: cell,
                              style: cellStyle,
                              textScaler: textScaler,
                              selectable: false,
                            ),
                          ),
                      ],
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

/// Selectable inline text with heading/link/code formatting.
class _InlineText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final TextScaler textScaler;
  final bool selectable;

  const _InlineText({
    required this.text,
    required this.style,
    required this.textScaler,
    this.selectable = true,
  });

  @override
  State<_InlineText> createState() => _InlineTextState();
}

class _InlineTextState extends State<_InlineText> {
  final List<TapGestureRecognizer> _recognizers = [];
  late TextSpan _span;

  @override
  void initState() {
    super.initState();
    _rebuild();
  }

  @override
  void didUpdateWidget(covariant _InlineText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _rebuild();
    }
  }

  void _rebuild() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    _span = _parseInlineSpans(
      widget.text,
      widget.style,
      recognizers: _recognizers,
      onLinkTap: _copyLink,
    );
  }

  void _copyLink(String url) {
    Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text('Link copied')));
  }

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.selectable) {
      return Text.rich(_span, textScaler: widget.textScaler);
    }
    return SelectableText.rich(_span, textScaler: widget.textScaler);
  }
}

/// Builds styled inline spans for bold, italics, inline code, links and
/// strikethrough. [recognizers] is supplied by [_InlineTextState] so tap
/// recognizers for links can be disposed cleanly.
TextSpan _parseInlineSpans(
  String text,
  TextStyle baseStyle, {
  List<TapGestureRecognizer>? recognizers,
  ValueChanged<String>? onLinkTap,
}) {
  final scheme = baseStyle.color;
  final linkColor = scheme == null ? null : _linkColorFor(baseStyle);
  final children = <InlineSpan>[];
  final plain = StringBuffer();

  void flush() {
    if (plain.isEmpty) return;
    children.add(TextSpan(text: plain.toString(), style: baseStyle));
    plain.clear();
  }

  var i = 0;
  while (i < text.length) {
    final ch = text[i];

    // Inline code: `code`
    if (ch == '`') {
      final end = text.indexOf('`', i + 1);
      if (end > i + 1) {
        flush();
        final code = text.substring(i + 1, end);
        children.add(
          TextSpan(
            text: code,
            style: baseStyle.copyWith(
              fontFamily: AppTextStyle.code.fontFamily,
              fontFamilyFallback: AppTextStyle.code.fontFamilyFallback,
              fontSize: (baseStyle.fontSize ?? 15) * 0.92,
              backgroundColor:
                  baseStyle.backgroundColor ?? _inlineCodeBackground(baseStyle),
            ),
          ),
        );
        i = end + 1;
        continue;
      }
    }

    // Link: [label](https://example.com)
    if (ch == '[') {
      final labelEnd = text.indexOf(']', i + 1);
      if (labelEnd > i + 1 &&
          labelEnd + 1 < text.length &&
          text[labelEnd + 1] == '(') {
        final urlEnd = text.indexOf(')', labelEnd + 2);
        if (urlEnd > labelEnd + 2) {
          final label = text.substring(i + 1, labelEnd);
          final url = text.substring(labelEnd + 2, urlEnd).trim();
          flush();
          final style = baseStyle.copyWith(
            color: linkColor ?? baseStyle.color,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor:
                (linkColor ?? baseStyle.color)?.withValues(alpha: 0.55),
          );
          TapGestureRecognizer? recognizer;
          if (recognizers != null) {
            recognizer = TapGestureRecognizer()
              ..onTap = () {
                if (onLinkTap != null) {
                  onLinkTap(url);
                } else {
                  Clipboard.setData(ClipboardData(text: url));
                }
              };
            recognizers.add(recognizer);
          }
          children.add(
            TextSpan(
              text: label,
              style: style,
              recognizer: recognizer,
            ),
          );
          i = urlEnd + 1;
          continue;
        }
      }
    }

    // Bold: **text** or __text__
    if ((ch == '*' || ch == '_') && i + 1 < text.length && text[i + 1] == ch) {
      final marker = '$ch$ch';
      final end = text.indexOf(marker, i + 2);
      if (end > i + 2) {
        flush();
        final inner = text.substring(i + 2, end);
        final boldStyle = baseStyle.copyWith(fontWeight: FontWeight.w700);
        children.add(
          _parseInlineSpans(
            inner,
            boldStyle,
            recognizers: recognizers,
            onLinkTap: onLinkTap,
          ),
        );
        i = end + 2;
        continue;
      }
    }

    // Strikethrough: ~~text~~
    if (ch == '~' && i + 1 < text.length && text[i + 1] == '~') {
      final end = text.indexOf('~~', i + 2);
      if (end > i + 2) {
        flush();
        final inner = text.substring(i + 2, end);
        children.add(
          _parseInlineSpans(
            inner,
            baseStyle.copyWith(decoration: TextDecoration.lineThrough),
            recognizers: recognizers,
            onLinkTap: onLinkTap,
          ),
        );
        i = end + 2;
        continue;
      }
    }

    // Italic: *text* or _text_
    if (ch == '*' || ch == '_') {
      final end = text.indexOf(ch, i + 1);
      if (end > i + 1 && text[end - 1] != ' ' && text[i + 1] != ' ') {
        flush();
        final inner = text.substring(i + 1, end);
        children.add(
          _parseInlineSpans(
            inner,
            baseStyle.copyWith(
              fontStyle: FontStyle.italic,
              fontWeight: baseStyle.fontWeight,
            ),
            recognizers: recognizers,
            onLinkTap: onLinkTap,
          ),
        );
        i = end + 1;
        continue;
      }
    }

    plain.write(ch);
    i++;
  }
  flush();
  if (children.isEmpty) {
    return TextSpan(text: text, style: baseStyle);
  }
  return TextSpan(style: baseStyle, children: children);
}

Color? _linkColorFor(TextStyle style) {
  // TextStyle carries the resolved onSurface color rather than the scheme.
  // Callers pass the link color by wrapping links in a color derived from the
  // closest semantic role: a cool blue that stays legible on both themes.
  final base = style.color;
  if (base == null) return null;
  final luminance = base.computeLuminance();
  return luminance > 0.5 ? const Color(0xFFA8C7FF) : const Color(0xFF1F5FD0);
}

Color _inlineCodeBackground(TextStyle style) {
  final base = style.color;
  if (base == null) return const Color(0x1F000000);
  return base.computeLuminance() > 0.5
      ? const Color(0x24FFFFFF)
      : const Color(0x14000000);
}
