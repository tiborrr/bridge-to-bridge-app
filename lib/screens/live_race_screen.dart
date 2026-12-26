import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../models/user_models.dart';
import '../providers/live_race_provider.dart';
import '../services/location_service.dart';
import '../services/user_preferences_service.dart';
import '../services/websocket_service.dart';
import '../widgets/gpx_simulation_controls.dart';
import '../widgets/live_race_map.dart';
import '../widgets/race_summary_overlay.dart';

class LiveRaceScreen extends StatefulWidget {
  final VoidCallback onStop;
  final bool? initialDaylightMode;

  const LiveRaceScreen({
    super.key,
    required this.onStop,
    this.initialDaylightMode,
  });

  @override
  State<LiveRaceScreen> createState() => _LiveRaceScreenState();
}

class _LiveRaceScreenState extends State<LiveRaceScreen> {
  int _selectedView = 0; // 0: Metrics dashboard, 1: Live map
  late bool _daylightMode;

  @override
  void initState() {
    super.initState();
    _daylightMode = widget.initialDaylightMode ?? false;
    if (widget.initialDaylightMode == null) {
      _loadPrefs();
    }
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = context.read<UserPreferencesService>();
      final saved = await prefs.load();
      if (mounted) {
        setState(() => _daylightMode = saved.highContrastDaylight);
      }
    } catch (_) {}
  }

  void _toggleDaylightMode() {
    setState(() => _daylightMode = !_daylightMode);
    try {
      context.read<UserPreferencesService>().saveDaylightMode(_daylightMode);
    } catch (_) {}
  }

  // WCAG AAA contrast-verified palette (>= 7:1 on white in daylight, >= 7:1 on dark)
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
        final cardBorder = _daylightMode ? const Color(0xFF94A3B8) : const Color(0xFF3A4250);

        final speedVal = (!provider.isGpsStale && provider.currentSpeedKmh > 0.1)
            ? provider.currentSpeedKmh.toStringAsFixed(1)
            : '--';
        final paceVal = provider.currentPacePer500mText;
        final spmVal = provider.displaySpm != null ? provider.displaySpm!.toStringAsFixed(0) : '--';
        final leadLag = provider.liveLeadLagSeconds;

        final boatPos = provider.currentPosition != null
            ? LatLng(provider.currentPosition!.latitude, provider.currentPosition!.longitude)
            : (provider.traveledPath.isNotEmpty ? provider.traveledPath.last : null);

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
              child: Column(
                children: [
                  // TOP BAR: State, GPS/Crew pills, Daylight & View Toggle
                  _buildTopBar(
                    provider: provider,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),

                  // Crash Recovery Banner
                  if (provider.recoverableRaceSnapshot != null)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: _amberAccent.withValues(alpha: 0.16),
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

                  // Inline GPX Simulation Controls (collapsed by default)
                  if (provider.isSimulationMode)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                      child: GpxSimulationControls(
                        margin: EdgeInsets.zero,
                        initiallyCollapsed: true,
                      ),
                    ),

                  // GPS Error or Stale Warning Banner
                  if (provider.gpsErrorMessage != null || provider.isGpsStale)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: (provider.gpsErrorMessage != null ? _redAccent : _amberAccent)
                            .withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: provider.gpsErrorMessage != null ? _redAccent : _amberAccent,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.gps_off,
                            color: provider.gpsErrorMessage != null ? _redAccent : _amberAccent,
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              provider.gpsErrorMessage ??
                                  'GPS-signaal verouderd (> 5s geen fix) — snelheid gepauzeerd',
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // MAIN VIEW: Metrics Dashboard OR Live River Map
                  Expanded(
                    child: _selectedView == 0
                        ? OrientationBuilder(
                            builder: (context, orientation) {
                              return _buildMetricsBody(
                                provider: provider,
                                isLandscape: orientation == Orientation.landscape,
                                cardBg: cardBg,
                                cardBorder: cardBorder,
                                textPrimary: textPrimary,
                                textSecondary: textSecondary,
                                speedVal: speedVal,
                                paceVal: paceVal,
                                spmVal: spmVal,
                                leadLag: leadLag,
                              );
                            },
                          )
                        : LiveRaceMap(
                            trajectory: provider.selectedTrajectory,
                            boatPosition: boatPos,
                            boatHeading: provider.currentHeading,
                            boatSpeedKmh: provider.currentSpeedKmh,
                            traveledPath: provider.traveledPath,
                            topOverlay: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0B1120).withValues(alpha: 0.94),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: const Color(0xFF475569), width: 1.5),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceAround,
                                children: [
                                  _buildHudMetric('TIJD', provider.formattedElapsedTime, Colors.white),
                                  _buildHudMetric('KM/U', speedVal, const Color(0xFF34D399)),
                                  _buildHudMetric('SPM', spmVal, Colors.white),
                                  _buildHudMetric(
                                    'DOEL',
                                    leadLag == null
                                        ? '--'
                                        : (leadLag == 0
                                            ? '0s'
                                            : (leadLag < 0
                                                ? '-${leadLag.abs()}s'
                                                : '+${leadLag}s')),
                                    leadLag == null
                                        ? const Color(0xFFCBD5E1)
                                        : (leadLag <= 0
                                            ? const Color(0xFF34D399)
                                            : const Color(0xFFF87171)),
                                  ),
                                  _buildHudMetric(
                                    'AFSTAND',
                                    provider.distanceText,
                                    const Color(0xFFFBBF24),
                                  ),
                                ],
                              ),
                            ),
                            bottomOverlay: Container(
                              color: bgColor.withValues(alpha: 0.94),
                              padding: const EdgeInsets.only(top: 4),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildProgressBar(provider, textSecondary),
                                  _buildActionButtons(context, provider),
                                ],
                              ),
                            ),
                          ),
                  ),

                  if (_selectedView == 0) ...[
                    _buildProgressBar(provider, textSecondary),
                    _buildActionButtons(context, provider),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar({
    required LiveRaceProvider provider,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final isRacing = provider.raceState == RaceState.racing;
    final stateColor = isRacing ? _greenAccent : _amberAccent;
    final stateText = provider.isCoachOnly
        ? 'COACH'
        : (isRacing ? 'RACE' : 'WACHT');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          // Left status pills wrapped in horizontal scroll so long labels (WACHT + GEEN GPS + Crew 12)
          // never overflow on narrow 360-390px phones.
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    decoration: BoxDecoration(
                      color: _daylightMode ? Colors.white : stateColor.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: stateColor, width: 1.5),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          provider.isCoachOnly
                              ? Icons.visibility
                              : (isRacing ? Icons.directions_boat : Icons.hourglass_top),
                          color: stateColor,
                          size: 12,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          stateText,
                          style: TextStyle(color: stateColor, fontSize: 10, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  _buildGpsPill(provider),
                  if (!provider.isSoloMode) ...[
                    const SizedBox(width: 4),
                    _buildCrewPill(provider),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          // Daylight toggle (40px touch area)
          IconButton(
            tooltip: _daylightMode ? 'Nachtmodus' : 'Zonlichtmodus (hoog contrast)',
            icon: Icon(
              _daylightMode ? Icons.dark_mode : Icons.wb_sunny,
              color: _daylightMode ? const Color(0xFF0A1628) : const Color(0xFFFBBF24),
              size: 21,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            visualDensity: VisualDensity.compact,
            onPressed: _toggleDaylightMode,
          ),
          const SizedBox(width: 4),
          // Compact View Switcher (METRICS / KAART) — >= 38px height for wet hands
          Container(
            decoration: BoxDecoration(
              color: _daylightMode ? Colors.white : const Color(0xFF1E222A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _daylightMode ? const Color(0xFF64748B) : const Color(0xFF475569),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _viewSwitchTab(label: 'METRICS', index: 0),
                _viewSwitchTab(label: 'KAART', index: 1),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _viewSwitchTab({required String label, required int index}) {
    final selected = _selectedView == index;
    return InkWell(
      onTap: () => setState(() => _selectedView = index),
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? _greenAccent : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: selected
                ? (_daylightMode ? Colors.white : const Color(0xFF052E16))
                : (_daylightMode ? const Color(0xFF0A1628) : Colors.white),
          ),
        ),
      ),
    );
  }

  Widget _buildGpsPill(LiveRaceProvider provider) {
    if (provider.isGpsStale) {
      return _statusChip(_amberAccent, 'GPS OUD', Icons.satellite_alt);
    }
    final (Color color, String label) = switch (provider.gpsStatus) {
      GpsStatus.simulated => (_amberAccent, 'SIM'),
      GpsStatus.locked => (
          _greenAccent,
          provider.gpsAccuracyMeters != null
              ? 'GPS ±${provider.gpsAccuracyMeters!.round()}m'
              : 'GPS'
        ),
      GpsStatus.acquiring => (_amberAccent, 'GPS...'),
      GpsStatus.disabled ||
      GpsStatus.permissionDenied ||
      GpsStatus.permissionDeniedForever =>
        (_redAccent, 'GEEN GPS'),
      GpsStatus.unknown => (_mutedAccent, 'GPS'),
    };
    return _statusChip(color, label, Icons.satellite_alt);
  }

  Widget _buildCrewPill(LiveRaceProvider provider) {
    if (provider.isCrewSyncStale && provider.wsConnectionState == WsConnectionState.connected) {
      return _statusChip(_amberAccent, 'Sync oud', Icons.groups);
    }
    final active = provider.isCrewSyncStale ? 0 : (provider.currentTeamData?.activeRowers ?? 0);
    final (Color color, String label) = switch (provider.wsConnectionState) {
      WsConnectionState.connected => (_greenAccent, 'Crew $active'),
      WsConnectionState.simulated => (_amberAccent, 'Crew $active'),
      WsConnectionState.connecting || WsConnectionState.reconnecting =>
        (_amberAccent, 'Sync...'),
      WsConnectionState.disconnected => (_mutedAccent, 'Offline'),
    };
    return _statusChip(color, label, Icons.groups);
  }

  Widget _statusChip(Color color, String label, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: _daylightMode ? Colors.white : color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _daylightMode ? color : color.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 11),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricsBody({
    required LiveRaceProvider provider,
    required bool isLandscape,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
    required String speedVal,
    required String paceVal,
    required String spmVal,
    required int? leadLag,
  }) {
    final stopwatchBanner = _buildStopwatchAndTargetStrip(
      provider: provider,
      cardBg: cardBg,
      cardBorder: cardBorder,
      textPrimary: textPrimary,
      textSecondary: textSecondary,
    );

    if (isLandscape) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            Expanded(
              flex: 6,
              child: Column(
                children: [
                  stopwatchBanner,
                  const SizedBox(height: 8),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(
                          child: _buildSpeedCard(
                            provider: provider,
                            speedVal: speedVal,
                            paceVal: paceVal,
                            cardBg: cardBg,
                            cardBorder: cardBorder,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildLeadLagCard(
                            provider: provider,
                            leadLag: leadLag,
                            cardBg: cardBg,
                            cardBorder: cardBorder,
                            textSecondary: textSecondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildSpmCard(
                            provider: provider,
                            spmVal: spmVal,
                            cardBg: cardBg,
                            cardBorder: cardBorder,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 4,
              child: _buildBoatSyncMatrixCard(
                provider: provider,
                cardBg: cardBg,
                cardBorder: cardBorder,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    // Portrait Layout
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        children: [
          stopwatchBanner,
          const SizedBox(height: 8),
          // ROW 1: SPEED/PACE & LEAD/LAG
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Expanded(
                  child: _buildSpeedCard(
                    provider: provider,
                    speedVal: speedVal,
                    paceVal: paceVal,
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildLeadLagCard(
                    provider: provider,
                    leadLag: leadLag,
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textSecondary: textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // ROW 2: VISUAL CREW SYNC MATRIX & STROKE RATE
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _buildBoatSyncMatrixCard(
                    provider: provider,
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _buildSpmCard(
                    provider: provider,
                    spmVal: spmVal,
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStopwatchAndTargetStrip({
    required LiveRaceProvider provider,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final isWaiting = provider.raceState == RaceState.waiting;
    final stripAccent = isWaiting ? _amberAccent : _greenAccent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: stripAccent, width: 2),
      ),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isWaiting ? 'RACETIJD (WACHT OP START)' : 'RACETIJD',
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                ),
              ),
              Text(
                provider.formattedElapsedTimeTenths,
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                  height: 1.05,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const Spacer(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                provider.targetLabel,
                style: TextStyle(
                  color: stripAccent,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
              Text(
                provider.distanceText,
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSpeedCard({
    required LiveRaceProvider provider,
    required String speedVal,
    required String paceVal,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final stale = provider.isGpsStale;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: stale ? _amberAccent : cardBorder, width: 2),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            stale ? 'SNELHEID (OUD)' : 'SNELHEID',
            style: TextStyle(
              color: stale ? _amberAccent : textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      speedVal,
                      style: TextStyle(
                        color: stale ? textSecondary : textPrimary,
                        fontSize: 82,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'km/u',
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _daylightMode ? Colors.white : _greenAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
              border: _daylightMode ? Border.all(color: _greenAccent, width: 1.4) : null,
            ),
            child: Text(
              '$paceVal /500m',
              style: TextStyle(
                color: _greenAccent,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeadLagCard({
    required LiveRaceProvider provider,
    required int? leadLag,
    required Color cardBg,
    required Color cardBorder,
    required Color textSecondary,
  }) {
    final bool hasValue = leadLag != null;
    final bool isOnPace = hasValue && leadLag == 0;
    final bool isAhead = hasValue && leadLag < 0;

    // Consistent stopwatch sign convention matching RaceSummaryOverlay:
    // Faster / Ahead -> "VOORSPRONG" + "-4 sec" (green); On pace -> "OP SCHEMA" + "0 sec";
    // Slower / Behind -> "ACHTERSTAND" + "+4 sec" (red).
    final String heading = !hasValue
        ? 'DOELTIJD'
        : (isOnPace ? 'OP SCHEMA' : (isAhead ? 'VOORSPRONG' : 'ACHTERSTAND'));
    final String value = !hasValue
        ? '--'
        : (isOnPace ? '0' : (isAhead ? '-${leadLag.abs()}' : '+$leadLag'));
    final Color accent = !hasValue
        ? cardBorder
        : (leadLag <= 0 ? _greenAccent : _redAccent);

    return InkWell(
      onTap: provider.cycleBenchmarkTarget,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: accent, width: hasValue ? 3 : 2),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              heading,
              style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.bold),
            ),
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        value,
                        style: TextStyle(
                          color: hasValue ? accent : textSecondary,
                          fontSize: 82,
                          fontWeight: FontWeight.w900,
                          height: 1.0,
                        ),
                      ),
                      if (hasValue) ...[
                        const SizedBox(width: 4),
                        Text(
                          'sec',
                          style: TextStyle(
                            color: textSecondary,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.swap_horiz, size: 14, color: textSecondary),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    provider.activeTargetLabel,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpmCard({
    required LiveRaceProvider provider,
    required String spmVal,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final activeRowers = provider.isCrewSyncStale ? 0 : (provider.currentTeamData?.activeRowers ?? 0);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cardBorder, width: 2),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'SLAGTEMPO',
            style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.bold),
          ),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      spmVal,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 72,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      's/m',
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (activeRowers > 0)
            Text(
              '${provider.referenceRateLabel} · $activeRowers actief',
              style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }

  /// Steer's forward-looking boat layout: BOEG (bow) at top, SLAG / STUUR at bottom.
  /// Looking forward from the stern, Bakboord (Port / Red) is LEFT and Stuurboord (Starboard / Green)
  /// is RIGHT. Honors each rower's actual reported `side` and supports up to 12 seats.
  Widget _buildBoatSyncMatrixCard({
    required LiveRaceProvider provider,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final stale = provider.isCrewSyncStale;
    final precisions = stale ? null : provider.currentTeamData?.seatPrecisions;
    final sync = provider.crewSyncScore;
    final conflicts = provider.seatConflicts;
    final syncColor = sync == null
        ? textSecondary
        : (sync >= 85 ? _greenAccent : (sync >= 70 ? _amberAccent : _redAccent));

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: stale ? _amberAccent : (conflicts.isNotEmpty ? _amberAccent : cardBorder),
          width: 2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'CREW SYNC',
                style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.bold),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: syncColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  stale ? 'KWIJT' : (sync != null ? '$sync%' : '--'),
                  style: TextStyle(
                    color: stale ? _amberAccent : syncColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          if (conflicts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                'Dubbele bank: ${conflicts.map((s) => "B$s").join(", ")}',
                style: TextStyle(color: _amberAccent, fontSize: 10, fontWeight: FontWeight.w800),
              ),
            ),
          const SizedBox(height: 5),
          if (stale && !provider.isSoloMode)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.wifi_off, color: _amberAccent, size: 26),
                    const SizedBox(height: 4),
                    Text(
                      'SYNC KWIJT',
                      style: TextStyle(
                        color: _amberAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'Geen verse crew-data (> 4s)',
                      style: TextStyle(color: textSecondary, fontSize: 11),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          else if (precisions == null || precisions.isEmpty)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.groups_outlined, color: textSecondary, size: 28),
                    const SizedBox(height: 6),
                    Text(
                      provider.isSoloMode
                          ? 'Solo training — geen crew verbonden'
                          : 'Wachten op roeiers...',
                      style: TextStyle(color: textSecondary, fontSize: 13),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: _buildPairedBoatGrid(
                precisions: precisions,
                boatCapacity: SloopBoatTypes.defaultSeatsFor(
                  provider.selectedTeam?.boatType ?? 'Stokvisvaarder',
                ),
                textPrimary: textPrimary,
                textSecondary: textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPairedBoatGrid({
    required List<SeatPrecision> precisions,
    required int boatCapacity,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final maxSeat = precisions.map((p) => p.seat).fold<int>(boatCapacity, (a, b) => a > b ? a : b);
    final rowCount = (maxSeat / 2).ceil().clamp(1, 6);

    // Map each reported rower into the row corresponding to their bank pair (bow=row 0 -> stern=last)
    // AND their actual chosen side (`port` -> left BB column, `starboard` -> right SB column).
    // If two rowers in the same bank pair accidentally pick the same side, place the second in
    // the open opposite slot so neither rower is hidden or overwritten!
    final portByRow = <int, SeatPrecision>{};
    final starboardByRow = <int, SeatPrecision>{};
    final usedSeats = <int>{for (final p in precisions) p.seat};
    for (final p in precisions) {
      final rowIdx = ((p.seat - 1) ~/ 2).clamp(0, rowCount - 1);
      final normalizedSide = (p.side ?? '').toLowerCase();
      final isPort = normalizedSide == 'port' ||
          normalizedSide == 'bakboord' ||
          (normalizedSide.isEmpty && p.seat.isEven);
      if (isPort) {
        if (!portByRow.containsKey(rowIdx)) {
          portByRow[rowIdx] = p;
        } else if (!starboardByRow.containsKey(rowIdx)) {
          starboardByRow[rowIdx] = p;
        }
      } else {
        if (!starboardByRow.containsKey(rowIdx)) {
          starboardByRow[rowIdx] = p;
        } else if (!portByRow.containsKey(rowIdx)) {
          portByRow[rowIdx] = p;
        }
      }
    }

    return Column(
      children: [
        // Bow-forward header: BB (Left) | BOEG | SB (Right)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(color: _redAccent, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'BB',
                      style: TextStyle(color: textSecondary, fontSize: 10, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_upward_rounded, size: 11, color: textSecondary),
                  const SizedBox(width: 2),
                  Text(
                    'BOEG',
                    style: TextStyle(color: textSecondary, fontSize: 9, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(color: _greenAccent, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'SB',
                      style: TextStyle(color: textSecondary, fontSize: 10, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Bow (row 0: B2/B1) down to Stern/Slag (last row: B8/B7, matching Steer's forward view!)
        ...List.generate(rowCount, (r) {
          final defaultPortSeat = (r + 1) * 2;
          final defaultStarboardSeat = defaultPortSeat - 1;
          final leftPrecision = portByRow[r];
          final rightPrecision = starboardByRow[r];
          final emptyLeftSeat =
              usedSeats.contains(defaultPortSeat) ? defaultStarboardSeat : defaultPortSeat;
          final emptyRightSeat =
              usedSeats.contains(defaultStarboardSeat) ? defaultPortSeat : defaultStarboardSeat;
          return Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: r < rowCount - 1 ? 4 : 0),
              child: Row(
                children: [
                  Expanded(
                    child: _seatCell(
                      seatNum: leftPrecision?.seat ?? emptyLeftSeat,
                      precision: leftPrecision,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _seatCell(
                      seatNum: rightPrecision?.seat ?? emptyRightSeat,
                      precision: rightPrecision,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _seatCell({
    required int seatNum,
    required SeatPrecision? precision,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    if (precision == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: _daylightMode ? Colors.white : textSecondary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _daylightMode ? const Color(0xFF94A3B8) : textSecondary.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'B$seatNum',
              style: TextStyle(
                color: textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              '--',
              style: TextStyle(color: textSecondary, fontSize: 11),
            ),
          ],
        ),
      );
    }

    final isStrokeSeat = precision.role == 'stroke';
    final double? offsetMs = precision.offsetMs;
    final Color statusColor;
    final String offsetLabel;
    if (isStrokeSeat) {
      statusColor = _blueAccent;
      offsetLabel = 'SLAG';
    } else if (offsetMs == null) {
      statusColor = _mutedAccent;
      offsetLabel = precision.spm != null && precision.spm! > 0
          ? '${precision.spm!.round()}'
          : '--';
    } else {
      final absMs = offsetMs.abs();
      statusColor = absMs <= 80 ? _greenAccent : (absMs <= 160 ? _amberAccent : _redAccent);
      offsetLabel = absMs <= 50
          ? 'OK'
          : (offsetMs < 0
              ? '-${(absMs / 1000).toStringAsFixed(2)}'
              : '+${(absMs / 1000).toStringAsFixed(2)}');
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: _daylightMode ? Colors.white : statusColor.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _daylightMode ? statusColor : statusColor.withValues(alpha: 0.7), width: _daylightMode ? 1.5 : 1.0),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'B$seatNum',
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800, fontSize: 12),
          ),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                offsetLabel,
                style: TextStyle(color: statusColor, fontWeight: FontWeight.w900, fontSize: 11),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHudMetric(String label, String value, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFFCBD5E1),
            fontSize: 11,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 17,
            fontWeight: FontWeight.w900,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _buildProgressBar(LiveRaceProvider provider, Color textSecondary) {
    final isWaiting = provider.raceState == RaceState.waiting;
    final barColor = isWaiting ? _amberAccent : _greenAccent;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final trackWidth = constraints.maxWidth;
          final pct = provider.progressPercent.clamp(0.0, 1.0);
          final iconLeft = ((trackWidth - 28) * pct).clamp(0.0, trackWidth - 28);
          return SizedBox(
            height: 28,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 8,
                  width: trackWidth,
                  decoration: BoxDecoration(
                    color: _daylightMode ? const Color(0xFFCBD5E1) : const Color(0xFF232832),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Container(
                  height: 8,
                  width: trackWidth * pct,
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Positioned(
                  left: iconLeft,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF021C4B),
                      border: Border.all(color: barColor, width: 2),
                    ),
                    child: const Icon(Icons.directions_boat, color: Colors.white, size: 14),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context, LiveRaceProvider provider) {
    if (provider.isCoachOnly) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: widget.onStop,
            icon: const Icon(Icons.close, color: Colors.white),
            label: const Text(
              'COACH-WEERGAVE SLUITEN',
              style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
          ),
        ),
      );
    }

    final isWaiting = provider.raceState == RaceState.waiting;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Row(
        children: [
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
              ),
              label: Text(
                isWaiting ? 'START NU' : 'FINISH NU',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              style: ElevatedButton.styleFrom(
                // High-contrast emerald/blue with crisp border so FINISH NU stands out clearly on black
                backgroundColor: isWaiting ? const Color(0xFF047857) : const Color(0xFF1D4ED8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: isWaiting ? const Color(0xFF34D399) : const Color(0xFF93C5FD),
                    width: 1.5,
                  ),
                ),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 1,
            child: OutlinedButton.icon(
              onPressed: () => _confirmStop(context, provider),
              icon: Icon(Icons.stop, color: _redAccent),
              label: Text(
                'STOP',
                style: TextStyle(
                  color: _redAccent,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: _daylightMode ? Colors.white : _redAccent.withValues(alpha: 0.14),
                side: BorderSide(color: _redAccent, width: 1.8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmFinish(BuildContext context, LiveRaceProvider provider) async {
    final frozenTime = provider.formattedElapsedTimeTenths;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1E26),
        title: const Text('Run Finishen?', style: TextStyle(color: Colors.white)),
        content: Text(
          'Vastgelegde tijd op klikmoment: $frozenTime.\nHandmatig finishen wordt opgeslagen als trainingstijd (telt niet voor PR/ranglijst).',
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
        title: Text(
          isRacing ? 'Race Pauzeren / Stoppen' : 'Sessie Stoppen',
          style: const TextStyle(color: Colors.white),
        ),
        content: Text(
          isRacing
              ? 'Kies "Valse start / Reset" om zonder opslaan terug naar WACHT te gaan (ook op roeiertelefoons), of "Afbreken" om het scherm te sluiten.'
              : 'Weet je zeker dat je dit stuurscherm wilt sluiten?',
          style: const TextStyle(color: Color(0xFFCBD5E1)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuleren', style: TextStyle(color: Color(0xFFCBD5E1))),
          ),
          if (isRacing && provider.isCanonicalRecorder)
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                provider.cancelFalseStart();
              },
              child: const Text(
                'Valse start / Reset',
                style: TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.bold),
              ),
            ),
          if (isRacing && provider.isCanonicalRecorder)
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
              if (isRacing && provider.isCanonicalRecorder) {
                provider.cancelFalseStart();
              }
              widget.onStop();
            },
            child: const Text(
              'Afbreken',
              style: TextStyle(color: Color(0xFFF87171), fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
