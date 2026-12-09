import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:memno/desktop/components/desktop_notification.dart';
import 'package:memno/desktop/components/note_card.dart';
import 'package:memno/logic/functionality/code_gen.dart';
import 'package:memno/logic/functionality/edit_mode.dart';
import 'package:memno/logic/functionality/link_utils.dart';
import 'package:memno/logic/functionality/note_operations.dart';
import 'package:memno/logic/functionality/preview_map.dart';
import 'package:memno/logic/theme/app_colors.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

/// Implements the desktop note detail page.
/// Displays a single note page's content, listing individual text entries and link cards
/// in a responsive grid layout. Includes an inline editor panel for adding entries,
/// modifying existing ones, or renaming the note title. Supports liking/favoriting,
/// copying links, and sharing.
///
/// Desktop note detail page with a responsive masonry-style card grid.
///
/// Shows note title, entries as [NoteCard] widgets in a [Wrap]-based
/// responsive layout, and a floating input bar at the bottom for adding
/// or editing entries.
class DesktopNotePage extends StatefulWidget {
  /// Six-digit note page code.
  final int code;

  /// Callback to return to the grid home view.
  final VoidCallback onBack;

  /// Creates the detail page for [code]; [onBack] returns to the grid and
  /// is invoked by the top bar's back button.
  const DesktopNotePage({super.key, required this.code, required this.onBack});

  @override
  State<DesktopNotePage> createState() => _DesktopNotePageState();
}

class _DesktopNotePageState extends State<DesktopNotePage> {
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();

  /// Current input editing mode (add new entry, edit existing entry, or rename title).
  EditMode _editMode = EditMode.add;

  /// Index of the entry being edited, applicable when editing an existing entry.
  int _editIndex = -1;

  /// Whether the input bar is visible.
  bool _showInputBar = false;

  @override
  void dispose() {
    _inputController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  // Action Handlers

  void _startAddEntry() {
    setState(() {
      _editMode = EditMode.add;
      _editIndex = -1;
      _inputController.clear();
      _showInputBar = true;
    });
    _inputFocusNode.requestFocus();
  }

  void _startEditEntry(int index, String currentText) {
    setState(() {
      _editMode = EditMode.editEntry;
      _editIndex = index;
      _inputController.text = currentText;
      _showInputBar = true;
    });
    _inputFocusNode.requestFocus();
  }

  void _startEditTitle(String currentTitle) {
    setState(() {
      _editMode = EditMode.editTitle;
      _editIndex = -1;
      _inputController.text = currentTitle;
      _showInputBar = true;
    });
    _inputFocusNode.requestFocus();
  }

  void _confirmInput() {
    final text = _inputController.text.trim();
    if (text.isEmpty) return;

    final codeProvider = context.read<CodeGen>();

    switch (_editMode) {
      case EditMode.add:
        // Add new entry
        codeProvider.addLink(widget.code, text);
        showDesktopNotification(context, 'Entry added');
      case EditMode.editEntry:
        // Edit existing entry
        codeProvider.editLink(widget.code, _editIndex, text);
        showDesktopNotification(context, 'Entry updated');
      case EditMode.editTitle:
        // Edit title
        codeProvider.addHead(widget.code, text);
        showDesktopNotification(context, 'Title updated');
    }

    setState(() {
      _showInputBar = false;
      _inputController.clear();
      _editMode = EditMode.add;
      _editIndex = -1;
    });
  }

  void _cancelInput() {
    setState(() {
      _showInputBar = false;
      _inputController.clear();
      _editMode = EditMode.add;
      _editIndex = -1;
    });
  }

  void _copyEntry(String content) {
    Clipboard.setData(ClipboardData(text: content));
    showDesktopNotification(context, 'Copied to clipboard');
  }

  void _shareEntry(String content) {
    SharePlus.instance.share(ShareParams(text: content));
  }

  void _deleteEntry(int index) {
    final colors = Provider.of<AppColors>(context, listen: false);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.box,
        title: Text(
          'Delete Entry',
          style: TextStyle(
            fontFamily: 'GoogleSans',
            fontSize: 20,
            color: colors.textClr,
          ),
        ),
        content: Text(
          'Are you sure you want to delete this entry?',
          style: TextStyle(
            fontFamily: 'GoogleSans',
            fontSize: 16,
            color: colors.textClr,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: TextStyle(fontFamily: 'GoogleSans', color: colors.textClr),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              final codeProvider = context.read<CodeGen>();
              final previewMap = context.read<PreviewMap>();
              deleteEntryWithPreviews(
                codeProvider,
                previewMap,
                widget.code,
                index,
              );
              showDesktopNotification(context, 'Entry deleted');
            },
            child: Text(
              'Delete',
              style: TextStyle(
                fontFamily: 'GoogleSans',
                color: colors.dangerClr,
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _isUrl(String text) {
    return LinkUtils.hasLink(text);
  }

  // Build Method

  @override
  Widget build(BuildContext context) {
    final colors = Provider.of<AppColors>(context);

    return Consumer<CodeGen>(
      builder: (context, codeProvider, _) {
        final links = codeProvider.getLinksForCode(widget.code);
        final title = codeProvider.getHeadForCode(widget.code);

        return Stack(
          children: [
            Column(
              children: [
                //  Top Bar
                _NoteTopBar(
                  title: title,
                  code: widget.code,
                  onBack: widget.onBack,
                  onEditTitle: () => _startEditTitle(title),
                  onToggleLike: () {
                    final wasLiked = codeProvider.getLikeForCode(widget.code);
                    codeProvider.toggleLike(widget.code);
                    showDesktopNotification(
                      context,
                      wasLiked ? 'Removed from liked' : 'Added to liked',
                    );
                  },
                ),

                //  Content Grid
                Expanded(
                  child: links.isEmpty
                      ? const _EmptyNoteState()
                      : _buildGrid(colors, links),
                ),

                // Reserve space for input bar
                if (_showInputBar) const SizedBox(height: 80),
              ],
            ),

            //  Floating Input Bar
            if (_showInputBar)
              _NoteInputBar(
                controller: _inputController,
                focusNode: _inputFocusNode,
                hintText: switch (_editMode) {
                  EditMode.add => 'Add a link or note...',
                  EditMode.editEntry => 'Edit entry...',
                  EditMode.editTitle => 'Edit title...',
                },
                confirmColor: switch (_editMode) {
                  EditMode.add => colors.successClr,
                  EditMode.editEntry => colors.infoClr,
                  EditMode.editTitle => colors.warningClr,
                },
                onConfirm: _confirmInput,
                onCancel: _cancelInput,
              ),

            //  FAB to add entry (when input bar is hidden)
            if (!_showInputBar)
              Positioned(
                bottom: 24,
                right: 24,
                child: FloatingActionButton(
                  backgroundColor: colors.accnt,
                  foregroundColor: Colors.black,
                  onPressed: _startAddEntry,
                  child: const Icon(Icons.add_rounded),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildGrid(AppColors colors, List<String> links) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final columns = (availableWidth / 320).floor().clamp(1, 4);
        final cardWidth =
            (availableWidth - 48 - ((columns - 1) * 16)) / columns;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 100),
          child: Wrap(
            spacing: 16,
            runSpacing: 16,
            children: List.generate(links.length, (index) {
              final content = links[index];
              final isUrl = _isUrl(content);

              return SizedBox(
                width: cardWidth.clamp(280, 600).toDouble(),
                child: NoteCard(
                  index: index + 1,
                  content: content,
                  isUrl: isUrl,
                  onEdit: () => _startEditEntry(index, content),
                  onCopy: () => _copyEntry(content),
                  onShare: () => _shareEntry(content),
                  onDelete: () => _deleteEntry(index),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}

/// Top bar of the desktop note page: back button, double-tap-to-edit title,
/// like toggle, and the note code badge.
class _NoteTopBar extends StatelessWidget {
  const _NoteTopBar({
    required this.title,
    required this.code,
    required this.onBack,
    required this.onEditTitle,
    required this.onToggleLike,
  });

  final String title;
  final int code;
  final VoidCallback onBack;
  final VoidCallback onEditTitle;
  final VoidCallback onToggleLike;

  @override
  Widget build(BuildContext context) {
    final colors = Provider.of<AppColors>(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(24, 20, 24, 8),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: colors.accnt,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          // Back button
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            color: Colors.black,
            onPressed: onBack,
            tooltip: 'Back to grid',
          ),
          const SizedBox(width: 12),

          // Title
          Expanded(
            child: GestureDetector(
              onDoubleTap: onEditTitle,
              child: Text(
                title.isNotEmpty ? title : 'Untitled Note',
                style: const TextStyle(
                  fontFamily: 'GoogleSans',
                  fontWeight: FontWeight.w700,
                  fontSize: 28,
                  color: Colors.black,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),

          // Edit title button
          IconButton(
            icon: const Icon(Icons.edit_rounded, size: 20),
            color: Colors.black54,
            onPressed: onEditTitle,
            tooltip: 'Edit title',
          ),

          // Like button
          Consumer<CodeGen>(
            builder: (context, codeProvider, _) {
              final isLiked = codeProvider.getLikeForCode(code);
              return IconButton(
                icon: Icon(
                  isLiked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 20,
                ),
                color: isLiked ? colors.likeClr : Colors.black54,
                onPressed: onToggleLike,
                tooltip: isLiked ? 'Unlike' : 'Like',
              );
            },
          ),

          const SizedBox(width: 4),

          // Code badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '#$code',
              style: const TextStyle(
                fontFamily: 'GoogleSans',
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Empty-state text shown when a note page has no entries yet.
class _EmptyNoteState extends StatelessWidget {
  const _EmptyNoteState();

  @override
  Widget build(BuildContext context) {
    final colors = Provider.of<AppColors>(context);
    return Padding(
      padding: const EdgeInsets.only(left: 24, top: 40),
      child: Text(
        ">  Empty note page.\n>  Let's start with adding a new Link or Note.\n>  Add a space after Link to add a trailing Note.",
        style: TextStyle(
          color: colors.textClr,
          fontFamily: 'GoogleSans',
          fontSize: 16,
          height: 2,
        ),
      ),
    );
  }
}

/// Floating, centered input bar for adding/editing entries or the title.
///
/// Renders a spotlight-style blurred backdrop over the page; tapping it,
/// pressing Esc, or the cancel button all dismiss the bar. The bar itself is a
/// 56px-minimum pill matching the desktop search bar: it starts at a single
/// line and grows with multi-line input. The parent owns the [EditMode] switch
/// and passes the resulting hint text and confirm-button color; this widget
/// only handles layout and shortcuts.
class _NoteInputBar extends StatelessWidget {
  const _NoteInputBar({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.confirmColor,
    required this.onConfirm,
    required this.onCancel,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final Color confirmColor;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = Provider.of<AppColors>(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final barWidth = (screenWidth - 100).clamp(300.0, 560.0);

    return Positioned.fill(
      child: Stack(
        children: [
          //  Blurred Backdrop
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onCancel,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.3)),
              ),
            ),
          ),

          //  Centered Input Bar
          Center(
            child: Container(
              width: barWidth,
              constraints: const BoxConstraints(minHeight: 56),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              decoration: BoxDecoration(
                color: colors.box,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: colors.pill.withValues(alpha: 0.3)),
              ),
              child: Row(
                spacing: 8,
                children: [
                  // Input field
                  Expanded(
                    child: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(
                          LogicalKeyboardKey.enter,
                          control: true,
                        ): onConfirm,
                        const SingleActivator(LogicalKeyboardKey.escape):
                            onCancel,
                      },
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        minLines: 1,
                        maxLines: null,
                        style: TextStyle(
                          fontFamily: 'GoogleSans',
                          fontSize: 16,
                          color: colors.textClr,
                        ),
                        decoration: InputDecoration(
                          hintText: hintText,
                          hintStyle: TextStyle(
                            fontFamily: 'GoogleSans',
                            fontSize: 16,
                            color: colors.textClr.withValues(alpha: 0.4),
                          ),
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ),

                  // Confirm button
                  IconButton(
                    icon: Icon(
                      Icons.check_rounded,
                      color: confirmColor,
                      size: 20,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: onConfirm,
                    tooltip: 'Confirm (Ctrl+Enter)',
                  ),

                  // Cancel button
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      color: colors.dangerClr,
                      size: 20,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: onCancel,
                    tooltip: 'Cancel (Esc)',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
