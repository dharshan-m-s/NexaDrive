import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../../core/design/app_colors.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../services/scan_processor.dart';
import '../../widgets/nexa_components.dart';
import 'crop_overlay.dart';

/// Per-page scan editor — rotate, filter, crop.
///
/// Edits are written back to the [ScanPage] object in-place.
class ScanEditScreen extends StatefulWidget {
  final ScanPage page;
  final int totalPages;

  const ScanEditScreen(
      {super.key, required this.page, required this.totalPages});

  @override
  State<ScanEditScreen> createState() => _ScanEditScreenState();
}

class _ScanEditScreenState extends State<ScanEditScreen> {
  late int _turns;
  late ScanFilter _filter;
  Rect? _crop;
  double _aspect = 1;
  late final Map<ScanFilter, Uint8List> _filterPreviews;

  @override
  void initState() {
    super.initState();
    _turns = widget.page.rightTurns;
    _filter = widget.page.filter;
    _crop = widget.page.crop;
    _recomputeAspect();
    _filterPreviews = _buildFilterPreviews();
  }

  Map<ScanFilter, Uint8List> _buildFilterPreviews() {
    final previews = <ScanFilter, Uint8List>{};
    for (final mode in ScanFilter.values) {
      final probe = ScanPage(original: widget.page.original, number: 1)
        ..filter = mode;
      previews[mode] = ScanProcessor.renderPage(
        probe,
        maxEdge: 180,
        quality: 72,
      );
    }
    return previews;
  }

  void _recomputeAspect() {
    final src = ScanProcessor.decodeForAspect(widget.page.original);
    if (src == null) return;
    setState(() {
      _aspect = _turns.isOdd ? src.height / src.width : src.width / src.height;
    });
  }

  void setFilter(ScanFilter mode) => setState(() => _filter = mode);
  void rotateLeft() => _rotateLeft();
  void rotateRight() => _rotateRight();
  void autoCrop() => _autoCrop();
  void resetCrop() => setState(() => _crop = null);
  void apply() => _apply();

  ScanFilter get filter => _filter;
  Rect? get crop => _crop;

  void _apply() {
    widget.page.rightTurns = _turns;
    widget.page.filter = _filter;
    widget.page.crop = _crop;
  }

  void _rotateRight() {
    setState(() {
      _turns = (_turns + 1) % 4;
      _aspect = 1 / _aspect;
    });
  }

  void _rotateLeft() {
    setState(() {
      _turns = (_turns + 3) % 4;
      _aspect = 1 / _aspect;
    });
  }

  void _autoCrop() {
    final page = widget.page;
    final origTurns = page.rightTurns;
    final origFilter = page.filter;
    final origCrop = page.crop;

    page.rightTurns = _turns;
    page.filter = _filter;
    page.crop = _crop;
    final detected = ScanProcessor.autoDetectCrop(page);

    page.rightTurns = origTurns;
    page.filter = origFilter;
    page.crop = origCrop;

    if (detected == null) {
      _toast('No border to crop');
      return;
    }
    setState(() => _crop = detected);
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    // Immersive scan editor over the page image: one complete dark scheme.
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
            children: [
              _topBar(),
              _hint(),
              Expanded(child: _preview()),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppDimens.space12,
                  AppDimens.space8,
                  AppDimens.space12,
                  0,
                ),
                child: _FilterBar(
                  previews: _filterPreviews,
                  selected: _filter,
                  onSelected: setFilter,
                ),
              ),
              _ActionBar(
                cropActive: _crop != null,
                onRotateLeft: rotateLeft,
                onRotateRight: rotateRight,
                onAutoCrop: autoCrop,
                onResetCrop: resetCrop,
                onApply: () {
                  apply();
                  Navigator.of(context).pop(true);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space8,
        AppDimens.space8,
        AppDimens.pageMargin,
        AppDimens.space4,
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
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: () => Navigator.of(context).pop(false),
              icon: const Icon(Icons.close_rounded, color: AppColors.inkDark),
            ),
            const SizedBox(width: AppDimens.space4),
            const NexaExpressiveBadge(
              icon: Icons.edit_note_rounded,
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
                    'Page ${widget.page.number}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.expressiveRow.copyWith(
                      color: AppColors.inkDark,
                    ),
                  ),
                  Text(
                    'of ${widget.totalPages}',
                    maxLines: 1,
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

  Widget _hint() {
    return Padding(
      padding: const EdgeInsets.only(
        top: AppDimens.space8,
        bottom: AppDimens.space4,
      ),
      child: Center(
        child: NexaTonalPill(
          _crop != null
              ? 'Drag the corners to adjust the crop'
              : 'Pick a filter or auto-crop this page',
          tone: _crop != null ? NexaTone.primary : NexaTone.secondary,
        ),
      ),
    );
  }

  Widget _preview() {
    final bytes = ScanProcessor.renderPage(
      widget.page,
      applyCrop: false,
      maxEdge: 1200,
    );
    return Padding(
      padding: const EdgeInsets.all(AppDimens.space12),
      child: Container(
        padding: const EdgeInsets.all(AppDimens.space6),
        decoration: BoxDecoration(
          color: AppColors.surfaceBaseDark,
          borderRadius: BorderRadius.circular(AppShape.group),
        ),
        child: AspectRatio(
          aspectRatio: _aspect,
          child: _crop != null
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(AppShape.control),
                  child: CropOverlay(
                    value: _crop!,
                    aspect: _aspect,
                    onChanged: (r) => setState(() => _crop = r),
                  ),
                )
              : ClipRRect(
                  borderRadius: BorderRadius.circular(AppShape.control),
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    semanticLabel: 'Scanned page preview',
                  ),
                ),
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  final Map<ScanFilter, Uint8List> previews;
  final ScanFilter selected;
  final ValueChanged<ScanFilter> onSelected;

  const _FilterBar({
    required this.previews,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return NexaSurface(
      level: NexaSurfaceLevel.floating,
      radius: AppShape.group,
      color: AppColors.surfaceBaseDark,
      padding: const EdgeInsets.all(AppDimens.space10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.palette_outlined,
                size: AppDimens.iconSmall,
                color: AppColors.inkMutedDark,
              ),
              const SizedBox(width: AppDimens.space6),
              Text(
                'FILTER',
                style: AppTextStyle.expressiveCaption.copyWith(
                  color: AppColors.inkMutedDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.space8),
          Row(
            children: [
              for (final mode in ScanFilter.values) ...[
                Expanded(
                  child: _FilterTile(
                    label: switch (mode) {
                      ScanFilter.color => 'Original',
                      ScanFilter.grayscale => 'Grayscale',
                      ScanFilter.blackAndWhite => 'B&W',
                    },
                    bytes: previews[mode],
                    selected: selected == mode,
                    onTap: () => onSelected(mode),
                  ),
                ),
                if (mode != ScanFilter.values.last)
                  const SizedBox(width: AppDimens.space8),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterTile extends StatelessWidget {
  final String label;
  final Uint8List? bytes;
  final bool selected;
  final VoidCallback onTap;

  const _FilterTile({
    required this.label,
    required this.bytes,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$label filter',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppShape.control),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: selected
                  ? AppColors.primaryContainerDark
                  : AppColors.surfaceContainerDark,
              borderRadius: BorderRadius.circular(AppShape.control),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 62,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: bytes == null
                            ? ColoredBox(color: AppColors.surfaceHighDark)
                            : Image.memory(
                                bytes!,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                              ),
                      ),
                      if (selected)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: NexaStateShape(
                            active: true,
                            color: AppColors.primaryDark,
                            size: 22,
                            sides: 8,
                            child: const Icon(
                              Icons.check_rounded,
                              size: 13,
                              color: AppColors.onPrimaryDark,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: AppDimens.space6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.chipLabel.copyWith(
                    color: selected
                        ? AppColors.onPrimaryContainerDark
                        : AppColors.inkMutedDark,
                    fontSize: 11.5,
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

class _ActionBar extends StatelessWidget {
  final bool cropActive;
  final VoidCallback onRotateLeft;
  final VoidCallback onRotateRight;
  final VoidCallback onAutoCrop;
  final VoidCallback onResetCrop;
  final VoidCallback onApply;

  const _ActionBar({
    required this.cropActive,
    required this.onRotateLeft,
    required this.onRotateRight,
    required this.onAutoCrop,
    required this.onResetCrop,
    required this.onApply,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space12,
        AppDimens.space8,
        AppDimens.space12,
        AppDimens.space12,
      ),
      child: NexaSurface(
        level: NexaSurfaceLevel.floating,
        radius: AppShape.group,
        color: AppColors.surfaceBaseDark,
        padding: const EdgeInsets.all(AppDimens.space10),
        child: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tools = Row(
                children: [
                  Expanded(
                    child: _ToolButton(
                      icon: Icons.rotate_left_rounded,
                      label: 'Left',
                      tooltip: 'Rotate left',
                      onTap: onRotateLeft,
                    ),
                  ),
                  Expanded(
                    child: _ToolButton(
                      icon: Icons.rotate_right_rounded,
                      label: 'Right',
                      tooltip: 'Rotate right',
                      onTap: onRotateRight,
                    ),
                  ),
                  Expanded(
                    child: _ToolButton(
                      icon: Icons.center_focus_strong_rounded,
                      label: 'Auto-crop',
                      tooltip: 'Auto-crop',
                      onTap: onAutoCrop,
                    ),
                  ),
                  if (cropActive)
                    Expanded(
                      child: _ToolButton(
                        icon: Icons.restart_alt_rounded,
                        label: 'Reset',
                        tooltip: 'Reset crop',
                        onTap: onResetCrop,
                      ),
                    ),
                ],
              );
              final apply = FilledButton.icon(
                onPressed: onApply,
                icon: const Icon(Icons.check_rounded, size: 20),
                label: const Text('Apply'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryDark,
                  foregroundColor: AppColors.onPrimaryDark,
                  minimumSize: const Size(112, 52),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.space20,
                  ),
                  shape: const StadiumBorder(),
                ),
              );
              if (constraints.maxWidth < 330) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    tools,
                    const SizedBox(height: AppDimens.space10),
                    apply,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: tools),
                  const SizedBox(width: AppDimens.space10),
                  apply,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  const _ToolButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppShape.control),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppDimens.space4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                NexaExpressiveBadge(
                  icon: icon,
                  tone: NexaTone.secondary,
                  size: 40,
                  iconSize: 20,
                  sides: 10,
                ),
                const SizedBox(height: AppDimens.space4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption.copyWith(
                    color: AppColors.inkMutedDark,
                    fontSize: 11,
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
