import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/dock_chrome.dart';
import '../../shared/widgets/spotify_hero_card.dart';
import 'ambient_clock_faces.dart';

/// Pure-AMOLED slideable Apple StandBy display with 3 swipeable clock faces
/// (Float default, Mint + PC name, Square Analog Dial), burn-in drift protection,
/// optional Night Red tint, and matched-height Analog Clock + Media split view.
class AmbientScreen extends ConsumerStatefulWidget {
  const AmbientScreen({super.key});

  @override
  ConsumerState<AmbientScreen> createState() => _AmbientScreenState();
}

class _AmbientScreenState extends ConsumerState<AmbientScreen> {
  static const List<Offset> _burnInOffsets = [
    Offset(0, 0),
    Offset(8, -5),
    Offset(-7, 6),
    Offset(6, 7),
    Offset(-8, -4),
  ];

  Timer? _shiftTimer;
  int _shiftIndex = 0;

  late final PageController _idleController;
  late final PageController _mediaController;
  bool _wasShowingMedia = false;

  @override
  void initState() {
    super.initState();
    final savedStyle =
        ref.read(deskDockControllerProvider).settings.aodClockStyle.clamp(0, 2);
    _idleController = PageController(initialPage: savedStyle);
    _mediaController = PageController(initialPage: 0);

    Future.microtask(() {
      ref.read(deskDockControllerProvider.notifier).enterAmbientDimming();
    });
    _shiftTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted) {
        setState(() {
          _shiftIndex = (_shiftIndex + 1) % _burnInOffsets.length;
        });
      }
    });
  }

  @override
  void dispose() {
    _shiftTimer?.cancel();
    _idleController.dispose();
    _mediaController.dispose();
    super.dispose();
  }

  Future<void> _wakeDock() async {
    HapticFeedback.lightImpact();
    await ref.read(deskDockControllerProvider.notifier).exitAmbientDimming();
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  void _syncPagerResetIfNeeded(bool showMediaCard) {
    if (showMediaCard && !_wasShowingMedia) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _mediaController.hasClients) {
          _mediaController.jumpToPage(0);
        }
      });
    }
    _wasShowingMedia = showMediaCard;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final connected = state.phase == ConnectionPhase.connected;
    final offset = state.settings.burnInShiftEnabled
        ? _burnInOffsets[_shiftIndex]
        : Offset.zero;
    final nightRed = state.settings.standbyNightTint;
    final showMediaCard = state.media.hasSession && state.media.isPlaying;

    _syncPagerResetIfNeeded(showMediaCard);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          ref.read(deskDockControllerProvider.notifier).exitAmbientDimming();
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _wakeDock,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            top: false,
            bottom: false,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 900),
              curve: Curves.easeInOut,
              transform: Matrix4.translationValues(offset.dx, offset.dy, 0),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 420),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: showMediaCard
                      ? PageView.builder(
                          key: const ValueKey('aod-media-pager'),
                          controller: _mediaController,
                          itemCount: 4,
                          onPageChanged: (index) {
                            HapticFeedback.selectionClick();
                          },
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return _buildAnalogMediaSplit(
                                state: state,
                                controller: controller,
                                connected: connected,
                                nightRed: nightRed,
                              );
                            }
                            return _buildIdleClockFace(
                              faceIndex: index - 1,
                              state: state,
                              nightRed: nightRed,
                            );
                          },
                        )
                      : PageView.builder(
                          key: const ValueKey('aod-idle-pager'),
                          controller: _idleController,
                          itemCount: 3,
                          onPageChanged: (index) {
                            HapticFeedback.selectionClick();
                            controller.updateSettings(
                              state.settings.copyWith(
                                aodClockStyle: index,
                              ),
                            );
                          },
                          itemBuilder: (context, index) => _buildIdleClockFace(
                            faceIndex: index,
                            state: state,
                            nightRed: nightRed,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIdleClockFace({
    required int faceIndex,
    required DeskDockUiState state,
    required bool nightRed,
  }) {
    final use24Hour = state.settings.use24HourFormat;
    return LiveClockStreamBuilder(
      builder: (context, now) {
        final face = switch (faceIndex) {
          1 => StandByMintSplitClock(
              now: now,
              use24Hour: use24Hour,
              nightRed: nightRed,
            ),
          2 => StandByAnalogDialClock(
              now: now,
              nightRed: nightRed,
            ),
          _ => StandByFloatClock(
              now: now,
              use24Hour: use24Hour,
              nightRed: nightRed,
            ),
        };
        return SizedBox.expand(child: face);
      },
    );
  }

  Widget _buildAnalogMediaSplit({
    required DeskDockUiState state,
    required DeskDockController controller,
    required bool connected,
    required bool nightRed,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 28.0;
        final squareSize = math.min(
          constraints.maxHeight * 0.92,
          (constraints.maxWidth * 0.94 - gap) / 2,
        ).clamp(120.0, 420.0);

        return Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Left: 1:1 square analog dial.
              SizedBox(
                width: squareSize,
                height: squareSize,
                child: LiveClockStreamBuilder(
                  builder: (context, now) => StandByAnalogDialClock(
                    now: now,
                    nightRed: nightRed,
                  ),
                ),
              ),
              const SizedBox(width: gap),
              // Right: matching 1:1 square minimalist StandBy media widget.
              SizedBox(
                width: squareSize,
                height: squareSize,
                child: SpotifyHeroCard(
                  media: state.media,
                  enabled: connected,
                  compact: true,
                  ambientMode: true,
                  nightRed: nightRed,
                  onPlayPause: controller.mediaPlayPause,
                  onNext: controller.mediaNext,
                  onPrevious: controller.mediaPrevious,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
