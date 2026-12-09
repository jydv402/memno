import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:memno/logic/theme/app_colors.dart';
import 'package:memno/logic/theme/app_settings.dart';
import 'package:provider/provider.dart';

class _DockItem {
  final IconData icon;
  final String label;
  final int? index; // null for actions
  final bool isAction;
  final VoidCallback? onTap;

  const _DockItem({
    required this.icon,
    required this.label,
    this.index,
    this.isAction = false,
    this.onTap,
  });
}

/// The auto-hiding, macOS-style floating dock for the desktop shell.
///
/// [DesktopDock] expands on hover and collapses to a thin pill after a
/// short idle delay. Placement follows the user's dock-edge preference and
/// the same widget renders horizontally (bottom or top) or vertically
/// (left or right). Navigation items report selection through
/// [onDestinationChanged]; the two action items call [onSearchTap] and
/// [onNewPage] instead.
class DesktopDock extends StatefulWidget {
  /// Index of the destination shown as selected; matches the shell's
  /// destination indexing where 0 is All Notes, 1 Liked, 2 Empty, and 3
  /// Settings.
  final int selectedIndex;

  /// Called with the destination index when a navigation item is tapped.
  final ValueChanged<int> onDestinationChanged;

  /// Called when the Search action item is tapped; the shell opens the
  /// spotlight overlay.
  final VoidCallback onSearchTap;

  /// Called when the New Page action item is tapped; the shell creates a
  /// note and opens it.
  final VoidCallback onNewPage;

  /// Creates the dock; all four callbacks are required because a dock
  /// without navigation or actions is meaningless.
  const DesktopDock({
    super.key,
    required this.selectedIndex,
    required this.onDestinationChanged,
    required this.onSearchTap,
    required this.onNewPage,
  });

  @override
  State<DesktopDock> createState() => _DesktopDockState();
}

class _DesktopDockState extends State<DesktopDock> {
  bool _isVisible = true;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _startHideTimer();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  // Starts or restarts the timer that will hide the dock after a delay
  void _startHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) {
        setState(() {
          _isVisible = false;
        });
      }
    });
  }

  void _cancelHideTimer() {
    _hideTimer?.cancel();
  }

  void _onDockHoverEnter() {
    _cancelHideTimer();
    if (!_isVisible) {
      setState(() {
        _isVisible = true;
      });
    }
  }

  void _onDockHoverExit() {
    _startHideTimer();
  }

  List<_DockItem> _buildItems() {
    return [
      _DockItem(
        icon: widget.selectedIndex == 0 ? Icons.folder : Icons.folder_outlined,
        label: 'All Notes',
        index: 0,
      ),
      _DockItem(
        icon: widget.selectedIndex == 1
            ? Icons.favorite
            : Icons.favorite_border_rounded,
        label: 'Liked Notes',
        index: 1,
      ),
      _DockItem(
        icon: Icons.folder_off_outlined,
        label: 'Empty Notes',
        index: 2,
      ),
      _DockItem(
        icon: widget.selectedIndex == 3
            ? Icons.settings
            : Icons.settings_outlined,
        label: 'Settings',
        index: 3,
      ),
      _DockItem(
        icon: Icons.search_rounded,
        label: 'Search',
        isAction: true,
        onTap: widget.onSearchTap,
      ),
      _DockItem(
        icon: Icons.add_rounded,
        label: 'New Page',
        isAction: true,
        onTap: widget.onNewPage,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = Provider.of<AppColors>(context);
    final String placement = Provider.of<AppSettings>(context).dockPlacement;
    final isHorizontal = placement == 'bottom' || placement == 'top';

    final items = _buildItems();
    final children = <Widget>[];
    for (int i = 0; i < items.length; i++) {
      if (i == 4) {
        // Divider before actions
        children.add(_DockDivider(isHorizontal: isHorizontal));
      }

      final item = items[i];
      final isSelected = !item.isAction && widget.selectedIndex == item.index;

      children.add(
        Padding(
          padding: const EdgeInsets.all(4.0),
          child: _DockButton(
            icon: item.icon,
            label: item.label,
            tooltipBelow: placement == 'top',
            isSelected: isSelected,
            onTap: () {
              if (item.isAction) {
                item.onTap?.call();
              } else if (item.index != null) {
                widget.onDestinationChanged(item.index!);
              }
            },
          ),
        ),
      );
    }

    final dockBody = MouseRegion(
      onEnter: (_) => _onDockHoverEnter(),
      onExit: (_) => _onDockHoverExit(),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_isVisible ? 32 : 12),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: colors.box.withValues(alpha: _isVisible ? 0.55 : 0.35),
              borderRadius: BorderRadius.circular(_isVisible ? 32 : 12),
              border: Border.all(
                color: colors.textClr.withValues(
                  alpha: _isVisible ? 0.15 : 0.1,
                ),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: _isVisible ? 0.15 : 0.05,
                  ),
                  blurRadius: _isVisible ? 24 : 8,
                  offset: _isVisible ? const Offset(0, 8) : const Offset(0, 2),
                ),
              ],
            ),
            padding: EdgeInsets.symmetric(
              horizontal: _isVisible ? 10 : (isHorizontal ? 32 : 8),
              vertical: _isVisible ? 10 : (isHorizontal ? 8 : 32),
            ),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutBack,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(scale: animation, child: child),
                  );
                },
                child: _isVisible
                    ? KeyedSubtree(
                        key: const ValueKey('full_dock'),
                        child: isHorizontal
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: children,
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: children,
                              ),
                      )
                    : KeyedSubtree(
                        key: const ValueKey('collapsed_pill'),
                        child: _CollapsedPill(isHorizontal: isHorizontal),
                      ),
              ),
            ),
          ),
        ),
      ),
    );

    // Calculate layout constraints based on placement
    double? left, right, top, bottom;

    if (placement == 'bottom') {
      left = 0;
      right = 0;
      bottom = 12.0;
    } else if (placement == 'top') {
      left = 0;
      right = 0;
      top = 12.0;
    } else if (placement == 'left') {
      top = 0;
      bottom = 0;
      left = 12.0;
    } else if (placement == 'right') {
      top = 0;
      bottom = 0;
      right = 12.0;
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        AnimatedPositioned(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutBack,
          left: left,
          right: right,
          top: top,
          bottom: bottom,
          child: Align(
            alignment: switch (placement) {
              'bottom' => Alignment.bottomCenter,
              'top' => Alignment.topCenter,
              'left' => Alignment.centerLeft,
              _ => Alignment.centerRight,
            },
            child: dockBody,
          ),
        ),
      ],
    );
  }
}

/// Circle dock button with a tooltip.
class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.icon,
    required this.label,
    required this.tooltipBelow,
    required this.isSelected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool tooltipBelow;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Provider.of<AppColors>(context);
    return Tooltip(
      message: label,
      preferBelow: tooltipBelow,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      margin: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: colors.toastBg,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: TextStyle(
        fontFamily: 'GoogleSans',
        color: colors.toastText,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      child: Material(
        color: isSelected ? colors.accnt : colors.pill.withValues(alpha: 0.25),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: colors.textClr.withValues(alpha: 0.15),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Icon(
                icon,
                color: isSelected ? Colors.black : colors.textClr,
                size: 22,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Divider drawn before the action items (Search / New Page).
class _DockDivider extends StatelessWidget {
  const _DockDivider({required this.isHorizontal});

  final bool isHorizontal;

  @override
  Widget build(BuildContext context) {
    final color = Provider.of<AppColors>(
      context,
    ).textClr.withValues(alpha: 0.2);
    return isHorizontal
        ? Container(
            width: 1,
            height: 28,
            color: color,
            margin: const EdgeInsets.symmetric(horizontal: 8),
          )
        : Container(
            height: 1,
            width: 28,
            color: color,
            margin: const EdgeInsets.symmetric(vertical: 8),
          );
  }
}

/// The thin pill shown when the dock is collapsed.
class _CollapsedPill extends StatelessWidget {
  const _CollapsedPill({required this.isHorizontal});

  final bool isHorizontal;

  @override
  Widget build(BuildContext context) {
    final color = Provider.of<AppColors>(
      context,
    ).textClr.withValues(alpha: 0.5);
    return isHorizontal
        ? Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          )
        : Container(
            width: 4,
            height: 40,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          );
  }
}
