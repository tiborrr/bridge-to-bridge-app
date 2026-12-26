import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/live_race_provider.dart';
import '../services/location_service.dart';
import '../services/user_preferences_service.dart';
import '../services/websocket_service.dart';
import '../widgets/gpx_simulation_controls.dart';
import '../widgets/race_summary_overlay.dart';

class RowerLiveRaceScreen extends StatefulWidget {
  final VoidCallback onStop;
  final bool? initialDaylightMode;

  const RowerLiveRaceScreen({
    super.key,
    required this.onStop,
    this.initialDaylightMode,
  });

  @override
  State<RowerLiveRaceScreen> createState() => _RowerLiveRaceScreenState();
}

class _RowerLiveRaceScreenState extends State<RowerLiveRaceScreen> {
  late bool _daylightMode;
  bool _orientationLocked = false;
  bool _wetScreenLocked = false;
  String? _calibrationFeedback;
  bool _calibrationSuccess = true;

  @override
  void initState() {
    super.initState();
    _daylightMode = widget.initialDaylightMode ?? false;
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = context.read<UserPreferencesService>();
      final saved = await prefs.load();
      if (!mounted) return;
      setState(() {
        if (widget.initialDaylightMode == null) {
          _daylightMode = saved.highContrastDaylight;
        }
        _orientationLocked = saved.orientationLocked;
      });
      if (saved.orientationLocked && saved.lockedOrientationAxis != null) {
        if (saved.lockedOrientationAxis == 'landscapeLeft') {
          await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft]);
        } else if (saved.lockedOrientationAxis == 'landscapeRight') {
          await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeRight]);
        } else {
          await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
        }
      }
    } catch (_) {}
  }

  void _toggleDaylightMode() {
    setState(() => _daylightMode = !_daylightMode);
    try {
      context.read<UserPreferencesService>().saveDaylightMode(_daylightMode);
    } catch (_) {}
  }

  Future<void> _toggleOrientationLock(
    Orientation currentOrientation,
    LiveRaceProvider provider,
  ) async {
    final nextLocked = !_orientationLocked;
    // Lock to the CURRENT landscape side (inferred from gravity) so locking never flips 180°.
    final axis = currentOrientation == Orientation.landscape
        ? provider.preferredLandscapeAxis
        : 'portrait';
    setState(() => _orientationLocked = nextLocked);
    try {
      context.read<UserPreferencesService>().saveOrientationLocked(nextLocked, axis: axis);
    } catch (_) {}

    if (nextLocked) {
      if (axis == 'landscapeRight') {
        await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeRight]);
      } else if (axis == 'landscapeLeft') {
        await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft]);
      } else {
        await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      }
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  void _onCalibrate(LiveRaceProvider provider) {
    if (provider.raceState == RaceState.racing) return;
    HapticFeedback.mediumImpact();
    final outcome = provider.calibrateWithFeedback();
    setState(() {
      _calibrationSuccess = outcome.success;
      _calibrationFeedback = outcome.message;
    });
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() => _calibrationFeedback = null);
      }
    });
  }

  void _onResetCalibration(LiveRaceProvider provider) {
    if (provider.raceState == RaceState.racing) return;
    HapticFeedback.selectionClick();
    provider.resetCalibration();
    setState(() {
      _calibrationSuccess = true;
      _calibrationFeedback = 'Kalibratie en as-vergrendeling gereset.';
    });
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _calibrationFeedback = null);
      }
    });
  }

  Future<void> _confirmFinish(BuildContext context, LiveRaceProvider provider) async {
    final frozenTime = provider.formattedElapsedTime;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1E26),
        title: const Text('Run Finishen?', style: TextStyle(color: Colors.white)),
        content: Text(
          'Vastgelegde tijd: $frozenTime. Wil je de run nu afronden?',
          style: const TextStyle(color: Color(0xFFCBD5E1)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Doorroeien', style: TextStyle(color: Color(0xFFCBD5E1))),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Ja, finish',
              style: TextStyle(color: Color(0xFF34D399), fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      provider.manualFinishRace();
    } else {
      // Clears frozen timestamp even when dismissed by tapping outside or back button!
      provider.clearCapturedManualFinishTimestamp();
    }
  }

  void _confirmStop(BuildContext context, LiveRaceProvider provider) {
    final isRacing = provider.raceState == RaceState.racing;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1E26),
        title: const Text('Sessie Stoppen', style: TextStyle(color: Colors.white)),
        content: Text(
          isRacing
              ? 'Je bent nog bezig met een run. Wil je finishen & opslaan, of direct stoppen?'
              : 'Weet je zeker dat je het roeierscherm wilt verlaten?',
          style: const TextStyle(color: Color(0xFFCBD5E1)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuleren', style: TextStyle(color: Color(0xFFCBD5E1))),
          ),
          if (isRacing)
            TextButton(
              onPressed: () {
                provider.captureManualFinishTimestamp();
                Navigator.pop(ctx);
                provider.manualFinishRace();
              },
              child: const Text(
                'Finish & Opslaan',
                style: TextStyle(color: Color(0xFF34D399), fontWeight: FontWeight.bold),
              ),
            ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.onStop();
            },
            child: const Text(
              'Ja, stop',
              style: TextStyle(color: Color(0xFFF87171), fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  // WCAG AAA contrast-verified palette (>= 7:1 on white in daylight, >= 7:1 on black in dark)
  Color get _greenAccent =>
      _daylightMode ? const Color(0xFF065F46) : const Color(0xFF34D399);
  Color get _amberAccent =>
      _daylightMode ? const Color(0xFF92400E) : const Color(0xFFFBBF24);
  Color get _redAccent =>
      _daylightMode ? const Color(0xFF991B1B) : const Color(0xFFF87171);
  Color get _blueAccent =>
      _daylightMode ? const Color(0xFF1E40AF) : const Color(0xFF60A5FA);
  Color get _mutedAccent =>
      _daylightMode ? const Color(0xFF334155) : const Color(0xFF94A3B8);

  @override
  Widget build(BuildContext context) {
    return Consumer<LiveRaceProvider>(
      builder: (context, provider, child) {
        if (provider.raceState == RaceState.finished && provider.completedSummary != null) {
          return Scaffold(
            backgroundColor: _daylightMode ? const Color(0xFFF4F6F9) : const Color(0xFF0E1117),
            body: RaceSummaryOverlay(
              provider: provider,
              onClose: widget.onStop,
              daylightMode: _daylightMode,
            ),
          );
        }

        final bgColor = _daylightMode ? const Color(0xFFF1F5F9) : Colors.black;
        final cardBg = _daylightMode ? Colors.white : const Color(0xFF161A20);
        final textPrimary = _daylightMode ? const Color(0xFF0A1628) : Colors.white;
        final textSecondary = _daylightMode ? const Color(0xFF334155) : const Color(0xFFCBD5E1);
        final cardBorder = _daylightMode ? const Color(0xFF475569) : const Color(0xFF3A4250);

        final spm = provider.displaySpm != null ? provider.displaySpm!.toStringAsFixed(0) : '--';
        final pitch = provider.currentMetrics?.pitch?.toStringAsFixed(0) ?? '--';
        final roll = provider.currentMetrics?.roll?.toStringAsFixed(0) ?? '--';
        final speedVal = (!provider.isGpsStale && provider.currentSpeedKmh > 0.1)
            ? provider.currentSpeedKmh.toStringAsFixed(1)
            : '--';

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !_wetScreenLocked) {
              _confirmStop(context, provider);
            }
          },
          child: Scaffold(
            backgroundColor: bgColor,
            body: SafeArea(
              child: OrientationBuilder(
                builder: (context, orientation) {
                  final isLandscape = orientation == Orientation.landscape;
                  return Column(
                    children: [
                      _buildHeaderBar(
                        provider: provider,
                        orientation: orientation,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),

                      if (provider.recoverableRaceSnapshot != null)
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: _daylightMode ? Colors.white : _amberAccent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _amberAccent, width: 1.5),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.restore, color: _amberAccent, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Afgebroken race gevonden — tijd hervatten?',
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: provider.dismissRecoveredRace,
                                child: Text('Negeer', style: TextStyle(color: textSecondary)),
                              ),
                              ElevatedButton(
                                onPressed: provider.resumeRecoveredRace,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _greenAccent,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                ),
                                child: const Text(
                                  'Herstel',
                                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        ),

                      if (provider.hasMySeatConflict)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: _amberAccent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _amberAccent),
                          ),
                          child: Text(
                            'Let op: Bank ${provider.seatNumber} is door meerdere roeiers gekozen!',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: _amberAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),

                      if (provider.isSimulationMode)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                          child: GpxSimulationControls(
                            margin: EdgeInsets.zero,
                            initiallyCollapsed: true,
                          ),
                        ),

                      if (_calibrationFeedback != null)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: (_calibrationSuccess ? _greenAccent : _amberAccent)
                                .withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _calibrationSuccess ? _greenAccent : _amberAccent,
                            ),
                          ),
                          child: Text(
                            _calibrationFeedback!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),

                      Expanded(
                        child: isLandscape
                            ? _buildLandscapeContent(
                                provider: provider,
                                spm: spm,
                                speedVal: speedVal,
                                pitch: pitch,
                                roll: roll,
                                cardBg: cardBg,
                                cardBorder: cardBorder,
                                textPrimary: textPrimary,
                                textSecondary: textSecondary,
                              )
                            : _buildPortraitContent(
                                provider: provider,
                                spm: spm,
                                speedVal: speedVal,
                                pitch: pitch,
                                roll: roll,
                                cardBg: cardBg,
                                cardBorder: cardBorder,
                                textPrimary: textPrimary,
                                textSecondary: textSecondary,
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeaderBar({
    required LiveRaceProvider provider,
    required Orientation orientation,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final isRacing = provider.raceState == RaceState.racing;
    final stateColor = isRacing ? _greenAccent : _amberAccent;
    final sideColor = provider.side == 'port' ? _redAccent : _greenAccent;
    final sideLabel = provider.side == 'port' ? 'BB' : 'SB';
    final seatBadge = provider.isStroke
        ? 'SLAG · B${provider.seatNumber ?? 8} $sideLabel'
        : 'BANK ${provider.seatNumber ?? '-'} · $sideLabel';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: _daylightMode ? Colors.white : sideColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: sideColor, width: 1.5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: sideColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 4),
                Text(
                  seatBadge,
                  style: TextStyle(color: textPrimary, fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            decoration: BoxDecoration(
              color: _daylightMode ? Colors.white : stateColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: stateColor, width: 1.5),
            ),
            child: Text(
              isRacing ? 'RACE' : 'WACHT',
              style: TextStyle(color: stateColor, fontSize: 10, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 4),
          if (!provider.isSoloMode) _buildWsChip(provider),
          const Spacer(),
          // Haptics toggle (disabled while wet-screen locked)
          IconButton(
            tooltip: provider.hapticsEnabled ? 'Trilsignalen uit' : 'Trilsignalen aan',
            icon: Icon(
              provider.hapticsEnabled ? Icons.vibration : Icons.notifications_off_outlined,
              color: provider.hapticsEnabled ? _greenAccent : textSecondary,
              size: 19,
            ),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            onPressed: _wetScreenLocked
                ? null
                : () {
                    final next = !provider.hapticsEnabled;
                    provider.setHapticsEnabled(next);
                    try {
                      context.read<UserPreferencesService>().saveHapticsEnabled(next);
                    } catch (_) {}
                  },
          ),
          // Wet-screen lock: 1 tap engages lock; unlocking REQUIRES long-press on bottom bar!
          IconButton(
            tooltip: _wetScreenLocked
                ? 'Vergrendeld (houd onderste balk ingedrukt om te ontgrendelen)'
                : 'Knoppen vergrendelen tegen water',
            icon: Icon(
              _wetScreenLocked ? Icons.lock : Icons.lock_open,
              color: _wetScreenLocked ? _amberAccent : textSecondary,
              size: 19,
            ),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            onPressed: _wetScreenLocked
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    setState(() => _wetScreenLocked = true);
                  },
          ),
          // Orientation Lock Toggle (disabled while wet-screen locked)
          IconButton(
            tooltip: _orientationLocked ? 'Schermrotatie ontgrendelen' : 'Schermrotatie vergrendelen',
            icon: Icon(
              _orientationLocked ? Icons.screen_lock_rotation : Icons.screen_rotation,
              color: _orientationLocked ? _greenAccent : textSecondary,
              size: 19,
            ),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            onPressed: _wetScreenLocked ? null : () => _toggleOrientationLock(orientation, provider),
          ),
          // Daylight High Contrast Toggle (disabled while wet-screen locked)
          IconButton(
            tooltip: _daylightMode ? 'Nachtmodus' : 'Zonlichtmodus (hoog contrast)',
            icon: Icon(
              _daylightMode ? Icons.dark_mode : Icons.wb_sunny,
              color: _daylightMode ? const Color(0xFF0A1628) : const Color(0xFFFBBF24),
              size: 19,
            ),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            onPressed: _wetScreenLocked ? null : _toggleDaylightMode,
          ),
        ],
      ),
    );
  }

  Widget _buildWsChip(LiveRaceProvider provider) {
    if (provider.isCrewSyncStale && provider.wsConnectionState == WsConnectionState.connected) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        decoration: BoxDecoration(
          color: _amberAccent.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _amberAccent),
        ),
        child: Text(
          'OUD',
          style: TextStyle(color: _amberAccent, fontSize: 10, fontWeight: FontWeight.w800),
        ),
      );
    }
    final (Color color, String label) = switch (provider.wsConnectionState) {
      WsConnectionState.connected => (_greenAccent, 'SYNC'),
      WsConnectionState.simulated => (_amberAccent, 'SIM'),
      WsConnectionState.connecting || WsConnectionState.reconnecting =>
        (_amberAccent, 'SYNC...'),
      WsConnectionState.disconnected => (_mutedAccent, 'OFF'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: _daylightMode ? Colors.white : color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _daylightMode ? color : color.withValues(alpha: 0.7)),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _buildLandscapeContent({
    required LiveRaceProvider provider,
    required String spm,
    required String speedVal,
    required String pitch,
    required String roll,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Row(
        children: [
          // Left 54%: Massive SPM + Bold Full-Card Timing Cue
          Expanded(
            flex: 54,
            child: Column(
              children: [
                Expanded(
                  flex: 3,
                  child: _buildHeroSpmCard(
                    provider: provider,
                    spm: spm,
                    cardBg: cardBg,
                    textSecondary: textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  flex: 2,
                  child: _buildStrokeSyncCard(
                    provider: provider,
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // Right 46%: Timer, Distance, Speed/Pace, Tilt/Mount, Controls
          Expanded(
            flex: 46,
            child: Column(
              children: [
                Expanded(
                  flex: 2,
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildCompactStatCard(
                          label: 'TIJD',
                          value: provider.formattedElapsedTime,
                          unit: '',
                          cardBg: cardBg,
                          cardBorder: cardBorder,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildCompactStatCard(
                          label: provider.raceState == RaceState.waiting ? 'TOT START' : 'TOT FINISH',
                          value: provider.distanceText,
                          unit: '',
                          cardBg: cardBg,
                          cardBorder: cardBorder,
                          textPrimary: provider.raceState == RaceState.waiting
                              ? _amberAccent
                              : _greenAccent,
                          textSecondary: textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  flex: 2,
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildCompactStatCard(
                          label: 'SNELHEID',
                          value: speedVal,
                          unit: 'km/u · ${provider.currentPacePer500mText}',
                          cardBg: cardBg,
                          cardBorder: cardBorder,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildMountOrTiltCard(
                          provider: provider,
                          pitch: pitch,
                          roll: roll,
                          cardBg: cardBg,
                          cardBorder: cardBorder,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _buildRowerActionBar(context, provider),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortraitContent({
    required LiveRaceProvider provider,
    required String spm,
    required String speedVal,
    required String pitch,
    required String roll,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final stripAccent = provider.raceState == RaceState.racing ? _greenAccent : _amberAccent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Column(
        children: [
          // Top Strip: Elapsed Time + Distance to Bridge + Progress
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: stripAccent, width: 1.8),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.timer, color: textSecondary, size: 16),
                        const SizedBox(width: 6),
                        Text(
                          provider.formattedElapsedTime,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '${provider.targetLabel}: ${provider.distanceText}',
                      style: TextStyle(
                        color: stripAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: provider.progressPercent,
                    minHeight: 6,
                    backgroundColor:
                        _daylightMode ? const Color(0xFFCBD5E1) : const Color(0xFF252B36),
                    valueColor: AlwaysStoppedAnimation(stripAccent),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // HERO: Massive SPM
          Expanded(
            flex: 4,
            child: _buildHeroSpmCard(
              provider: provider,
              spm: spm,
              cardBg: cardBg,
              textSecondary: textSecondary,
            ),
          ),
          const SizedBox(height: 10),

          // BOLD FULL-CARD TIMING CUE (2-3x larger for mid-stroke peripheral glance!)
          Expanded(
            flex: 3,
            child: _buildStrokeSyncCard(
              provider: provider,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
            ),
          ),
          const SizedBox(height: 10),

          // SPEED & RIEM KANTELING / MONTAGE ROW
          Expanded(
            flex: 2,
            child: Row(
              children: [
                Expanded(
                  child: _buildCompactStatCard(
                    label: 'SNELHEID',
                    value: speedVal,
                    unit: 'km/u · ${provider.currentPacePer500mText}',
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildMountOrTiltCard(
                    provider: provider,
                    pitch: pitch,
                    roll: roll,
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // WET-SCREEN PROTECTED CONTROLS
          _buildRowerActionBar(context, provider),
        ],
      ),
    );
  }

  Widget _buildMountOrTiltCard({
    required LiveRaceProvider provider,
    required String pitch,
    required String roll,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    // Only show oar tilt angles when mounted on the oar; never mislabel gravity tilt as "INPIK HOEK".
    if (provider.isOarMount) {
      return _buildCompactStatCard(
        label: 'RIEM KANTELING',
        value: '$pitch° / $roll°',
        unit: 'helling · blad',
        cardBg: cardBg,
        cardBorder: cardBorder,
        textPrimary: textPrimary,
        textSecondary: textSecondary,
      );
    }
    return _buildCompactStatCard(
      label: 'MONTAGE',
      value: 'BOOT',
      unit: 'slagtempo via boot-IMU',
      cardBg: cardBg,
      cardBorder: cardBorder,
      textPrimary: textPrimary,
      textSecondary: textSecondary,
    );
  }

  Widget _buildHeroSpmCard({
    required LiveRaceProvider provider,
    required String spm,
    required Color cardBg,
    required Color textSecondary,
  }) {
    final targetSpm = provider.strokeTargetSpm;
    final borderColor = provider.raceState == RaceState.racing ? _greenAccent : _amberAccent;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: borderColor, width: 3.5),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'SLAGTEMPO (SPM)',
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.0,
                ),
              ),
              if (!provider.isStroke && targetSpm != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _daylightMode ? Colors.white : _blueAccent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: _daylightMode ? Border.all(color: _blueAccent, width: 1.4) : null,
                  ),
                  child: Text(
                    '${provider.referenceRateLabel}: ${targetSpm.toStringAsFixed(0)}',
                    style: TextStyle(
                      color: _blueAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  spm,
                  style: TextStyle(
                    color: _daylightMode ? const Color(0xFF0A1628) : _greenAccent,
                    fontSize: 190,
                    fontWeight: FontWeight.w900,
                    height: 1.0,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStrokeSyncCard({
    required LiveRaceProvider provider,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    // 1. Stale sync warning overrides everything (never display expired green IN SYNC!)
    if (provider.isCrewSyncStale && !provider.isSoloMode) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: _daylightMode ? Colors.white : _amberAccent.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _amberAccent, width: 2.5),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.wifi_off, color: _amberAccent, size: 28),
                const SizedBox(width: 8),
                Text(
                  'SYNC KWIJT',
                  style: TextStyle(
                    color: _amberAccent,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Geen verse ploegdata (> 4s) · eigen SPM blijft actief',
              style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    // 2. Stroke seat sees Crew Sync % + active seat indicators
    if (provider.isStroke) {
      final score = provider.crewSyncScore;
      final seats = provider.currentTeamData?.seatPrecisions ?? [];
      final scoreColor = score == null
          ? textSecondary
          : (score >= 85 ? _greenAccent : (score >= 70 ? _amberAccent : _redAccent));
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: score != null ? scoreColor : cardBorder, width: 2.5),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  provider.isOarMount ? 'TEAM SYNC OP JOUW SLAG' : 'TEAM SYNC (PLOEG GEM.)',
                  style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.bold),
                ),
                Text(
                  score != null ? '$score%' : '--',
                  style: TextStyle(color: scoreColor, fontSize: 26, fontWeight: FontWeight.w900),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (seats.isEmpty)
              Text(
                'Wachten op teamgenoten...',
                style: TextStyle(color: textSecondary, fontSize: 13),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 4,
                alignment: WrapAlignment.center,
                children: seats.map((s) {
                  final off = s.offsetMs;
                  final c = s.role == 'stroke'
                      ? _blueAccent
                      : (off == null
                          ? _mutedAccent
                          : (off.abs() <= 80
                              ? _greenAccent
                              : (off.abs() <= 160 ? _amberAccent : _redAccent)));
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: c.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: c),
                    ),
                    child: Text(
                      'B${s.seat}',
                      style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 12),
                    ),
                  );
                }).toList(),
              ),
          ],
        ),
      );
    }

    // 3. Hull-mounted rower: be physically honest — hide fake individual catch delta!
    if (!provider.isOarMount) {
      final targetSpm = provider.strokeTargetSpm;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: cardBorder, width: 2),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              targetSpm != null
                  ? '${provider.referenceRateLabel}: ${targetSpm.toStringAsFixed(0)} s/m'
                  : 'BOOTMONTAGE ACTIEF',
              style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              'Plaats telefoon op de riem voor individuele inpik-timing',
              style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    // 4. Oar-mounted rower: check combined NTP clock uncertainty (own + Slag) before claiming ±80ms sync
    if (!provider.isSoloMode && !provider.isCatchSyncReliable) {
      final unc = provider.clockUncertaintyMs;
      final refUnc = provider.referenceClockUncertaintyMs;
      final bool isRefBad = refUnc != null && refUnc > 50.0;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _amberAccent, width: 2),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              unc == null ? 'KLOK SYNCHRONISEREN...' : '4G VERTRAGING TE HOOG',
              style: TextStyle(color: _amberAccent, fontSize: 20, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              unc == null
                  ? 'Wachten op server-klok meting voor exacte inpik-delta'
                  : (isRefBad
                      ? 'Slag-klok onzeker (±${refUnc.round()}ms) · eigen SPM blijft actief'
                      : 'Netwerkonzekerheid ±${(unc + (refUnc ?? 0)).round()}ms (max 80ms)'),
              style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    // 5. Oar-mounted & clock-calibrated: GIANT full-card color-coded timing cue!
    final myPrecision = provider.mySeatPrecision;
    final double? offsetMs = myPrecision?.offsetMs;
    final Color statusColor;
    final String statusText;
    final IconData? leadingIcon;
    final IconData? trailingIcon;
    final double normalizedPos; // -1.0 (-250ms early) .. 0.0 (sync) .. +1.0 (+250ms late)

    if (offsetMs == null) {
      statusColor = textSecondary;
      statusText = provider.isSoloMode
          ? 'SOLO TRAINING'
          : (!provider.hasReceivedCrewData ? 'WACHT OP PLOEG' : 'WACHT OP INPIK');
      leadingIcon = null;
      trailingIcon = null;
      normalizedPos = 0.0;
    } else if (offsetMs.abs() <= 80) {
      statusColor = _greenAccent;
      statusText = 'IN SYNC';
      leadingIcon = Icons.check_circle;
      trailingIcon = null;
      normalizedPos = (offsetMs / 250.0).clamp(-1.0, 1.0);
    } else if (offsetMs < 0) {
      statusColor = offsetMs.abs() <= 160 ? _amberAccent : _redAccent;
      statusText = '${(offsetMs.abs() / 1000).toStringAsFixed(2)}s VROEG';
      leadingIcon = Icons.arrow_back_rounded;
      trailingIcon = null;
      normalizedPos = (offsetMs / 250.0).clamp(-1.0, 1.0);
    } else {
      statusColor = offsetMs.abs() <= 160 ? _amberAccent : _redAccent;
      statusText = '${(offsetMs / 1000).toStringAsFixed(2)}s LAAT';
      leadingIcon = null;
      trailingIcon = Icons.arrow_forward_rounded;
      normalizedPos = (offsetMs / 250.0).clamp(-1.0, 1.0);
    }

    final tintedBg = _daylightMode
        ? Colors.white
        : (offsetMs != null ? statusColor.withValues(alpha: 0.22) : cardBg);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: tintedBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: offsetMs != null ? statusColor : cardBorder, width: 3),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (provider.currentTeamData?.referenceSource == 'median' && offsetMs != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                'REFERENTIE: PLOEG-GEMIDDELDE',
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (leadingIcon != null) ...[
                      Icon(leadingIcon, color: statusColor, size: 40),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      statusText,
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 44,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                    if (trailingIcon != null) ...[
                      const SizedBox(width: 8),
                      Icon(trailingIcon, color: statusColor, size: 40),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final markerX = ((w - 20) * ((normalizedPos + 1.0) / 2.0)).clamp(0.0, w - 20);
              // Exact ±80ms zone inside ±250ms range -> 160/500 = 0.32 of track width!
              final greenZoneWidth = w * (160.0 / 500.0);
              return SizedBox(
                height: 20,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 8,
                      width: w,
                      decoration: BoxDecoration(
                        color: _daylightMode ? const Color(0xFFCBD5E1) : const Color(0xFF252B36),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    Container(
                      height: 12,
                      width: greenZoneWidth,
                      decoration: BoxDecoration(
                        color: _greenAccent.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    if (offsetMs != null)
                      Positioned(
                        left: markerX,
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2.5),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCompactStatCard({
    required String label,
    required String value,
    required String unit,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cardBorder, width: 1.5),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.bold),
            overflow: TextOverflow.ellipsis,
          ),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 36,
                    fontWeight: FontWeight.w900,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
          if (unit.isNotEmpty)
            Text(
              unit,
              style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }

  Widget _buildRowerActionBar(BuildContext context, LiveRaceProvider provider) {
    // Wet-screen protection: hold for 1s to unlock when locked!
    if (_wetScreenLocked) {
      return GestureDetector(
        onLongPress: () {
          HapticFeedback.heavyImpact();
          setState(() => _wetScreenLocked = false);
        },
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          decoration: BoxDecoration(
            color: _daylightMode ? Colors.white : _amberAccent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _amberAccent, width: 1.8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock, color: _amberAccent, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'VERGRENDELD · Houd ingedrukt om te ontgrendelen',
                  style: TextStyle(
                    color: _amberAccent,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final isWaiting = provider.raceState == RaceState.waiting;
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: ElevatedButton.icon(
            // Disabled during active race to prevent accidental mid-stroke miscalibration!
            // Long-press resets saved calibration & axis lock.
            onPressed: isWaiting ? () => _onCalibrate(provider) : null,
            onLongPress: isWaiting ? () => _onResetCalibration(provider) : null,
            icon: Icon(
              provider.isCalibrated ? Icons.check_circle_outline : Icons.center_focus_strong,
              color: Colors.white,
              size: 20,
            ),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'KALIBREER',
                style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              disabledBackgroundColor: const Color(0xFF334155),
              padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: ElevatedButton.icon(
            onPressed: () {
              HapticFeedback.mediumImpact();
              if (isWaiting) {
                provider.manualStartRace();
              } else {
                provider.captureManualFinishTimestamp();
                _confirmFinish(context, provider);
              }
            },
            icon: Icon(
              isWaiting ? Icons.play_arrow : Icons.sports_score,
              color: Colors.white,
              size: 20,
            ),
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                isWaiting ? 'START' : 'FINISH',
                style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF047857),
              padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: OutlinedButton.icon(
            onPressed: () => _confirmStop(context, provider),
            icon: Icon(Icons.stop, color: _redAccent, size: 20),
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'STOP',
                style: TextStyle(color: _redAccent, fontSize: 14, fontWeight: FontWeight.w800),
              ),
            ),
            style: OutlinedButton.styleFrom(
              backgroundColor: _daylightMode ? Colors.white : _redAccent.withValues(alpha: 0.14),
              side: BorderSide(color: _redAccent, width: 1.8),
              padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
      ],
    );
  }
}
