import 'package:flutter/material.dart';
import '../providers/live_race_provider.dart';
import '../utils/csv_exporter.dart';
import '../utils/result.dart';

/// Shared post-race summary overlay rendered when [LiveRaceProvider.raceState] is finished.
/// Shows final time, pace, speed, stroke rate, crew sync (plus personal rower sync stats),
/// save status with retry, wind/weather/notes editing on BOTH saved & failed runs, and GPX/CSV exports.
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

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final summary = provider.completedSummary;
    final bg = widget.daylightMode ? const Color(0xFFF4F6F9) : const Color(0xFF0E1117);
    final cardBg = widget.daylightMode ? Colors.white : const Color(0xFF1A1E26);
    final textPrimary = widget.daylightMode ? const Color(0xFF021C4B) : Colors.white;
    final textSecondary = widget.daylightMode ? const Color(0xFF4A5568) : const Color(0xFFB8C2CC);
    final borderColor = widget.daylightMode ? const Color(0xFFD0D7DE) : const Color(0xFF2D3545);

    if (summary == null) {
      return const SizedBox.shrink();
    }

    final delta = summary.deltaVsTargetSeconds;
    final isFaster = delta != null && delta <= 0;
    final showPersonalSync = !provider.isSteer &&
        !provider.isStroke &&
        (summary.personalInSyncPercent != null || summary.personalAvgOffsetMs != null);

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
                        color: const Color(0xFF27AE60).withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.sports_score, color: Color(0xFF27AE60), size: 28),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'RUN VOLTOOID',
                            style: TextStyle(
                              color: Color(0xFF27AE60),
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
                const SizedBox(height: 14),

                // Save Status Banner
                _buildSaveBanner(provider, cardBg, textPrimary, textSecondary),
                const SizedBox(height: 14),

                // Primary Time Card
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF27AE60), width: 2.5),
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
                            color: (isFaster ? const Color(0xFF27AE60) : const Color(0xFFD0021B))
                                .withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${isFaster ? "-" : "+"}${delta.abs().toStringAsFixed(1)}s t.o.v. ${summary.targetLabel}',
                            style: TextStyle(
                              color: isFaster ? const Color(0xFF27AE60) : const Color(0xFFD0021B),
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
                        value: '${summary.averageSpeedKmh.toStringAsFixed(1)} km/u',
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
                        value: '${summary.averageStrokeRate.toStringAsFixed(1)} s/m',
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

                const SizedBox(height: 12),

                // Wind / Weather / Notes editor (available on BOTH saved & failed runs!)
                if (!provider.isSoloMode &&
                    provider.saveStatus != SessionSaveStatus.managedBySteer) ...[
                  if (!_showMetadataEditor && provider.saveStatus != SessionSaveStatus.failed)
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _showMetadataEditor = true),
                      icon: Icon(
                        _metadataSaved ? Icons.check_circle : Icons.edit_note,
                        color: _metadataSaved ? const Color(0xFF27AE60) : textPrimary,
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

                if (provider.saveStatus == SessionSaveStatus.managedBySteer)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: TextButton.icon(
                      onPressed: () => provider.retrySaveSession(),
                      icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                      label: const Text('Stuur nam niet op? Toch opslaan als teamrun'),
                    ),
                  ),

                const SizedBox(height: 12),

                // Export Actions
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed:
                            _isExporting || provider.traveledPath.isEmpty ? null : _exportGpx,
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
                          backgroundColor: const Color(0xFF021C4B),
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
                          backgroundColor: const Color(0xFF27AE60),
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
  ) {
    final (IconData icon, Color color, String label) = switch (provider.saveStatus) {
      SessionSaveStatus.saving => (Icons.sync, const Color(0xFFF2994A), 'Sessie wordt opgeslagen...'),
      SessionSaveStatus.saved => (Icons.cloud_done, const Color(0xFF27AE60), 'Opgeslagen in teamhistorie'),
      SessionSaveStatus.managedBySteer => (
          Icons.groups,
          const Color(0xFF27AE60),
          'Teamrun vastgelegd door Stuur · jouw sensordata lokaal bewaard'
        ),
      SessionSaveStatus.localOnly => (
          Icons.save_alt,
          const Color(0xFF2F80ED),
          'Solo training — lokaal vastgelegd (sensordata beschikbaar)'
        ),
      SessionSaveStatus.failed => (
          Icons.cloud_off,
          const Color(0xFFD0021B),
          'Offline opgeslagen in wachtrij (${provider.saveError ?? "Geen verbinding"})'
        ),
      SessionSaveStatus.idle => (Icons.info_outline, textSecondary, 'Gereed'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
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
