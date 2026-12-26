import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/rowing_models.dart';
import '../repositories/telemetry_repository.dart';
import '../services/data_recording_service.dart';
import '../services/user_preferences_service.dart';
import '../utils/csv_exporter.dart';
import '../utils/result.dart';
import '../widgets/app_drawer.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late final TelemetryRepository _telemetryRepository;
  List<HistorySession> _sessions = [];
  bool _isLoading = true;
  String? _error;

  String? _selectedTrajectoryFilter;
  String? _selectedTeamFilter;
  int _pendingUploadsCount = 0;
  List<PersonalRowerRun> _personalRuns = [];
  final Set<String> _expandedIds = {};
  final List<HistorySession> _selectedForCompare = [];
  bool _compareMode = false;

  @override
  void initState() {
    super.initState();
    _telemetryRepository = context.read<TelemetryRepository>();
    try {
      _telemetryRepository.dataVersion.addListener(_onDataVersionChanged);
    } catch (_) {}
    _loadHistory();
  }

  @override
  void dispose() {
    try {
      _telemetryRepository.dataVersion.removeListener(_onDataVersionChanged);
    } catch (_) {}
    super.dispose();
  }

  void _onDataVersionChanged() {
    if (mounted) _loadHistory();
  }

  Future<void> _loadHistory() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    int pendingCount = 0;
    try {
      final pending = await _telemetryRepository.loadPendingUploads();
      pendingCount = pending.length;
    } catch (_) {}

    List<PersonalRowerRun> personalRuns = [];
    try {
      personalRuns = await _telemetryRepository.loadPersonalRowerRuns();
    } catch (_) {}

    final result = await _telemetryRepository.getHistory();
    if (!mounted) return;

    setState(() {
      _isLoading = false;
      _pendingUploadsCount = pendingCount;
      _personalRuns = personalRuns;
      switch (result) {
        case Success(value: final data):
          _sessions = data;
        case Failure(exception: final e):
          _error = 'Kon historie niet laden: $e';
      }
    });
  }

  Future<void> _flushPendingUploads() async {
    final synced = await _telemetryRepository.flushPendingUploads();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          synced > 0
              ? '$synced offline run(s) gesynchroniseerd!'
              : 'Synchroniseren nog niet gelukt — controleer verbinding.',
        ),
      ),
    );
    await _loadHistory();
  }

  List<String> get _availableTrajectories {
    final names = _sessions.map((s) => s.segmentName).toSet().toList();
    names.sort();
    return names;
  }

  List<String> get _availableTeams {
    final names = _sessions
        .map((s) => s.teamName)
        .where((n) => n != null && n.isNotEmpty)
        .cast<String>()
        .toSet()
        .toList();
    names.sort();
    return names;
  }

  List<HistorySession> get _filteredSessions {
    return _sessions.where((s) {
      if (_selectedTrajectoryFilter != null && s.segmentName != _selectedTrajectoryFilter) {
        return false;
      }
      if (_selectedTeamFilter != null && s.teamName != _selectedTeamFilter) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<void> _editSessionNotes(HistorySession session) async {
    final windCtrl = TextEditingController(text: session.windConditions ?? '');
    final weatherCtrl = TextEditingController(text: session.weatherConditions ?? '');
    final notesCtrl = TextEditingController(text: session.notes ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Wind & Notitie bewerken'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: windCtrl,
                decoration: const InputDecoration(labelText: 'Wind (bijv. ZW 3 Bft)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: weatherCtrl,
                decoration: const InputDecoration(labelText: 'Weer (bijv. Half bewolkt)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: notesCtrl,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Coaching notitie'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuleren')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Opslaan'),
          ),
        ],
      ),
    );

    if (saved != true || !mounted) return;
    final res = await _telemetryRepository.updateHistorySession(
      session.id,
      windConditions: windCtrl.text.trim(),
      weatherConditions: weatherCtrl.text.trim(),
      notes: notesCtrl.text.trim(),
    );
    if (!mounted) return;
    switch (res) {
      case Success():
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Run bijgewerkt')),
        );
      case Failure(exception: final e):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bijwerken mislukt: $e')),
        );
    }
  }

  Future<void> _deleteSession(HistorySession session) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Run verwijderen'),
        content: Text('Weet je zeker dat je de run van ${session.timeStr} (${session.segmentName}) wilt verwijderen?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuleren')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Verwijderen', style: TextStyle(color: Color(0xFFD0021B))),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    final result = await _telemetryRepository.deleteHistorySession(session.id);
    if (!mounted) return;
    switch (result) {
      case Success():
        setState(() {
          _sessions.removeWhere((s) => s.id == session.id);
          _selectedForCompare.removeWhere((s) => s.id == session.id);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Run verwijderd')),
        );
      case Failure(exception: final e):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Verwijderen mislukt: $e')),
        );
    }
  }

  void _toggleCompareSelection(HistorySession session) {
    if (_selectedForCompare.any((s) => s.id == session.id)) {
      setState(() => _selectedForCompare.removeWhere((s) => s.id == session.id));
      return;
    }
    if (_selectedForCompare.isNotEmpty &&
        _selectedForCompare.first.segmentName != session.segmentName) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Kies 2 runs op hetzelfde traject (${_selectedForCompare.first.segmentName}) om eerlijk te vergelijken.',
          ),
        ),
      );
      return;
    }
    setState(() {
      if (_selectedForCompare.length >= 2) {
        _selectedForCompare.removeAt(0);
      }
      _selectedForCompare.add(session);
    });
  }

  void _showCompareDialog() {
    if (_selectedForCompare.length != 2) return;
    final a = _selectedForCompare[0];
    final b = _selectedForCompare[1];
    final timeDelta = (a.totalTimeSeconds != null && b.totalTimeSeconds != null)
        ? a.totalTimeSeconds! - b.totalTimeSeconds!
        : null;
    final speedDelta = a.averageSpeedKmh - b.averageSpeedKmh;
    final spmDelta = a.averageStrokeRate - b.averageStrokeRate;
    final dateFmt = DateFormat('d MMM yyyy');

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Run Vergelijking'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _compareRow('', 'RUN 1', 'RUN 2', highlight: true),
              const Divider(height: 12),
              _compareRow('Traject', a.segmentName, b.segmentName),
              _compareRow('Datum', dateFmt.format(a.date.toLocal()), dateFmt.format(b.date.toLocal())),
              _compareRow('Tijd', a.timeStr, b.timeStr, highlight: true),
              _compareRow(
                'Snelheid',
                a.averageSpeedKmh > 0 ? '${a.averageSpeedKmh.toStringAsFixed(1)} km/u' : '--',
                b.averageSpeedKmh > 0 ? '${b.averageSpeedKmh.toStringAsFixed(1)} km/u' : '--',
              ),
              _compareRow('Tempo /500m', a.pacePer500m, b.pacePer500m),
              _compareRow(
                'Slagtempo',
                a.averageStrokeRate > 0 ? '${a.averageStrokeRate} s/m' : '--',
                b.averageStrokeRate > 0 ? '${b.averageStrokeRate} s/m' : '--',
              ),
              if (a.syncScore != null || b.syncScore != null)
                _compareRow(
                  'Crew Sync',
                  a.syncScore != null ? '${a.syncScore}%' : '--',
                  b.syncScore != null ? '${b.syncScore}%' : '--',
                ),
              const Divider(height: 20),
              if (timeDelta != null)
                Text(
                  'Tijdsverschil: ${timeDelta <= 0 ? "-" : "+"}${timeDelta.abs().toStringAsFixed(1)}s (${timeDelta <= 0 ? "Run 1 sneller" : "Run 2 sneller"})',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: timeDelta <= 0 ? const Color(0xFF047857) : const Color(0xFFB91C1C),
                  ),
                ),
              Text(
                'Snelheidsverschil: ${speedDelta >= 0 ? "+" : ""}${speedDelta.toStringAsFixed(1)} km/u · SPM: ${spmDelta >= 0 ? "+" : ""}$spmDelta s/m',
                style: const TextStyle(fontSize: 12, color: Color(0xFF5C5F60)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Sluiten')),
        ],
      ),
    );
  }

  Widget _compareRow(String label, String valA, String valB, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 82,
            child: Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF5C5F60))),
          ),
          Expanded(
            child: Text(
              valA,
              style: TextStyle(
                fontSize: 13,
                fontWeight: highlight ? FontWeight.bold : FontWeight.w600,
                color: const Color(0xFF021C4B),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              valB,
              style: TextStyle(
                fontSize: 13,
                fontWeight: highlight ? FontWeight.bold : FontWeight.w600,
                color: const Color(0xFF1D3261),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _exportSummaryCsv() async {
    final res = await CsvExporter.exportHistorySummaryToCsv(_filteredSessions);
    if (!mounted) return;
    final msg = switch (res) {
      Success(value: final m) => m,
      Failure(exception: final e) => e.toString(),
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final filtered = _filteredSessions;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        scrolledUnderElevation: 0,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.0),
          child: Container(color: const Color(0xFFD9DADB), height: 1.0),
        ),
        title: Row(
          children: [
            const Icon(Icons.directions_boat, color: Color(0xFF1D3261)),
            const SizedBox(width: 12),
            Text(
              'BRUG TOT BRUG',
              style: textTheme.headlineMedium?.copyWith(
                color: const Color(0xFF1D3261),
                fontWeight: FontWeight.w600,
                letterSpacing: 1.5,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _compareMode ? 'Vergelijken sluiten' : 'Vergelijk 2 runs',
            icon: Icon(
              Icons.compare_arrows,
              color: _compareMode ? const Color(0xFF27AE60) : const Color(0xFF1D3261),
            ),
            onPressed: () {
              setState(() {
                _compareMode = !_compareMode;
                if (!_compareMode) _selectedForCompare.clear();
              });
            },
          ),
          IconButton(
            tooltip: 'Exporteren',
            icon: const Icon(Icons.file_download, color: Color(0xFF1D3261)),
            onPressed: () => _showExportSheet(context),
          ),
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu, color: Color(0xFF1D3261)),
              onPressed: () => Scaffold.of(context).openEndDrawer(),
            ),
          ),
        ],
      ),
      endDrawer: const AppDrawer(),
      floatingActionButton: _compareMode && _selectedForCompare.length == 2
          ? FloatingActionButton.extended(
              backgroundColor: const Color(0xFF27AE60),
              onPressed: _showCompareDialog,
              icon: const Icon(Icons.compare_arrows, color: Colors.white),
              label: const Text('Vergelijk', style: TextStyle(color: Colors.white)),
            )
          : null,
      body: _buildBody(textTheme, filtered),
    );
  }

  Widget _buildBody(TextTheme textTheme, List<HistorySession> filtered) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return RefreshIndicator(
        onRefresh: _loadHistory,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (_pendingUploadsCount > 0) _buildPendingUploadsBanner(),
            if (_personalRuns.isNotEmpty) _buildPersonalRowerTrendCard(),
            const SizedBox(height: 48),
            const Icon(Icons.cloud_off, size: 48, color: Color(0xFF717C96)),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Center(
              child: ElevatedButton.icon(
                onPressed: _loadHistory,
                icon: const Icon(Icons.refresh),
                label: const Text('Opnieuw proberen'),
              ),
            ),
          ],
        ),
      );
    }

    if (_sessions.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadHistory,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (_pendingUploadsCount > 0) _buildPendingUploadsBanner(),
            if (_personalRuns.isNotEmpty) _buildPersonalRowerTrendCard(),
            const SizedBox(height: 64),
            const Icon(Icons.history, size: 56, color: Color(0xFF717C96)),
            const SizedBox(height: 16),
            const Text(
              'Nog geen runs opgeslagen',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1D3261)),
            ),
            const SizedBox(height: 8),
            const Text(
              'Start een training of GPX-simulatie om je eerste tijd en telemetrie vast te leggen.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF5C5F60)),
            ),
          ],
        ),
      );
    }

    final trajectories = _availableTrajectories;
    final teams = _availableTeams;

    return RefreshIndicator(
      onRefresh: _loadHistory,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 88),
        itemCount: filtered.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_pendingUploadsCount > 0) _buildPendingUploadsBanner(),
                if (_personalRuns.isNotEmpty) _buildPersonalRowerTrendCard(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Vorige Runs',
                      style: textTheme.headlineLarge?.copyWith(
                        color: const Color(0xFF1D3261),
                        fontSize: 24,
                      ),
                    ),
                    Text(
                      '${filtered.length} runs',
                      style: const TextStyle(color: Color(0xFF5C5F60), fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                if (_compareMode)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Selecteer 2 runs om te vergelijken (${_selectedForCompare.length}/2 gekozen)',
                      style: const TextStyle(
                        color: Color(0xFF27AE60),
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                if (trajectories.length > 1) ...[
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: const Text('Alle trajecten'),
                            selected: _selectedTrajectoryFilter == null,
                            onSelected: (_) => setState(() => _selectedTrajectoryFilter = null),
                          ),
                        ),
                        ...trajectories.map(
                          (t) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(t),
                              selected: _selectedTrajectoryFilter == t,
                              onSelected: (_) => setState(() => _selectedTrajectoryFilter = t),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (teams.length > 1) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: const Text('Alle teams'),
                            selected: _selectedTeamFilter == null,
                            onSelected: (_) => setState(() => _selectedTeamFilter = null),
                          ),
                        ),
                        ...teams.map(
                          (teamName) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(teamName),
                              selected: _selectedTeamFilter == teamName,
                              onSelected: (_) => setState(() => _selectedTeamFilter = teamName),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
              ],
            );
          }

          final session = filtered[index - 1];
          return _buildHistoryCard(session, textTheme);
        },
      ),
    );
  }

  Widget _buildPersonalRowerTrendCard() {
    final recent = _personalRuns.take(5).toList();
    final withSync = recent.where((r) => r.personalInSyncPercent != null).toList();
    final withSpm = recent.where((r) => r.averageSpm != null).toList();
    final avgSync = withSync.isNotEmpty
        ? (withSync.map((r) => r.personalInSyncPercent!).reduce((a, b) => a + b) / withSync.length)
            .round()
        : null;
    final avgSpm = withSpm.isNotEmpty
        ? withSpm.map((r) => r.averageSpm!).reduce((a, b) => a + b) / withSpm.length
        : null;
    final latest = recent.first;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F9FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFBAE6FD)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.rowing, color: Color(0xFF0369A1), size: 18),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Jouw persoonlijke roeistats',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0C4A6E),
                  ),
                ),
              ),
              Text(
                '${_personalRuns.length} runs',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0369A1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (avgSync != null)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'GEM. SYNC',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0369A1),
                        ),
                      ),
                      Text(
                        '$avgSync%',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF065F46),
                        ),
                      ),
                    ],
                  ),
                ),
              if (avgSpm != null)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'GEM. SLAGTEMPO',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0369A1),
                        ),
                      ),
                      Text(
                        '${avgSpm.toStringAsFixed(1)} s/m',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0C4A6E),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'LAATSTE RUN',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0369A1),
                      ),
                    ),
                    Text(
                      latest.personalInSyncPercent != null
                          ? '${latest.personalInSyncPercent}% (±${(latest.personalAvgOffsetMs ?? 0).round()}ms)'
                          : '${latest.averageSpm?.toStringAsFixed(0) ?? '--'} s/m',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPendingUploadsBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3E0),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF2994A)),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_upload, color: Color(0xFFD97706), size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$_pendingUploadsCount offline run(s) wachten op synchronisatie.',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: _flushPendingUploads,
            child: const Text('Sync nu'),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryCard(HistorySession session, TextTheme textTheme) {
    final isExpanded = _expandedIds.contains(session.id);
    final isSelectedCompare = _selectedForCompare.any((s) => s.id == session.id);
    final dateStr = DateFormat('d MMM yyyy · HH:mm').format(session.date.toLocal());
    final teamDisplay = (session.teamName != null && session.teamName!.isNotEmpty)
        ? (session.boatType != null && session.boatType!.isNotEmpty
            ? '${session.teamName} (${session.boatType})'
            : session.teamName!)
        : 'Training';

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 14.0),
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: isSelectedCompare ? const Color(0xFF27AE60) : const Color(0xFFD9DADB),
          width: isSelectedCompare ? 2 : 1,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          if (_compareMode) {
            _toggleCompareSelection(session);
          } else {
            setState(() {
              if (isExpanded) {
                _expandedIds.remove(session.id);
              } else {
                _expandedIds.add(session.id);
              }
            });
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header row: Team + Boat Type + PR badge + Expand icon
              Row(
                children: [
                  if (_compareMode)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Icon(
                        isSelectedCompare ? Icons.check_box : Icons.check_box_outline_blank,
                        color: isSelectedCompare ? const Color(0xFF27AE60) : const Color(0xFF717C96),
                        size: 20,
                      ),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Icon(Icons.directions_boat, color: Color(0xFF1D3261), size: 18),
                    ),
                  Expanded(
                    child: Text(
                      teamDisplay,
                      style: textTheme.labelMedium?.copyWith(
                        color: const Color(0xFF1A1C1C),
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (session.isPersonalBest)
                    Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF047857).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'PR',
                        style: TextStyle(
                          color: Color(0xFF047857),
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    )
                  else if (!session.isValidForRanking)
                    Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFB45309).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        session.timingSource == 'partial' ? 'Onvolledig' : 'Handmatig',
                        style: const TextStyle(
                          color: Color(0xFFB45309),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  Icon(
                    isExpanded ? Icons.expand_less : Icons.expand_more,
                    color: const Color(0xFF717C96),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${session.segmentName} · $dateStr',
                style: textTheme.labelSmall?.copyWith(color: const Color(0xFF5C5F60)),
              ),
              const SizedBox(height: 14),

              // Primary Stats Row: Time, Speed/Pace, SPM
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TOTALE TIJD',
                          style: textTheme.labelSmall?.copyWith(
                            color: const Color(0xFF5C5F60),
                            letterSpacing: 0.8,
                          ),
                        ),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            session.timeStr,
                            style: textTheme.headlineLarge?.copyWith(
                              color: const Color(0xFF1D3261),
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'SNELHEID',
                          style: textTheme.labelSmall?.copyWith(color: const Color(0xFF5C5F60)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          session.averageSpeedKmh > 0
                              ? '${session.averageSpeedKmh.toStringAsFixed(1)} km/u'
                              : '--',
                          style: textTheme.titleMedium?.copyWith(
                            color: const Color(0xFF1D3261),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${session.pacePer500m} /500m',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF047857),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'SLAG',
                          style: textTheme.labelSmall?.copyWith(color: const Color(0xFF5C5F60)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          session.averageStrokeRate > 0 ? '${session.averageStrokeRate} s/m' : '--',
                          style: textTheme.titleMedium?.copyWith(
                            color: const Color(0xFF1D3261),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (session.syncScore != null)
                          Text(
                            'Sync ${session.syncScore}%',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF5C5F60)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),

              // Expandable Details Drawer
              if (isExpanded) ...[
                const Divider(height: 24, color: Color(0xFFD9DADB)),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (session.windConditions != null && session.windConditions!.isNotEmpty)
                      _detailChip(Icons.air, session.windConditions!),
                    if (session.weatherConditions != null && session.weatherConditions!.isNotEmpty)
                      _detailChip(Icons.wb_cloudy_outlined, session.weatherConditions!),
                    if (session.syncScore != null)
                      _detailChip(Icons.groups, 'Crew Sync ${session.syncScore}%'),
                    if (session.personalSyncPct != null)
                      _detailChip(
                        Icons.person,
                        'Jouw sync ${session.personalSyncPct!.round()}%${session.personalAvgOffsetMs != null ? " (±${session.personalAvgOffsetMs!.round()}ms)" : ""}',
                      ),
                  ],
                ),
                if (session.splits.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Splits',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF5C5F60),
                    ),
                  ),
                  const SizedBox(height: 4),
                  ...session.splits.map((sp) {
                    final m = sp.elapsedSeconds ~/ 60;
                    final s = (sp.elapsedSeconds % 60).toStringAsFixed(1).padLeft(4, '0');
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('${sp.distanceMeters} m', style: const TextStyle(fontSize: 12)),
                          Text(
                            '${m.toString().padLeft(2, '0')}:$s',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            sp.speedKmh != null ? '${sp.speedKmh!.toStringAsFixed(1)} km/u' : '--',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF5C5F60)),
                          ),
                          Text(
                            sp.spm != null ? '${sp.spm!.toStringAsFixed(0)} s/m' : '--',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF5C5F60)),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
                if (session.notes != null && session.notes!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    session.notes!,
                    style: const TextStyle(fontSize: 13, color: Color(0xFF374151)),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () => _editSessionNotes(session),
                      icon: const Icon(Icons.edit_note, color: Color(0xFF1D3261), size: 18),
                      label: const Text(
                        'Wind / Notitie',
                        style: TextStyle(color: Color(0xFF1D3261)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: () => _deleteSession(session),
                      icon: const Icon(Icons.delete_outline, color: Color(0xFFD0021B), size: 18),
                      label: const Text(
                        'Verwijderen',
                        style: TextStyle(color: Color(0xFFD0021B)),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: const Color(0xFF1D3261)),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF1A1C1C))),
        ],
      ),
    );
  }

  Future<void> _showExportSheet(BuildContext context) async {
    final service = context.read<DataRecordingService>();
    final recorded = await service.listRecordedSessionInfos();
    if (!context.mounted) return;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Gegevens Exporteren',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF021C4B),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.table_chart, color: Color(0xFF27AE60)),
                      title: const Text('Historie Overzicht (CSV)'),
                      subtitle: Text('${_filteredSessions.length} runs exporteren voor analyse'),
                      trailing: const Icon(Icons.share),
                      onTap: () {
                        Navigator.pop(ctx);
                        _exportSummaryCsv();
                      },
                    ),
                    const Divider(),
                    const Text(
                      'Lokale Sensordata (IMU / GPS)',
                      style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF5C5F60)),
                    ),
                    const SizedBox(height: 6),
                    if (recorded.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'Geen lokale sensordata opgeslagen op dit apparaat.',
                          style: TextStyle(color: Color(0xFF717C96), fontSize: 13),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 240),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: recorded.length,
                          itemBuilder: (context, idx) {
                            final info = recorded[idx];
                            final label = DateFormat('d-M-yyyy HH:mm').format(info.recordedAt);
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.insert_chart_outlined),
                              title: Text('Sessie $label'),
                              subtitle: Text('${info.chunkCount} chunks · ${info.formattedSize}'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.share, color: Color(0xFF1D3261)),
                                    onPressed: () async {
                                      Navigator.pop(ctx);
                                      final res = await CsvExporter.exportSessionToCsv(info.sessionId);
                                      if (!mounted) return;
                                      final msg = switch (res) {
                                        Success(value: final m) => m,
                                        Failure(exception: final e) => e.toString(),
                                      };
                                      ScaffoldMessenger.of(this.context)
                                          .showSnackBar(SnackBar(content: Text(msg)));
                                    },
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Color(0xFFD0021B)),
                                    onPressed: () async {
                                      await service.deleteSession(info.sessionId);
                                      setSheetState(() => recorded.removeAt(idx));
                                    },
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
