import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/rowing_models.dart';
import '../models/trajectory.dart';
import '../repositories/telemetry_repository.dart';
import '../services/api_service.dart';
import '../services/location_service.dart';
import '../utils/result.dart';
import '../widgets/app_drawer.dart';
import '../widgets/trajectory_map_preview.dart';

class LeaderboardScreen extends StatefulWidget {
  const LeaderboardScreen({super.key});

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  late final TelemetryRepository _telemetryRepository;
  late final ApiService _apiService;

  bool _isLoading = true;
  String? _error;

  List<Trajectory> _trajectories = [];
  Trajectory? _selectedTrajectory;
  List<LeaderboardEntry> _allEntries = [];
  String? _selectedBoatType;
  Set<String> _myTeamIds = {};

  @override
  void initState() {
    super.initState();
    _telemetryRepository = context.read<TelemetryRepository>();
    _apiService = context.read<ApiService>();
    try {
      _telemetryRepository.dataVersion.addListener(_onDataVersionChanged);
    } catch (_) {}
    _loadData();
  }

  @override
  void dispose() {
    try {
      _telemetryRepository.dataVersion.removeListener(_onDataVersionChanged);
    } catch (_) {}
    super.dispose();
  }

  void _onDataVersionChanged() {
    if (mounted) _fetchLeaderboardForSelected();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final teamsFuture = _apiService.fetchMyTeams();
      final trajResult = await _apiService.fetchTrajectories();
      final teamsResult = await teamsFuture;

      if (teamsResult case Success(value: final myTeams)) {
        _myTeamIds = myTeams.map((t) => t.id).toSet();
      }

      if (trajResult is Failure<List<Trajectory>, Exception>) {
        if (!mounted) return;
        setState(() {
          _error = 'Fout bij ophalen trajecten: ${trajResult.exception}';
          _isLoading = false;
        });
        return;
      }

      _trajectories = (trajResult as Success<List<Trajectory>, Exception>).value;
      if (_trajectories.isEmpty) {
        if (!mounted) return;
        setState(() {
          _error = 'Geen trajecten gevonden.';
          _isLoading = false;
        });
        return;
      }

      Trajectory closest = _selectedTrajectory != null
          ? (_trajectories.where((t) => t.id == _selectedTrajectory!.id).firstOrNull ??
              _trajectories.first)
          : _trajectories.first;

      if (!mounted) return;

      if (_selectedTrajectory == null) {
        try {
          final locService = context.read<LocationService>();
          double? lat;
          double? lng;

          if (locService.currentLocation != null) {
            lat = locService.currentLocation!.latitude;
            lng = locService.currentLocation!.longitude;
          } else {
            final permission = await Geolocator.checkPermission();
            if (permission == LocationPermission.always ||
                permission == LocationPermission.whileInUse) {
              final position = await Geolocator.getLastKnownPosition();
              if (position != null) {
                lat = position.latitude;
                lng = position.longitude;
              } else {
                final pos = await Geolocator.getCurrentPosition(
                  locationSettings: const LocationSettings(
                    accuracy: LocationAccuracy.low,
                    timeLimit: Duration(seconds: 3),
                  ),
                );
                lat = pos.latitude;
                lng = pos.longitude;
              }
            }
          }

          if (lat != null && lng != null) {
            double minDistance = double.infinity;
            for (final traj in _trajectories) {
              final dist = Geolocator.distanceBetween(
                lat,
                lng,
                traj.startNorthLat,
                traj.startNorthLng,
              );
              if (dist < minDistance) {
                minDistance = dist;
                closest = traj;
              }
            }
          }
        } catch (_) {}
      }

      _selectedTrajectory = closest;
      await _fetchLeaderboardForSelected();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Kon ranglijst niet laden: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _fetchLeaderboardForSelected() async {
    if (_selectedTrajectory == null) return;

    setState(() => _isLoading = true);
    final result = await _telemetryRepository.getLeaderboard(
      trajectoryId: _selectedTrajectory!.id,
    );

    if (mounted) {
      setState(() {
        switch (result) {
          case Success(value: final list):
            _allEntries = list;
            _error = null;
          case Failure(exception: final e):
            _error = 'Fout bij ophalen ranglijst: $e';
        }
        _isLoading = false;
      });
    }
  }

  List<String> get _availableBoatTypes {
    final set = _allEntries.map((e) => e.team.boatType).where((b) => b.isNotEmpty).toSet().toList();
    set.sort();
    return set;
  }

  List<LeaderboardEntry> get _filteredEntries {
    if (_selectedBoatType == null) return _allEntries;
    final matching = _allEntries.where((e) => e.team.boatType == _selectedBoatType).toList();
    if (matching.isEmpty) return matching;
    final classLeaderTime = matching.first.totalTimeSeconds;
    return List.generate(matching.length, (i) {
      final e = matching[i];
      final classDelta = (classLeaderTime != null && e.totalTimeSeconds != null)
          ? (e.totalTimeSeconds! - classLeaderTime)
          : (i == 0 ? 0.0 : e.deltaSeconds);
      return LeaderboardEntry(
        position: i + 1,
        team: e.team,
        windConditions: e.windConditions,
        weatherConditions: e.weatherConditions,
        timeStr: e.timeStr,
        isMyTeam: e.isMyTeam,
        averageSpeedKmh: e.averageSpeedKmh,
        averageStrokeRate: e.averageStrokeRate,
        date: e.date,
        totalTimeSeconds: e.totalTimeSeconds,
        deltaSeconds: classDelta,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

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
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu, color: Color(0xFF1D3261)),
              onPressed: () => Scaffold.of(context).openEndDrawer(),
            ),
          ),
        ],
      ),
      endDrawer: const AppDrawer(),
      body: _buildBody(textTheme),
    );
  }

  Widget _buildBody(TextTheme textTheme) {
    if (_isLoading && _trajectories.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _trajectories.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 48, color: Color(0xFF717C96)),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _loadData,
                icon: const Icon(Icons.refresh),
                label: const Text('Opnieuw proberen'),
              ),
            ],
          ),
        ),
      );
    }

    final filtered = _filteredEntries;
    final boatTypes = _availableBoatTypes;

    return RefreshIndicator(
      onRefresh: _loadData,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_selectedTrajectory != null)
                    TrajectoryMapPreview(
                      key: ValueKey(_selectedTrajectory!.id),
                      trajectory: _selectedTrajectory!,
                      height: 170,
                    ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFD9DADB)),
                      color: Colors.white,
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<Trajectory>(
                        value: _selectedTrajectory,
                        isExpanded: true,
                        icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF1D3261)),
                        items: _trajectories.map((traj) {
                          return DropdownMenuItem(
                            value: traj,
                            child: Text(
                              '${traj.name} · ${traj.formattedDistance}',
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodyLarge?.copyWith(
                                color: const Color(0xFF1A1C1C),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          );
                        }).toList(),
                        onChanged: (Trajectory? newValue) {
                          if (newValue != null && newValue.id != _selectedTrajectory?.id) {
                            setState(() {
                              _selectedTrajectory = newValue;
                              _selectedBoatType = null;
                            });
                            _fetchLeaderboardForSelected();
                          }
                        },
                      ),
                    ),
                  ),
                  if (boatTypes.length > 1) ...[
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: const Text('Alle klassen'),
                              selected: _selectedBoatType == null,
                              onSelected: (_) => setState(() => _selectedBoatType = null),
                            ),
                          ),
                          ...boatTypes.map(
                            (b) => Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(b),
                                selected: _selectedBoatType == b,
                                onSelected: (_) => setState(() => _selectedBoatType = b),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20.0),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: Color(0xFFD9DADB))),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 40,
                      child: Text(
                        'POS',
                        textAlign: TextAlign.center,
                        style: textTheme.labelSmall?.copyWith(
                          color: const Color(0xFF5C5F60),
                          letterSpacing: 1.0,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'TEAM / SLOEP',
                        style: textTheme.labelSmall?.copyWith(
                          color: const Color(0xFF5C5F60),
                          letterSpacing: 1.0,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Text(
                      'TIJD',
                      style: textTheme.labelSmall?.copyWith(
                        color: const Color(0xFF5C5F60),
                        letterSpacing: 1.0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_isLoading)
            const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            SliverFillRemaining(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _fetchLeaderboardForSelected,
                      child: const Text('Opnieuw proberen'),
                    ),
                  ],
                ),
              ),
            )
          else if (filtered.isEmpty)
            SliverFillRemaining(
              child: Center(
                child: Text(
                  'Nog geen resultaten voor dit traject.',
                  style: textTheme.bodyLarge?.copyWith(color: const Color(0xFF5C5F60)),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20.0),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    return _buildLeaderboardRow(filtered[index], index + 1, textTheme);
                  },
                  childCount: filtered.length,
                ),
              ),
            ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 24.0)),
        ],
      ),
    );
  }

  Widget _buildLeaderboardRow(LeaderboardEntry entry, int displayPos, TextTheme textTheme) {
    final isTop = displayPos == 1;
    final isUserTeam = entry.isMyTeam || _myTeamIds.contains(entry.team.id);
    final backgroundColor = isUserTeam ? const Color(0xFFEDF7F1) : Colors.white;
    final hasWind = entry.windConditions.isNotEmpty && entry.windConditions != 'Onbekend';
    final hasWeather = entry.weatherConditions.isNotEmpty && entry.weatherConditions != 'Onbekend';

    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        border: const Border(bottom: BorderSide(color: Color(0xFFD9DADB))),
      ),
      child: Stack(
        children: [
          if (isUserTeam)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 4,
              child: Container(color: const Color(0xFF27AE60)),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 14.0),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Center(
                    child: isTop
                        ? const Icon(Icons.emoji_events, color: Color(0xFFC9915D), size: 28)
                        : Text(
                            displayPos.toString(),
                            style: textTheme.titleMedium?.copyWith(
                              color: isUserTeam ? const Color(0xFF021C4B) : const Color(0xFF5C5F60),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              entry.team.name,
                              style: textTheme.titleMedium?.copyWith(
                                color: const Color(0xFF1A1C1C),
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isUserTeam)
                            Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFF27AE60),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'JOUW TEAM',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          entry.team.boatType,
                          if (entry.averageSpeedKmh != null)
                            '${entry.averageSpeedKmh!.toStringAsFixed(1)} km/u',
                          if (entry.averageStrokeRate != null) '${entry.averageStrokeRate} s/m',
                        ].join(' · '),
                        style: const TextStyle(color: Color(0xFF5C5F60), fontSize: 12),
                      ),
                      if (hasWind || hasWeather || entry.date != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (hasWind) entry.windConditions,
                            if (hasWeather) entry.weatherConditions,
                            if (entry.date != null) DateFormat('d MMM').format(entry.date!.toLocal()),
                          ].join(' · '),
                          style: const TextStyle(color: Color(0xFF717C96), fontSize: 11),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      entry.timeStr,
                      style: textTheme.titleMedium?.copyWith(
                        color: isTop || isUserTeam
                            ? const Color(0xFF1D3261)
                            : const Color(0xFF44464F),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (entry.deltaSeconds != null && entry.deltaSeconds! > 0.05)
                      Text(
                        '+${entry.deltaSeconds!.toStringAsFixed(1)}s',
                        style: const TextStyle(
                          color: Color(0xFF717C96),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
