import 'dart:async';
import 'dart:io' show Platform;

import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lottie/lottie.dart';
import 'package:memno/logic/functionality/check_update.dart';
import 'package:memno/logic/functionality/code_gen.dart';
import 'package:memno/logic/functionality/debouncer.dart';
import 'package:memno/logic/functionality/note_list.dart';
import 'package:memno/logic/sync/auth/sync_auth_view_model.dart';
import 'package:memno/logic/sync/models/sync_failure.dart';
import 'package:memno/logic/sync/models/sync_status.dart';
import 'package:memno/logic/sync/sync_status_formatter.dart';
import 'package:memno/logic/sync/sync_view_model.dart';
import 'package:memno/logic/theme/app_colors.dart';
import 'package:memno/logic/theme/app_settings.dart';
import 'package:memno/main.dart';
import 'package:memno/mobile/components/haptic_app_bar.dart';
import 'package:memno/mobile/components/home_search_tile.dart';
import 'package:memno/mobile/components/home_top_accent_box.dart';
import 'package:memno/mobile/components/navigation/home_custom_fab.dart';
import 'package:memno/mobile/components/show_toast.dart';
import 'package:memno/mobile/components/sub_tile.dart';
import 'package:memno/mobile/pages/settings_page.dart';
import 'package:memno/mobile/pages/share_target_page.dart';
import 'package:provider/provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:update_checker_bottom_sheet/update_checker_bottom_sheet.dart';

/// Root screen of the mobile UI: the scrollable note grid with its accent
/// header, search FAB, share-intent intake, and update check.
///
/// [HomePage] owns the note-filter toggle state (All, Liked, Empty), the
/// debounced search-by-code query, and the expanding search bar. It also
/// registers the share-intent listeners (warm stream and cold-start
/// initial media) that push [ShareTargetPage], and runs the GitHub update
/// check once per launch after the first frame.
class HomePage extends StatefulWidget {
  /// Creates the home screen; it has no parameters because all state is
  /// internal and the providers come from the tree.
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  NoteFilter _filter = NoteFilter.all;
  final TextEditingController _searchController = TextEditingController();
  String _searchedCode = '';
  bool isSearchBarVisible = false;
  final Debouncer _debouncer = Debouncer(const Duration(milliseconds: 300));
  StreamSubscription? _shareSubscription;
  SyncViewModel? _watchedSync;
  int _lastRateLimitNoticeCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initShareIntent();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdates());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final syncViewModel = Provider.of<SyncViewModel>(context, listen: false);
    if (!identical(syncViewModel, _watchedSync)) {
      _watchedSync?.removeListener(_onSyncChanged);
      _watchedSync = syncViewModel;
      _lastRateLimitNoticeCount = syncViewModel.rateLimitNoticeCount;
      syncViewModel.addListener(_onSyncChanged);
    }
  }

  void _onSyncChanged() {
    final vm = _watchedSync;
    if (vm == null || vm.rateLimitNoticeCount == _lastRateLimitNoticeCount) {
      return;
    }
    _lastRateLimitNoticeCount = vm.rateLimitNoticeCount;
    final message = vm.rateLimitNoticeMessage;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showToastMsg(context, message);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    context.read<SyncViewModel>().onAppLifecycleChanged(state);
  }

  void _checkForUpdates() async {
    if (mounted) {
      await checkAppUpdate(context, false, UpdateCheckerStyle.bottomSheet);
    }
  }

  void _initShareIntent() {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    // Handle shares received while app is running
    _shareSubscription = ReceiveSharingIntent.instance.getMediaStream().listen((
      List<SharedMediaFile> value,
    ) {
      if (value.isNotEmpty) {
        final sharedText = value.first.path;
        if (sharedText.isNotEmpty) {
          _navigateToShareTarget(sharedText);
        }
      }
    });

    // Handle shares that launched the app (cold start)
    ReceiveSharingIntent.instance.getInitialMedia().then((
      List<SharedMediaFile> value,
    ) {
      if (value.isNotEmpty) {
        final sharedText = value.first.path;
        if (sharedText.isNotEmpty) {
          _navigateToShareTarget(sharedText);
        }
      }
    });
  }

  void _navigateToShareTarget(String sharedText) {
    // Use the global navigatorKey so we can navigate even during init
    WidgetsBinding.instance.addPostFrameCallback((_) {
      navigatorKey.currentState?.push(
        MaterialPageRoute(
          builder: (context) => ShareTargetPage(sharedText: sharedText),
        ),
      );
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watchedSync?.removeListener(_onSyncChanged);
    _shareSubscription?.cancel();
    _debouncer.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void switchSearchMode() {
    setState(() {
      isSearchBarVisible = !isSearchBarVisible;
    });
  }

  /// Clears the search query and collapses back to the FAB.
  void _resetSearch() {
    setState(() {
      _searchController.clear();
      _searchedCode = '';
    });
  }

  List<int> listFilter(CodeGen codeProvider) {
    return filterAndSortNotes(
      codeProvider,
      filter: _filter,
      query: _searchedCode,
    );
  }

  /// Search function
  ///
  /// Debounced to prevent too many UI rebuilds.
  void _onSearch(String searchQuery) {
    _debouncer(() {
      setState(() {
        _searchedCode = searchQuery;
      });

      if (searchQuery.isNotEmpty) {
        // Temporary filter run
        // Computed just to get the count for toast
        // Heavy, might remove later
        final codeProvider = context.read<CodeGen>();
        final results = listFilter(codeProvider);

        showToastMsg(
          context,
          "${results.length} results found for \"$searchQuery\"",
        );
      }
    });
  }

  String _emptyMsg() {
    if (_searchedCode.isNotEmpty) {
      return "No results found for \"$_searchedCode\"";
    }
    switch (_filter) {
      case NoteFilter.all:
        return "It's so empty here!\nPress the + button to generate a\nNew Code";
      case NoteFilter.liked:
        return "No liked codes yet";
      case NoteFilter.empty:
        return "No empty codes yet";
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Provider.of<AppColors>(context);

    return Scaffold(
      backgroundColor: colors.bgClr,
      appBar: HapticAppBar(
        backgroundColor: colors.bgClr,
        foregroundColor: colors.fgClr,
        surfaceTintColor: colors.bgClr,
        actions: const [_MobileSyncStatusAction()],
        // Settings button
        // Show the animation to the settings page
        leading: OpenContainer(
          transitionType: ContainerTransitionType.fade,
          openBuilder: (context, _) => const SettingsPage(),
          closedElevation: 0,
          closedColor: Colors.transparent,
          openColor: Theme.of(context).scaffoldBackgroundColor,
          middleColor: Theme.of(context).scaffoldBackgroundColor,
          closedBuilder: (context, openContainer) => IconButton(
            onPressed: () {
              Provider.of<AppSettings>(context, listen: false).triggerHaptic();
              openContainer();
            },
            icon: const Icon(Icons.menu_rounded),
          ),
        ),
      ),
      body: Consumer<CodeGen>(
        builder: (context, codeProvider, child) {
          if (!codeProvider.isReady) {
            return const Center(child: CircularProgressIndicator());
          }

          final filteredList = listFilter(codeProvider);

          return filteredList.isEmpty
              ? ListView(
                  children: [
                    TopAccentBox(
                      colors: colors,
                      length: filteredList.length,
                      customToggle: _customToggleButtons(context),
                    ),
                    const SizedBox(height: 80),
                    LottieBuilder.asset(
                      'assets/empty.lottie',
                      height: MediaQuery.of(context).size.width / 3,
                    ),
                    Text(
                      _emptyMsg(),
                      style: TextStyle(
                        color: colors.textClr,
                        fontFamily: 'GoogleSans',
                        height: 2,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    SizedBox(height: MediaQuery.of(context).size.height * 0.35),
                  ],
                )
              : ListView.builder(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).size.height * 0.40,
                  ),
                  itemCount: filteredList.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return TopAccentBox(
                        colors: colors,
                        length: filteredList.length,
                        customToggle: _customToggleButtons(context),
                      );
                    } else {
                      final code = filteredList[index - 1];
                      final date = codeProvider.getDateForCode(code);
                      final isLiked = codeProvider.getLikeForCode(code);
                      return SubTileStack(
                        code: code,
                        date: date,
                        isLiked: isLiked,
                      );
                    }
                  },
                );
        },
      ),
      floatingActionButton: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        transitionBuilder: (Widget child, Animation<double> animation) {
          return ScaleTransition(scale: animation, child: child);
        },
        child: isSearchBarVisible
            ? SearchTile(
                searchController: _searchController,
                onSearch: _onSearch,
                onPressed: () {
                  switchSearchMode();
                  _resetSearch();
                },
              )
            : CustomFAB(
                key: const ValueKey('fabToggle'),
                onSearch: () {
                  if (context.read<CodeGen>().codeList.isEmpty) {
                    showToastMsg(context, "No notes to search for");
                  } else {
                    switchSearchMode();
                    _resetSearch();
                  }
                },
              ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }

  Widget _customToggleButtons(BuildContext context) {
    final colors = Provider.of<AppColors>(context);
    final widthOfToggle = MediaQuery.of(context).size.width * 0.05;
    return ToggleButtons(
      borderColor: Colors.black,
      selectedBorderColor: Colors.black,
      selectedColor: colors.accntText,
      fillColor: colors.accntPill,
      color: Colors.black,
      direction: Axis.horizontal,
      onPressed: (int index) {
        Provider.of<AppSettings>(context, listen: false).triggerHaptic();
        setState(() {
          _filter = NoteFilter.values[index];
        });
      },
      borderRadius: BorderRadius.circular(50),
      isSelected: NoteFilter.values.map((e) => e == _filter).toList(),
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: widthOfToggle,
            vertical: 19,
          ),
          child: const Text(
            '   All   ',
            style: TextStyle(fontFamily: 'GoogleSans'),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: widthOfToggle,
            vertical: 19,
          ),
          child: const Text(
            'Liked',
            style: TextStyle(fontFamily: 'GoogleSans'),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: widthOfToggle,
            vertical: 19,
          ),
          child: const Text(
            'Empty',
            style: TextStyle(fontFamily: 'GoogleSans'),
          ),
        ),
      ],
    );
  }
}

/// Compact top-right app-bar sync status indicator scoped via `select`.
final class _MobileSyncStatusAction extends StatelessWidget {
  const _MobileSyncStatusAction();

  @override
  Widget build(BuildContext context) {
    final isSignedIn = context.select<SyncAuthViewModel, bool>(
      (auth) => auth.isSignedIn,
    );
    if (!isSignedIn) return const SizedBox.shrink();

    final status = context.select<SyncViewModel, SyncStatus>((vm) => vm.status);
    final colors = Provider.of<AppColors>(context);

    return switch (status) {
      SyncInProgress(:final phase) => Tooltip(
        message: '$phase…',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.accnt,
            ),
          ),
        ),
      ),
      SyncFailed(:final failure) => IconButton(
        tooltip: failure.userMessage,
        icon: Icon(Icons.sync_problem_rounded, color: colors.dangerClr),
        onPressed: () => _triggerSync(context),
      ),
      SyncIdle() || SyncSucceeded() => IconButton(
        tooltip: SyncStatusFormatter.describe(
          status,
          nowUtc: DateTime.now().toUtc(),
        ),
        icon: Icon(
          Icons.cloud_done_outlined,
          color: colors.fgClr.withValues(alpha: 0.7),
          size: 20,
        ),
        onPressed: () => _triggerSync(context),
      ),
    };
  }

  Future<void> _triggerSync(BuildContext context) async {
    context.read<AppSettings>().triggerHaptic();
    final result = await context.read<SyncViewModel>().syncNow();
    if (!context.mounted) return;
    if (result case SyncFailed(
      :final failure,
    ) when failure is SyncRateLimitFailure) {
      return;
    }
    showToastMsg(
      context,
      SyncStatusFormatter.describe(result, nowUtc: DateTime.now().toUtc()),
    );
  }
}
