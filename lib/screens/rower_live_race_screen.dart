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

  const RowerLiveRaceScreen({super.key, required this.onStop});

  @override
  State<RowerLiveRaceScreen> createState() => _RowerLiveRaceScreenState();
}

class _RowerLiveRaceScreenState extends State<RowerLiveRaceScreen> {
  bool _daylightMode = false;
  bool _orientationLocked = false;
  String? _calibrationFeedback;
  bool _calibrationSuccess = true;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = context.read<UserPreferencesService>();
      final saved = await prefs.load();
      if (!mounted) return;
      setState(() {
        _daylightMode = saved.highContrastDaylight;
        _orientationLocked = saved.orientationLocked;
      });
      if (saved.orientationLocked && saved.lockedOrientationAxis != null) {
        if (saved.lockedOrientationAxis == 'landscape') {
          await SystemChrome.setPreferredOrientations([
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);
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

  Future<void> _toggleOrientationLock(Orientation currentOrientation) async {
    final nextLocked = !_orientationLocked;
    final axis = currentOrientation == Orientation.landscape ? 'landscape' : 'portrait';
    setState(() => _orientationLocked = nextLocked);
    try {
      context.read<UserPreferencesService>().saveOrientationLocked(nextLocked, axis: axis);
    } catch (_) {}

    if (nextLocked) {
      if (currentOrientation == Orientation.landscape) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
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
    HapticFeedback.mediumImpact();
    final ok = provider.calibrate();
    setState(() {
      _calibrationSuccess = ok;
      _calibrationFeedback =
          ok ? 'Riemhoek gecentreerd ✓' : 'Wacht op sensordata — beweeg telefoon kort';
    });
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _calibrationFeedback = null);
      }
    });
  }

  void _confirmFinish(BuildContext context, LiveRaceProvider provider) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1E26),
        title: const Text('Run Finishen?', style: TextStyle(color: Colors.white)),
        content: Text(
          'Huidige tijd: ${provider.formattedElapsedTime}. Wil je de run nu afronden?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Doorroeien', style: TextStyle(color: Color(0xFFB8C2CC))),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              provider.manualFinishRace();
            },
            child: const Text('Ja, finish', style: TextStyle(color: Color(0xFF27AE60))),
          ),
        ],
      ),
    );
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
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuleren', style: TextStyle(color: Color(0xFFB8C2CC))),
          ),
          if (isRacing)
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                provider.manualFinishRace();
              },
              child: const Text('Finish & Opslaan', style: TextStyle(color: Color(0xFF27AE60))),
            ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.onStop();
            },
            child: const Text('Ja, stop', style: TextStyle(color: Color(0xFFD0021B))),
          ),
        ],
      ),
    );
  }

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

        final bgColor = _daylightMode ? const Color(0xFFF2F4F8) : Colors.black;
        final cardBg = _daylightMode ? Colors.white : const Color(0xFF161A20);
        final textPrimary = _daylightMode ? const Color(0xFF0A1628) : Colors.white;
        final textSecondary = _daylightMode ? const Color(0xFF4A5568) : const Color(0xFFB8C2CC);
        final cardBorder = _daylightMode ? const Color(0xFFCBD5E1) : const Color(0xFF3A4250);

        final spm = provider.displaySpm != null ? provider.displaySpm!.toStringAsFixed(0) : '--';
        final pitch = provider.currentMetrics?.pitch?.toStringAsFixed(0) ?? '--';
        final roll = provider.currentMetrics?.roll?.toStringAsFixed(0) ?? '--';
        final speedVal = provider.currentSpeedKmh > 0.1
            ? provider.currentSpeedKmh.toStringAsFixed(1)
            : '--';

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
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

                      // Inline GPX Simulation Controls (collapsed by default so zero overlap)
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
                          color: (_calibrationSuccess
                                  ? const Color(0xFF27AE60)
                                  : const Color(0xFFF2994A))
                              .withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _calibrationSuccess
                                ? const Color(0xFF27AE60)
                                : const Color(0xFFF2994A),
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
    final stateColor = isRacing ? const Color(0xFF27AE60) : const Color(0xFFF2994A);
    final sideColor =
        provider.side == 'port' ? const Color(0xFFD0021B) : const Color(0xFF27AE60);
    final sideLabel = provider.side == 'port' ? 'BB' : 'SB';
    final seatBadge = provider.isStroke
        ? 'SLAG · B${provider.seatNumber ?? 8} $sideLabel'
        : 'BANK ${provider.seatNumber ?? '-'} · $sideLabel';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          // Seat & Side Badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: sideColor.withValues(alpha: 0.18),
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
                const SizedBox(width: 6),
                Text(
                  seatBadge,
                  style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          // Race State Pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: stateColor.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: stateColor),
            ),
            child: Text(
              isRacing ? 'RACE' : 'WACHTEN',
              style: TextStyle(color: stateColor, fontSize: 11, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 6),
          // WS Sync Status Dot
          if (!provider.isSoloMode) _buildWsChip(provider),
          const Spacer(),
          // Orientation Lock Toggle
          IconButton(
            tooltip: _orientationLocked ? 'Schermrotatie ontgrendelen' : 'Schermrotatie vergrendelen',
            icon: Icon(
              _orientationLocked ? Icons.screen_lock_rotation : Icons.screen_rotation,
              color: _orientationLocked ? const Color(0xFF27AE60) : textSecondary,
              size: 20,
            ),
            visualDensity: VisualDensity.compact,
            onPressed: () => _toggleOrientationLock(orientation),
          ),
          // Daylight High Contrast Toggle
          IconButton(
            tooltip: _daylightMode ? 'Nachtmodus' : 'Zonlichtmodus (hoog contrast)',
            icon: Icon(
              _daylightMode ? Icons.dark_mode : Icons.wb_sunny,
              color: _daylightMode ? const Color(0xFF021C4B) : const Color(0xFFF2C94C),
              size: 20,
            ),
            visualDensity: VisualDensity.compact,
            onPressed: _toggleDaylightMode,
          ),
        ],
      ),
    );
  }

  Widget _buildWsChip(LiveRaceProvider provider) {
    final (Color color, String label) = switch (provider.wsConnectionState) {
      WsConnectionState.connected => (const Color(0xFF27AE60), 'SYNC'),
      WsConnectionState.simulated => (const Color(0xFFF2994A), 'SIM'),
      WsConnectionState.connecting || WsConnectionState.reconnecting =>
        (const Color(0xFFF2C94C), '...'),
      WsConnectionState.disconnected => (const Color(0xFF717C96), 'OFF'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold),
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
          // Left 54%: Massive SPM + Live Stroke Sync Bar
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
          // Right 46%: Timer, Distance/Progress, Speed/Pace, Oar Angles, Controls
          Expanded(
            flex: 46,
            child: Column(
              children: [
                // Timer + Distance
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
                              ? const Color(0xFFF2994A)
                              : const Color(0xFF27AE60),
                          textSecondary: textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                // Speed/Pace + Oar Catch/Roll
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
                        child: _buildCompactStatCard(
                          label: 'RIEMHOEK',
                          value: '$pitch° / $roll°',
                          unit: 'inpik · blad',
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
                // Action Buttons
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
              border: Border.all(
                color: provider.raceState == RaceState.racing
                    ? const Color(0xFF27AE60)
                    : const Color(0xFFF2994A),
                width: 1.5,
              ),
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
                        color: provider.raceState == RaceState.racing
                            ? const Color(0xFF27AE60)
                            : const Color(0xFFF2994A),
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
                        _daylightMode ? const Color(0xFFD9DADB) : const Color(0xFF252B36),
                    valueColor: AlwaysStoppedAnimation(
                      provider.raceState == RaceState.racing
                          ? const Color(0xFF27AE60)
                          : const Color(0xFFF2994A),
                    ),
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

          // LIVE SYNC GAUGE (vs Slag, or Crew Sync for Slag)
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
          const SizedBox(height: 10),

          // SPEED & RIEMHOEK ROW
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
                  child: _buildCompactStatCard(
                    label: 'INPIK HOEK',
                    value: '$pitch°',
                    unit: 'blad $roll°',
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

          // PROTECTED CONTROLS
          _buildRowerActionBar(context, provider),
        ],
      ),
    );
  }

  Widget _buildHeroSpmCard({
    required LiveRaceProvider provider,
    required String spm,
    required Color cardBg,
    required Color textSecondary,
  }) {
    final targetSpm = provider.strokeTargetSpm;
    final borderColor = provider.raceState == RaceState.racing
        ? const Color(0xFF27AE60)
        : const Color(0xFFF2994A);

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
                    color: (_daylightMode ? const Color(0xFF1D4ED8) : const Color(0xFF60A5FA))
                        .withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'SLAG: ${targetSpm.toStringAsFixed(0)}',
                    style: TextStyle(
                      color: _daylightMode ? const Color(0xFF1D4ED8) : const Color(0xFF60A5FA),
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
                    color: _daylightMode ? const Color(0xFF021C4B) : const Color(0xFF27AE60),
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
    // Stroke seat sees Crew Sync % + active seat indicators
    if (provider.isStroke) {
      final score = provider.crewSyncScore;
      final seats = provider.currentTeamData?.seatPrecisions ?? [];
      final scoreColor = score == null
          ? textSecondary
          : (score >= 85
              ? const Color(0xFF27AE60)
              : (score >= 70 ? const Color(0xFFF2994A) : const Color(0xFFD0021B)));
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: score != null ? scoreColor : cardBorder, width: 2),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'TEAM SYNC OP JOUW SLAG',
                  style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.bold),
                ),
                Text(
                  score != null ? '$score%' : '--',
                  style: TextStyle(color: scoreColor, fontSize: 22, fontWeight: FontWeight.w900),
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
                  final absMs = s.offsetMs.abs();
                  final c = s.role == 'stroke'
                      ? const Color(0xFF2F80ED)
                      : (absMs <= 80
                          ? const Color(0xFF27AE60)
                          : (absMs <= 160 ? const Color(0xFFF2994A) : const Color(0xFFD0021B)));
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: c.withValues(alpha: 0.2),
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

    // Non-stroke rower sees bold directional Sync Bar vs Slag
    final myPrecision = provider.mySeatPrecision;
    final double? offsetMs = myPrecision?.offsetMs;
    final Color statusColor;
    final String statusText;
    final IconData? leadingIcon;
    final IconData? trailingIcon;
    final double normalizedPos; // -1.0 (very early) .. 0.0 (sync) .. +1.0 (very late)

    if (offsetMs == null) {
      statusColor = textSecondary;
      statusText = provider.isSoloMode ? 'SOLO TRAINING' : 'WACHT OP SLAG SYNC';
      leadingIcon = null;
      trailingIcon = null;
      normalizedPos = 0.0;
    } else if (offsetMs.abs() <= 80) {
      statusColor = const Color(0xFF27AE60);
      statusText = 'IN SYNC';
      leadingIcon = Icons.check_circle;
      trailingIcon = null;
      normalizedPos = (offsetMs / 250.0).clamp(-1.0, 1.0);
    } else if (offsetMs < 0) {
      statusColor = offsetMs.abs() <= 160 ? const Color(0xFFF2994A) : const Color(0xFFD0021B);
      statusText = '${(offsetMs.abs() / 1000).toStringAsFixed(2)}s TE VROEG';
      leadingIcon = Icons.arrow_back_rounded;
      trailingIcon = null;
      normalizedPos = (offsetMs / 250.0).clamp(-1.0, 1.0);
    } else {
      statusColor = offsetMs.abs() <= 160 ? const Color(0xFFF2994A) : const Color(0xFFD0021B);
      statusText = '${(offsetMs / 1000).toStringAsFixed(2)}s TE LAAT';
      leadingIcon = null;
      trailingIcon = Icons.arrow_forward_rounded;
      normalizedPos = (offsetMs / 250.0).clamp(-1.0, 1.0);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: offsetMs != null ? statusColor : cardBorder, width: 2.5),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leadingIcon != null) ...[
                  Icon(leadingIcon, color: statusColor, size: 26),
                  const SizedBox(width: 6),
                ],
                Text(
                  statusText,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                ),
                if (trailingIcon != null) ...[
                  const SizedBox(width: 6),
                  Icon(trailingIcon, color: statusColor, size: 26),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final markerX = ((w - 18) * ((normalizedPos + 1.0) / 2.0)).clamp(0.0, w - 18);
              return SizedBox(
                height: 18,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 8,
                      width: w,
                      decoration: BoxDecoration(
                        color: _daylightMode ? const Color(0xFFD9DADB) : const Color(0xFF252B36),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    // Center green sync zone
                    Container(
                      height: 10,
                      width: w * 0.28,
                      decoration: BoxDecoration(
                        color: const Color(0xFF27AE60).withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    if (offsetMs != null)
                      Positioned(
                        left: markerX,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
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
    final isWaiting = provider.raceState == RaceState.waiting;
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: ElevatedButton.icon(
            onPressed: () => _onCalibrate(provider),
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
              backgroundColor: const Color(0xFF021C4B),
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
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
              backgroundColor: const Color(0xFF27AE60),
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: ElevatedButton.icon(
            onPressed: () => _confirmStop(context, provider),
            icon: const Icon(Icons.stop, color: Colors.white, size: 20),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'STOP',
                style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD0021B),
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
      ],
    );
  }
}
