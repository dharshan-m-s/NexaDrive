import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../../../core/design/app_colors.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../services/api.dart';
import '../../../services/scan_processor.dart';
import '../../widgets/nexa_components.dart';
import 'scan_edit_screen.dart';

/// Document pages organizer — reorder, edit, and export as PDF.
class ScanPagesScreen extends StatefulWidget {
  final Api api;
  final String folder;
  final List<ScanPage> pages;

  const ScanPagesScreen({
    super.key,
    required this.api,
    required this.folder,
    required this.pages,
  });

  @override
  State<ScanPagesScreen> createState() => _ScanPagesScreenState();
}

class _ScanPagesScreenState extends State<ScanPagesScreen> {
  bool _saving = false;

  Future<void> _editPage(int index) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ScanEditScreen(
          page: widget.pages[index],
          totalPages: widget.pages.length,
        ),
      ),
    );
    if (changed == true && mounted) setState(() {});
  }

  void _removePage(int index) {
    HapticFeedback.lightImpact();
    setState(() {
      widget.pages.removeAt(index);
      _renumber();
    });
  }

  void _movePage(int from, int to) {
    HapticFeedback.lightImpact();
    setState(() {
      final moved = widget.pages.removeAt(from);
      widget.pages.insert(to, moved);
      _renumber();
    });
  }

  void _renumber() {
    for (var i = 0; i < widget.pages.length; i++) {
      widget.pages[i].number = i + 1;
    }
  }

  Future<void> _saveAsPdf() async {
    if (_saving || widget.pages.isEmpty) return;
    setState(() => _saving = true);
    try {
      final rendered = <Uint8List>[];
      for (final page in widget.pages) {
        rendered.add(ScanProcessor.renderPage(page));
      }
      final pdf = await ScanProcessor.buildPdf(rendered);

      if (!mounted) return;
      final time = DateTime.now();
      final name = 'Scan_${time.year}${_pad(time.month)}${_pad(time.day)}_'
          '${_pad(time.hour)}${_pad(time.minute)}.pdf';

      await widget.api.uploadBytes(
        pdf,
        name,
        widget.folder,
        uploadId: const Uuid().v4(),
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$name saved')));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text('Save failed: $e')));
      }
    }
  }

  String _pad(int v) => v.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    // The page-review surface is a dark full-bleed document canvas. Resolve
    // the whole screen against the dark tonal scheme so chrome and text keep
    // contrast regardless of the app's light or dark setting.
    final darkTheme = Theme.of(context).copyWith(
      brightness: Brightness.dark,
      colorScheme: AppColors.scheme(Brightness.dark),
    );

    return Theme(
      data: darkTheme,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _topBar(context),
              Expanded(child: _buildBody(context)),
              _ActionBar(
                saving: _saving,
                enabled: widget.pages.isNotEmpty,
                onSave: _saveAsPdf,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    final count = widget.pages.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space8,
        AppDimens.space8,
        AppDimens.pageMargin,
        AppDimens.space8,
      ),
      child: NexaSurface(
        level: NexaSurfaceLevel.floating,
        radius: AppShape.pill,
        color: AppColors.surfaceBaseDark,
        padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.space4,
          vertical: AppDimens.space2,
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Back to camera',
              onPressed:
                  _saving ? null : () => Navigator.of(context).pop(false),
              icon: const Icon(Icons.arrow_back_rounded),
              color: AppColors.inkDark,
            ),
            const SizedBox(width: AppDimens.space4),
            const NexaExpressiveBadge(
              icon: Icons.pages_outlined,
              tone: NexaTone.primary,
              active: true,
              size: 36,
              iconSize: 18,
              sides: 10,
            ),
            const SizedBox(width: AppDimens.space10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$count ${count == 1 ? 'page' : 'pages'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.expressiveRow.copyWith(
                      color: AppColors.inkDark,
                    ),
                  ),
                  Text(
                    'Tap a page to edit · use arrows to reorder',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption.copyWith(
                      color: AppColors.inkMutedDark,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppDimens.space8),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (widget.pages.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppDimens.pageMargin),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: NexaIllustratedPanel(
              contrasting: true,
              tone: NexaTone.secondary,
              icon: Icons.pages_outlined,
              status: 'Scan',
              title: 'No pages yet',
              description: 'Go back and capture a page first.',
              action: SizedBox(
                height: AppDimens.touchTarget,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Back to camera'),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(AppDimens.space12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 200,
        mainAxisSpacing: AppDimens.space12,
        crossAxisSpacing: AppDimens.space12,
        childAspectRatio: 0.72,
      ),
      itemCount: widget.pages.length,
      itemBuilder: (context, i) => _PageCard(
        page: widget.pages[i],
        onTap: () => _editPage(i),
        onDelete: () => _removePage(i),
        onMoveUp: i == 0 ? null : () => _movePage(i, i - 1),
        onMoveDown:
            i == widget.pages.length - 1 ? null : () => _movePage(i, i + 1),
      ),
    );
  }
}

/// Pinned "Save as PDF" action, held off the system inset.
class _ActionBar extends StatelessWidget {
  final bool saving;
  final bool enabled;
  final VoidCallback onSave;

  const _ActionBar({
    required this.saving,
    required this.enabled,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space8,
        AppDimens.pageMargin,
        AppDimens.space8,
      ),
      child: NexaSurface(
        level: NexaSurfaceLevel.floating,
        radius: AppShape.pill,
        color: AppColors.surfaceBaseDark,
        padding: const EdgeInsets.all(AppDimens.space6),
        child: SafeArea(
          top: false,
          child: FilledButton.icon(
            onPressed: (saving || !enabled) ? null : onSave,
            icon: saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.onPrimaryDark,
                    ),
                  )
                : const Icon(Icons.picture_as_pdf_outlined),
            label: Text(saving ? 'Creating PDF…' : 'Save as PDF'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primaryDark,
              foregroundColor: AppColors.onPrimaryDark,
              disabledBackgroundColor: AppColors.surfaceContainerDark,
              disabledForegroundColor: AppColors.inkMutedDark,
              minimumSize: const Size.fromHeight(56),
              padding: const EdgeInsets.symmetric(
                vertical: AppDimens.space16,
              ),
              shape: const StadiumBorder(),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageCard extends StatelessWidget {
  final ScanPage page;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  const _PageCard({
    required this.page,
    required this.onTap,
    required this.onDelete,
    this.onMoveUp,
    this.onMoveDown,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceBaseDark,
      surfaceTintColor: Colors.transparent,
      borderRadius: BorderRadius.circular(AppShape.group),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppDimens.space6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppShape.control),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(
                        color: Colors.black,
                        child: Image.memory(
                          ScanProcessor.renderThumb(page),
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                          semanticLabel: 'Page ${page.number} preview',
                        ),
                      ),
                      Positioned(
                        top: AppDimens.space6,
                        left: AppDimens.space6,
                        child: NexaStateShape(
                          active: true,
                          color: AppColors.primaryDark,
                          size: 30,
                          sides: 9,
                          child: Text(
                            '${page.number}',
                            style: AppTextStyle.caption.copyWith(
                              color: AppColors.onPrimaryDark,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: AppDimens.space4,
                        right: AppDimens.space4,
                        child: IconButton(
                          tooltip: 'Delete page',
                          onPressed: onDelete,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: AppColors.inkDark,
                            size: 18,
                          ),
                          style: IconButton.styleFrom(
                            backgroundColor:
                                Colors.black.withValues(alpha: 0.56),
                            minimumSize: const Size(36, 36),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppDimens.space4,
                0,
                AppDimens.space6,
                AppDimens.space4,
              ),
              child: Row(
                children: [
                  _OrderButton(
                    tooltip: 'Move up',
                    icon: Icons.keyboard_arrow_up_rounded,
                    onPressed: onMoveUp,
                  ),
                  _OrderButton(
                    tooltip: 'Move down',
                    icon: Icons.keyboard_arrow_down_rounded,
                    onPressed: onMoveDown,
                  ),
                  const Spacer(),
                  const Icon(
                    Icons.drag_handle_rounded,
                    color: AppColors.mutedDark,
                    size: 18,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  const _OrderButton({
    required this.tooltip,
    required this.icon,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      icon: Icon(
        icon,
        size: 20,
        color: enabled ? AppColors.inkDark : AppColors.surfaceHighestDark,
      ),
    );
  }
}
