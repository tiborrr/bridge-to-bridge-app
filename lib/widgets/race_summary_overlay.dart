import 'package:flutter/material.dart';
import '../providers/live_race_provider.dart';
import '../utils/csv_exporter.dart';
import '../utils/result.dart';

/// Shared post-race summary overlay rendered when [LiveRaceProvider.raceState] is finished.
/// Shows final time, timing validity badge, splits, pace, speed, stroke rate, crew sync
/// (plus personal rower sync stats), save status with retry, metadata editor, and GPX/CSV exports.
class RaceSummaryOverlay extends StatefulWidget {
  final LiveRaceProvider provider;
  final VoidCallback onClose;
  final bool daylightMode;

  const RaceSummaryOverlay({
    super.key,
    required this.provider,
    required this.onClose,
    this.daylightMode = false,
  });

  @override
  State<RaceSummaryOverlay> createState() => _RaceSummaryOverlayState();
}

class _RaceSummaryOverlayState extends State<RaceSummaryOverlay> {
  final _windController = TextEditingController();
  final _weatherController = TextEditingController();
  final _notesController = TextEditingController();
  bool _isExporting = false;
  bool _showMetadataEditor = false;
  bool _metadataSaved = false;

  @override
  void initState() {
    super.initState();
    final s = widget.provider.completedSummary;
    if (s != null) {
      _windController.text = s.windConditions ?? '';
      _weatherController.text = s.weatherConditions ?? '';
      _notesController.text = s.notes ?? '';
    }
  }

  @override
  void dispose() {
    _windController.dispose();
    _weatherController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _exportGpx() async {
    setState(() => _isExporting = true);
    final res = await CsvExporter.exportTrackToGpx(
      timedPath: widget.provider.raceTrackPoints,
      path: widget.provider.traveledPath,
      trackName: widget.provider.selectedTrajectory.name,
    );
    if (!mounted) return;
    setState(() => _isExporting = false);
    final msg = switch (res) {
      Success(value: final m) => m,
      Failure(exception: final e) => e.toString(),
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _exportCsv() async {
    final sessionId = widget.provider.completedSummary?.recordedSessionId;
    if (sessionId == null) return;
    setState(() => _isExporting = true);
    final res = await CsvExporter.exportSessionToCsv(sessionId);
    if (!mounted) return;
    setState(() => _isExporting = false);
    final msg = switch (res) {
      Success(value: final m) => m,
      Failure(exception: final e) => e.toString(),
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _saveMetadata() async {
    final ok = await widget.provider.updateSavedSessionMetadata(
      windConditions: _windController.text.trim(),
      weatherConditions: _weatherController.text.trim(),
      notes: _notesController.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _metadataSaved = ok;
      if (ok) _showMetadataEditor = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? 'Wind & notitie opgeslagen!' : 'Opslaan mislukt — probeer opnieuw'),
      ),
    );
  }

  String _formatSplitTime(double secs) {
    final mins = secs ~/ 60;
    final rem = secs % 60;
    return '${mins.toString().padLeft(2, '0')}:${rem.toStringAsFixed(1).padLeft(4, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final summary = provider.completedSummary;
    final isLight = widget.daylightMode;

    // WCAG AAA high-contrast palette (>= 7:1 on solid white in daylight mode)
    final bg = isLight ? const Color(0xFFF1F5F9) : const Color(0xFF0E1117);
    final cardBg = isLight ? Colors.white : const Color(0xFF1A1E26);
    final textPrimary = isLight ? const Color(0xFF0A1628) : Colors.white;
    final textSecondary = isLight ? const Color(0xFF334155) : const Color(0xFFCBD5E1);
    final borderColor = isLight ? const Color(0xFF475569) : const Color(0xFF334155);
    final greenAccent = isLight ? const Color(0xFF065F46) : const Color(0xFF34D399);
    final amberAccent = isLight ? const Color(0xFF92400E) : const Color(0xFFFBBF24);
    final redAccent = isLight ? const Color(0xFF991B1B) : const Color(0xFFF87171);

    if (summary == null) {
      return const SizedBox.shrink();
    }

    final delta = summary.deltaVsTargetSeconds;
    final isFaster = delta != null && delta <= 0;
    final showPersonalSync = !provider.isSteer &&
        !provider.isStroke &&
        (summary.personalInSyncPercent != null || summary.personalAvgOffsetMs != null);

    final (String timingBadge, Color timingColor) = switch (summary.timingSource) {
      'gate' => ('Officiële brugtijd', greenAccent),
      'simulated' => ('GPX Simulatie (niet in ranglijst)', amberAccent),
      'partial' => ('Onvolledig traject (geen PR)', amberAccent),
      _ => ('Handmatig gestopt (geen PR)', amberAccent),
    };

    return SizedBox.expand(
      child: Container(
        color: bg,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: greenAccent.withValues(alpha: 0.16),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.sports_score, color: greenAccent, size: 28),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            summary.isSimulated ? 'SIMULATIE VOLTOOID' : 'RUN VOLTOOID',
                            style: TextStyle(
                              color: summary.isSimulated ? amberAccent : greenAccent,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                            ),
                          ),
                          Text(
                            provider.selectedTrajectory.name,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Timing Validity Badge
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isLight ? Colors.white : timingColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isLight ? timingColor : timingColor.withValues(alpha: 0.7),
                        width: 1.4,
                      ),
                    ),
                    child: Text(
                      timingBadge,
                      style: TextStyle(
                        color: timingColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Save Status Banner
                _buildSaveBanner(
                  provider,
                  cardBg,
                  textPrimary,
                  textSecondary,
                  greenAccent,
                  amberAccent,
                  redAccent,
                ),
                const SizedBox(height: 14),

                // Primary Time Card
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: greenAccent, width: 2.5),
                  ),
                  child: Column(
                    children: [
                      Text(
                        'EINDTIJD (${provider.activeTeamName.toUpperCase()})',
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.0,
                        ),
                      ),
                      const SizedBox(height: 6),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          summary.formattedTime,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 62,
                            fontWeight: FontWeight.w900,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (delta != null && summary.targetLabel != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: isLight
                                ? Colors.white
                                : (isFaster ? greenAccent : redAccent).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(20),
                            border: isLight
                                ? Border.all(color: isFaster ? greenAccent : redAccent, width: 1.4)
                                : null,
                          ),
                          child: Text(
                            '${isFaster ? "-" : "+"}${delta.abs().toStringAsFixed(1)}s t.o.v. ${summary.targetLabel}',
                            style: TextStyle(
                              color: isFaster ? greenAccent : redAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Metrics Grid
                Row(
                  children: [
                    Expanded(
                      child: _metricTile(
                        label: 'GEM. SNELHEID',
                        value: summary.averageSpeedKmh != null
                            ? '${summary.averageSpeedKmh!.toStringAsFixed(1)} km/u'
                            : '--',
                        cardBg: cardBg,
                        borderColor: borderColor,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _metricTile(
                        label: 'TEMPO / 500M',
                        value: summary.pacePer500m,
                        cardBg: cardBg,
                        borderColor: borderColor,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _metricTile(
                        label: 'GEM. SLAGTEMPO',
                        value: summary.averageStrokeRate != null
                            ? '${summary.averageStrokeRate!.toStringAsFixed(1)} s/m'
                            : '--',
                        cardBg: cardBg,
                        borderColor: borderColor,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _metricTile(
                        label: showPersonalSync ? 'JOUW SYNC' : 'CREW SYNC',
                        value: showPersonalSync
                            ? '${summary.personalInSyncPercent ?? "--"}% (±${summary.personalAvgOffsetMs?.round() ?? "--"}ms)'
                            : (summary.averageSyncScore != null
                                ? '${summary.averageSyncScore}%'
                                : '--'),
                        cardBg: cardBg,
                        borderColor: borderColor,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ),
                  ],
                ),

                // Splits Breakdown (when splits were recorded)
                if (summary.splits.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: borderColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TUSSENTIJDEN (SPLITS)',
                          style: TextStyle(
                            color: textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.7,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ...summary.splits.map(
                          (sp) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${sp.distanceMeters} m',
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  _formatSplitTime(sp.elapsedSeconds),
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                                Text(
                                  sp.speedKmh != null ? '${sp.speedKmh!.toStringAsFixed(1)} km/u' : '--',
                                  style: TextStyle(color: textSecondary, fontSize: 12),
                                ),
                                Text(
                                  sp.spm != null ? '${sp.spm!.toStringAsFixed(0)} s/m' : '--',
                                  style: TextStyle(color: textSecondary, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 12),

                // Wind / Weather / Notes editor (skip on solo, simulated, coach, or steer-managed)
                if (!provider.isSoloMode &&
                    !summary.isSimulated &&
                    !provider.isCoachOnly &&
                    provider.saveStatus != SessionSaveStatus.managedBySteer) ...[
                  if (!_showMetadataEditor && provider.saveStatus != SessionSaveStatus.failed)
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _showMetadataEditor = true),
                      icon: Icon(
                        _metadataSaved ? Icons.check_circle : Icons.edit_note,
                        color: _metadataSaved ? greenAccent : textPrimary,
                      ),
                      label: Text(
                        _metadataSaved
                            ? 'Wind & notitie bijgewerkt (bewerken)'
                            : 'Wind, weer & notitie toevoegen',
                        style: TextStyle(color: textPrimary),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: borderColor),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: borderColor),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Omstandigheden & coaching notitie',
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _windController,
                                  style: TextStyle(color: textPrimary, fontSize: 14),
                                  decoration: InputDecoration(
                                    hintText: 'Wind (bijv. ZW 3 Bft)',
                                    hintStyle: TextStyle(color: textSecondary, fontSize: 13),
                                    filled: true,
                                    fillColor: bg,
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: _weatherController,
                                  style: TextStyle(color: textPrimary, fontSize: 14),
                                  decoration: InputDecoration(
                                    hintText: 'Weer (bijv. Zonnig)',
                                    hintStyle: TextStyle(color: textSecondary, fontSize: 13),
                                    filled: true,
                                    fillColor: bg,
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _notesController,
                            style: TextStyle(color: textPrimary, fontSize: 14),
                            decoration: InputDecoration(
                              hintText: 'Notitie (bijv. sterke eindsprint na haven)',
                              hintStyle: TextStyle(color: textSecondary, fontSize: 13),
                              filled: true,
                              fillColor: bg,
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          ElevatedButton.icon(
                            onPressed: provider.isUpdatingMetadata ? null : _saveMetadata,
                            icon: const Icon(Icons.cloud_upload, color: Colors.white),
                            label: Text(
                              provider.saveStatus == SessionSaveStatus.failed
                                  ? 'Opnieuw opslaan'
                                  : 'Notitie opslaan',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],

                // High-contrast rescue button when Stuur is marked as canonical recorder
                if (provider.saveStatus == SessionSaveStatus.managedBySteer)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: OutlinedButton.icon(
                      onPressed: () => provider.retrySaveSession(),
                      icon: Icon(Icons.cloud_upload_outlined, size: 18, color: amberAccent),
                      label: Text(
                        'Stuur nam niet op? Toch opslaan als teamrun',
                        style: TextStyle(color: amberAccent, fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: amberAccent, width: 1.5),
                        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                      ),
                    ),
                  ),

                const SizedBox(height: 12),

                // Export Actions
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isExporting ||
                                (provider.raceTrackPoints.isEmpty && provider.traveledPath.isEmpty)
                            ? null
                            : _exportGpx,
                        icon: const Icon(Icons.route),
                        label: const Text('Exporteer GPX'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: textPrimary,
                          side: BorderSide(color: borderColor),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isExporting || summary.recordedSessionId == null
                            ? null
                            : _exportCsv,
                        icon: const Icon(Icons.file_download),
                        label: const Text('Sensordata CSV'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: textPrimary,
                          side: BorderSide(color: borderColor),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Bottom CTA Actions
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: provider.resetRace,
                        icon: const Icon(Icons.replay, color: Colors.white),
                        label: const Text(
                          'NIEUWE RUN',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1E3A8A),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.check, color: Colors.white),
                        label: const Text(
                          'SLUITEN',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF047857),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSaveBanner(
    LiveRaceProvider provider,
    Color cardBg,
    Color textPrimary,
    Color textSecondary,
    Color greenAccent,
    Color amberAccent,
    Color redAccent,
  ) {
    final (IconData icon, Color color, String label) = switch (provider.saveStatus) {
      SessionSaveStatus.saving => (
          Icons.sync,
          amberAccent,
          'Bezig met opslaan (lokaal veilig geback-upt)...'
        ),
      SessionSaveStatus.saved => (Icons.cloud_done, greenAccent, 'Opgeslagen in teamhistorie'),
      SessionSaveStatus.simulatedOnly => (
          Icons.science_outlined,
          amberAccent,
          'GPX simulatie — wordt niet in teamhistorie of ranglijst opgeslagen'
        ),
      SessionSaveStatus.managedBySteer => (
          Icons.groups,
          greenAccent,
          'Teamrun vastgelegd door Stuur · jouw sensordata lokaal bewaard'
        ),
      SessionSaveStatus.localOnly => (
          Icons.save_alt,
          widget.daylightMode ? const Color(0xFF1E40AF) : const Color(0xFF60A5FA),
          provider.isCoachOnly
              ? 'Coach-weergave — Stuur slaat de officiële teamrun op'
              : 'Solo training — lokaal vastgelegd (sensordata beschikbaar)'
        ),
      SessionSaveStatus.failed => (
          Icons.cloud_off,
          redAccent,
          'Veilig in offline wachtrij opgeslagen (${provider.saveError ?? "Geen verbinding"})'
        ),
      SessionSaveStatus.idle => (Icons.info_outline, textSecondary, 'Gereed'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: widget.daylightMode ? Colors.white : color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: widget.daylightMode ? color : color.withValues(alpha: 0.6), width: 1.5),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricTile({
    required String label,
    required String value,
    required Color cardBg,
    required Color borderColor,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                color: textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
