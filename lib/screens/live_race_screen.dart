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

  const LiveRaceScreen({super.key, required this.onStop});

  @override
  State<LiveRaceScreen> createState() => _LiveRaceScreenState();
}

class _LiveRaceScreenState extends State<LiveRaceScreen> {
  int _selectedView = 0; // 0: Metrics dashboard, 1: Live map
  bool _daylightMode = false;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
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

        final speedVal = provider.currentSpeedKmh > 0.1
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

                  // Inline GPX Simulation Controls (collapsed by default so zero telemetry overlap)
                  if (provider.isSimulationMode)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                      child: GpxSimulationControls(
                        margin: EdgeInsets.zero,
                        initiallyCollapsed: true,
                      ),
                    ),

                // GPS Warning Banner (only if error/permission issue)
                if (provider.gpsErrorMessage != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD0021B).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFD0021B)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.gps_off, color: Color(0xFFD0021B), size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            provider.gpsErrorMessage!,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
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
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0E1525).withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFF3A4250)),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                _buildHudMetric('TIJD', provider.formattedElapsedTime, Colors.white),
                                _buildHudMetric('SNELHEID', '$speedVal km/u', const Color(0xFF27AE60)),
                                _buildHudMetric('SPM', spmVal, Colors.white),
                                _buildHudMetric(
                                  'VERSCHIL',
                                  leadLag == null
                                      ? '--'
                                      : (leadLag <= 0 ? '-${leadLag.abs()}s' : '+${leadLag}s'),
                                  leadLag == null
                                      ? const Color(0xFFB8C2CC)
                                      : (leadLag <= 0
                                          ? const Color(0xFF27AE60)
                                          : const Color(0xFFD0021B)),
                                ),
                                _buildHudMetric('AFSTAND', provider.distanceText, const Color(0xFFF2994A)),
                              ],
                            ),
                          ),
                          bottomOverlay: Container(
                            color: bgColor.withValues(alpha: 0.92),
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
    final stateColor = isRacing ? const Color(0xFF27AE60) : const Color(0xFFF2994A);
    final stateText = isRacing ? 'RACE' : 'WACHT';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          // State pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(
              color: stateColor.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: stateColor, width: 1.5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isRacing ? Icons.directions_boat : Icons.hourglass_top,
                  color: stateColor,
                  size: 13,
                ),
                const SizedBox(width: 4),
                Text(
                  stateText,
                  style: TextStyle(color: stateColor, fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          // GPS Pill
          _buildGpsPill(provider),
          if (!provider.isSoloMode) ...[
            const SizedBox(width: 5),
            _buildCrewPill(provider),
          ],
          const Spacer(),
          // Daylight toggle
          IconButton(
            tooltip: _daylightMode ? 'Nachtmodus' : 'Zonlichtmodus (hoog contrast)',
            icon: Icon(
              _daylightMode ? Icons.dark_mode : Icons.wb_sunny,
              color: _daylightMode ? const Color(0xFF021C4B) : const Color(0xFFF2C94C),
              size: 19,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            visualDensity: VisualDensity.compact,
            onPressed: _toggleDaylightMode,
          ),
          const SizedBox(width: 4),
          // Compact View Switcher (METRICS / KAART) — fits cleanly on 360px+ screens with zero overflow
          Container(
            decoration: BoxDecoration(
              color: _daylightMode ? Colors.white : const Color(0xFF1E222A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _daylightMode ? const Color(0xFFCBD5E1) : const Color(0xFF3A4250),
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF27AE60) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: selected
                ? Colors.black
                : (_daylightMode ? const Color(0xFF021C4B) : Colors.white70),
          ),
        ),
      ),
    );
  }

  Widget _buildGpsPill(LiveRaceProvider provider) {
    final (Color color, String label) = switch (provider.gpsStatus) {
      GpsStatus.simulated => (const Color(0xFFF2994A), 'SIM'),
      GpsStatus.locked => (
          const Color(0xFF27AE60),
          provider.gpsAccuracyMeters != null
              ? 'GPS ±${provider.gpsAccuracyMeters!.round()}m'
              : 'GPS'
        ),
      GpsStatus.acquiring => (const Color(0xFFF2C94C), 'GPS...'),
      GpsStatus.disabled ||
      GpsStatus.permissionDenied ||
      GpsStatus.permissionDeniedForever =>
        (const Color(0xFFD0021B), 'GEEN GPS'),
      GpsStatus.unknown => (const Color(0xFF717C96), 'GPS'),
    };
    return _statusChip(color, label, Icons.satellite_alt);
  }

  Widget _buildCrewPill(LiveRaceProvider provider) {
    final active = provider.currentTeamData?.activeRowers ?? 0;
    final (Color color, String label) = switch (provider.wsConnectionState) {
      WsConnectionState.connected => (const Color(0xFF27AE60), 'Crew $active'),
      WsConnectionState.simulated => (const Color(0xFFF2994A), 'Crew $active'),
      WsConnectionState.connecting || WsConnectionState.reconnecting =>
        (const Color(0xFFF2C94C), 'Sync...'),
      WsConnectionState.disconnected => (const Color(0xFF717C96), 'Offline'),
    };
    return _statusChip(color, label, Icons.groups);
  }

  Widget _statusChip(Color color, String label, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 12),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold),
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
            // Left 58%: Timer + Speed + Lead/Lag + SPM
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
            // Right 42%: Visual Boat Seat Sync Matrix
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isWaiting ? const Color(0xFFF2994A) : const Color(0xFF27AE60),
          width: 2,
        ),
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
                  color: isWaiting ? const Color(0xFFF2994A) : const Color(0xFF27AE60),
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
    required String speedVal,
    required String paceVal,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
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
            'SNELHEID',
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
                      speedVal,
                      style: TextStyle(
                        color: textPrimary,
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
              color: const Color(0xFF27AE60).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$paceVal /500m',
              style: const TextStyle(
                color: Color(0xFF27AE60),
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
    final bool isAhead = hasValue && leadLag <= 0;
    final String value = !hasValue ? '--' : (isAhead ? '-${leadLag.abs()}' : '+$leadLag');
    final Color accent = !hasValue
        ? cardBorder
        : (isAhead ? const Color(0xFF27AE60) : const Color(0xFFD0021B));
    final String heading = !hasValue
        ? 'DOELTIJD'
        : (isAhead ? 'VOORSPRONG' : 'ACHTERSTAND');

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
    final activeRowers = provider.currentTeamData?.activeRowers ?? 0;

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
              'Slag · $activeRowers actief',
              style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
            ),
        ],
      ),
    );
  }

  /// Glanceable 2-column paired Boat Layout (Bakboord left / Stuurboord right, stern B8/B7
  /// down to bow B2/B1) so ALL 8 seats are visible simultaneously without scrolling.
  Widget _buildBoatSyncMatrixCard({
    required LiveRaceProvider provider,
    required Color cardBg,
    required Color cardBorder,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final precisions = provider.currentTeamData?.seatPrecisions;
    final sync = provider.crewSyncScore;
    final syncColor = sync == null
        ? textSecondary
        : (sync >= 85
            ? const Color(0xFF27AE60)
            : (sync >= 70 ? const Color(0xFFF2994A) : const Color(0xFFD0021B)));

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cardBorder, width: 2),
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
              if (sync != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: syncColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '$sync%',
                    style: TextStyle(
                      color: syncColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (precisions == null || precisions.isEmpty)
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
    final bySeat = <int, SeatPrecision>{for (final p in precisions) p.seat: p};
    final maxSeat = precisions.map((p) => p.seat).fold<int>(boatCapacity, (a, b) => a > b ? a : b);
    final rowCount = (maxSeat / 2).ceil().clamp(1, 4);

    return Column(
      children: [
        // Column headers: Bakboord (Red) | Stuurboord (Green)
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
                      decoration: const BoxDecoration(color: Color(0xFFD0021B), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'BB',
                      style: TextStyle(color: textSecondary, fontSize: 10, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(color: Color(0xFF27AE60), shape: BoxShape.circle),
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
        // Paired rows stern-to-bow: (8,7), (6,5), (4,3), (2,1)
        ...List.generate(rowCount, (r) {
          final leftSeat = (rowCount - r) * 2; // 8, 6, 4, 2 (even = Bakboord default)
          final rightSeat = leftSeat - 1; // 7, 5, 3, 1 (odd = Stuurboord default)
          return Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: r < rowCount - 1 ? 5 : 0),
              child: Row(
                children: [
                  Expanded(
                    child: _seatCell(
                      seatNum: leftSeat,
                      precision: bySeat[leftSeat],
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _seatCell(
                      seatNum: rightSeat,
                      precision: bySeat[rightSeat],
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
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: textSecondary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: textSecondary.withValues(alpha: 0.2)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'B$seatNum',
              style: TextStyle(color: textSecondary.withValues(alpha: 0.6), fontSize: 11, fontWeight: FontWeight.bold),
            ),
            Text(
              '--',
              style: TextStyle(color: textSecondary.withValues(alpha: 0.5), fontSize: 11),
            ),
          ],
        ),
      );
    }

    final isStrokeSeat = precision.role == 'stroke';
    final absMs = precision.offsetMs.abs();
    final statusColor = isStrokeSeat
        ? const Color(0xFF60A5FA)
        : (absMs <= 80
            ? const Color(0xFF27AE60)
            : (absMs <= 160 ? const Color(0xFFF2994A) : const Color(0xFFD0021B)));
    final offsetLabel = isStrokeSeat
        ? 'SLAG'
        : (absMs <= 50
            ? 'OK'
            : (precision.offsetMs < 0
                ? '-${(absMs / 1000).toStringAsFixed(2)}'
                : '+${(absMs / 1000).toStringAsFixed(2)}'));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: statusColor.withValues(alpha: 0.55)),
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
            color: Color(0xFFB8C2CC),
            fontSize: 9,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  Widget _buildProgressBar(LiveRaceProvider provider, Color textSecondary) {
    final isWaiting = provider.raceState == RaceState.waiting;
    final barColor = isWaiting ? const Color(0xFFF2994A) : const Color(0xFF27AE60);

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
                    color: _daylightMode ? const Color(0xFFD9DADB) : const Color(0xFF232832),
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
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: isWaiting ? const Color(0xFF27AE60) : const Color(0xFF021C4B),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 1,
            child: ElevatedButton.icon(
              onPressed: () => _confirmStop(context, provider),
              icon: const Icon(Icons.stop, color: Colors.white),
              label: const Text(
                'STOP',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFD0021B),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmFinish(BuildContext context, LiveRaceProvider provider) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1E26),
        title: const Text('Run Finishen?', style: TextStyle(color: Colors.white)),
        content: Text(
          'Huidige tijd: ${provider.formattedElapsedTimeTenths}. Wil je de run nu afronden en opslaan?',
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
              ? 'De race loopt nog. Wil je eerst finishen & opslaan, of direct afbreken?'
              : 'Weet je zeker dat je dit stuurscherm wilt sluiten?',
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
            child: const Text('Afbreken', style: TextStyle(color: Color(0xFFD0021B))),
          ),
        ],
      ),
    );
  }
}
