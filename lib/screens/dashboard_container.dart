import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../models/trajectory.dart';
import '../models/user_models.dart';
import '../providers/live_race_provider.dart';
import '../repositories/telemetry_repository.dart';
import '../repositories/trajectory_repository.dart';
import '../services/api_service.dart';
import '../services/data_recording_service.dart';
import '../services/location_service.dart';
import '../services/user_preferences_service.dart';
import '../usecases/analyze_telemetry_usecase.dart';
import '../utils/catch_rotation_calculator.dart';
import '../utils/result.dart';
import '../widgets/app_drawer.dart';
import 'live_race_screen.dart';
import 'rower_live_race_screen.dart';

class DashboardContainer extends StatefulWidget {
  final ValueChanged<bool>? onHideNavBar;

  const DashboardContainer({super.key, this.onHideNavBar});

  @override
  State<DashboardContainer> createState() => _DashboardContainerState();
}

class _DashboardContainerState extends State<DashboardContainer> {
  static final Trajectory gpxDefaultTrajectory = Trajectory(
    id: 'gpx-deventer',
    name: 'Deventer Brug tot Brug (GPX Sim)',
    startBridgeName: 'Wilhelminabrug',
    startNorthLat: 52.2561,
    startNorthLng: 6.1430,
    startSouthLat: 52.2550,
    startSouthLng: 6.1470,
    startDirectionBearing: 135.0,
    finishBridgeName: 'Spoorfietsbrug',
    finishNorthLat: 52.2490,
    finishNorthLng: 6.1570,
    finishSouthLat: 52.2485,
    finishSouthLng: 6.1605,
    finishDirectionBearing: 135.0,
  );

  String? _selectedRole; // 'stuur', 'coach', or 'roeier'
  int _seatNumber = 4;
  String _side = 'port';
  bool _isStroke = false;
  String _mountMode = 'hull'; // 'oar' or 'hull'
  bool _hapticsEnabled = true;
  double? _calPitch;
  double? _calRoll;
  int? _calAxis;
  double? _calPolarity;

  Trajectory? _selectedTrajectory;
  List<Trajectory> _trajectories = [];

  TeamModel? _selectedTeam;
  bool _isSoloMode = false;
  List<TeamModel> _teams = [];

  bool _isLoading = true;
  String? _loadWarning;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    final trajRepo = context.read<TrajectoryRepository>();
    final apiService = context.read<ApiService>();
    final telemetryRepo = context.read<TelemetryRepository>();
    final prefsService = context.read<UserPreferencesService>();

    // Flush any queued offline race uploads opportunistically
    telemetryRepo.flushPendingUploads().catchError((_) => 0);

    final savedSetup = await prefsService.load();
    final trajFuture = trajRepo.getTrajectories();
    final teamsFuture = apiService.fetchMyTeams();
    final profileFuture = apiService.fetchUserProfile();

    final trajResult = await trajFuture;
    final teamsResult = await teamsFuture;
    final profileResult = await profileFuture;

    if (!mounted) return;

    // Seed rower preferences from saved setup; only default to Slag if user profile explicitly prefers Slag
    var seat = savedSetup.seatNumber;
    var side = savedSetup.side;
    var isStroke = savedSetup.isStroke;
    if (!savedSetup.hasSavedRowerSeat) {
      if (profileResult case Success(value: final profile)) {
        if (profile.preferredPositions.contains('Stuurboord') &&
            !profile.preferredPositions.contains('Bakboord')) {
          side = 'starboard';
        }
        if (profile.preferredPositions.contains('Slag')) {
          isStroke = true;
          seat = 8;
        } else {
          isStroke = false;
          seat = 4;
        }
      }
    }

    final warnings = <String>[];
    List<Trajectory> loadedTrajectories = [];
    switch (trajResult) {
      case Success(value: final data):
        loadedTrajectories = data;
        if (data.isNotEmpty) {
          prefsService.cacheTrajectories(data);
        }
      case Failure(exception: final e):
        debugPrint('Fout bij laden trajecten in dashboard: $e');
        final cached = await prefsService.loadCachedTrajectories();
        if (cached.isNotEmpty) {
          loadedTrajectories = cached;
          warnings.add('Offline — opgeslagen trajecten geladen.');
        } else {
          warnings.add('Trajecten konden niet geladen worden (standaard GPX-traject actief).');
        }
    }
    if (loadedTrajectories.isEmpty) {
      loadedTrajectories = [gpxDefaultTrajectory];
    }

    List<TeamModel> loadedTeams = [];
    switch (teamsResult) {
      case Success(value: final teams):
        loadedTeams = teams;
        if (teams.isNotEmpty) {
          prefsService.cacheTeams(teams);
        }
      case Failure(exception: final e):
        debugPrint('Fout bij laden teams in dashboard: $e');
        final cached = await prefsService.loadCachedTeams();
        if (cached.isNotEmpty) {
          loadedTeams = cached;
          warnings.add('Offline — opgeslagen teams geladen.');
        } else {
          warnings.add('Teams konden niet geladen worden (Solo-modus actief).');
        }
    }

    if (!mounted) return;
    setState(() {
      _seatNumber = seat;
      _side = side;
      _isStroke = isStroke;
      _mountMode = savedSetup.mountMode;
      _hapticsEnabled = savedSetup.hapticsEnabled;
      _calPitch = savedSetup.calibratedPitchOffset;
      _calRoll = savedSetup.calibratedRollOffset;
      _calAxis = savedSetup.calibratedAxis;
      _calPolarity = savedSetup.calibratedPolarity;

      _trajectories = loadedTrajectories;
      _selectedTrajectory = _trajectories
              .where((t) => t.id == savedSetup.trajectoryId)
              .firstOrNull ??
          _trajectories.first;

      _teams = loadedTeams;
      if (_teams.isNotEmpty) {
        _selectedTeam =
            _teams.where((t) => t.id == savedSetup.teamId).firstOrNull ?? _teams.first;
        _isSoloMode = false;
      } else {
        _selectedTeam = null;
        _isSoloMode = true;
      }

      _loadWarning = warnings.isEmpty ? null : warnings.join(' ');
      _isLoading = false;
    });

    if (_trajectories.length > 1 && savedSetup.trajectoryId == null) {
      _sortTrajectoriesByLocation(_trajectories);
    }
  }

  Future<void> _sortTrajectoriesByLocation(List<Trajectory> list) async {
    try {
      Position? pos;
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.whileInUse || perm == LocationPermission.always) {
        pos = await Geolocator.getLastKnownPosition();
        pos ??= await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.low,
            timeLimit: Duration(seconds: 3),
          ),
        );
      } else {
        return;
      }

      if (mounted) {
        final userLatLng = LatLng(pos.latitude, pos.longitude);
        const distance = Distance();
        setState(() {
          _trajectories.sort((a, b) {
            final distA = distance.as(LengthUnit.Meter, userLatLng, a.startCenter);
            final distB = distance.as(LengthUnit.Meter, userLatLng, b.startCenter);
            return distA.compareTo(distB);
          });
          if (_trajectories.isNotEmpty) {
            _selectedTrajectory = _trajectories.first;
          }
        });
      }
    } catch (_) {
      // Leave default order if GPS lookup fails
    }
  }

  Future<void> _setRole(String role) async {
    final prefs = context.read<UserPreferencesService>();
    await prefs.saveRole(role);
    if (_selectedTrajectory != null) {
      await prefs.saveTrajectoryId(_selectedTrajectory!.id);
    }
    await prefs.saveTeamId(_isSoloMode ? null : _selectedTeam?.id);

    widget.onHideNavBar?.call(true);

    // Keep screen awake on water and unlock Portrait + Landscape for both roles.
    try {
      await WakelockPlus.enable();
    } catch (_) {}
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    if (!mounted) return;
    setState(() {
      _selectedRole = role;
    });
  }

  Future<void> _promptRowerDetails() async {
    final maxSeats = _selectedTeam != null
        ? SloopBoatTypes.defaultSeatsFor(_selectedTeam!.boatType)
        : 8;
    int selectedSeat = _seatNumber.clamp(1, maxSeats);
    String selectedSide = _side;
    bool selectedIsStroke = _isStroke;
    String selectedMount = _mountMode;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFD9DADB),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Jouw Plek in de Sloep',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF021C4B),
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Kies je bank',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF5C5F60),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: List.generate(maxSeats, (i) {
                        final seat = i + 1;
                        final isSelected = seat == selectedSeat;
                        return SizedBox(
                          width: (MediaQuery.of(ctx).size.width - 64) / 4,
                          height: 48,
                          child: ElevatedButton(
                            onPressed: () {
                              setSheetState(() {
                                selectedSeat = seat;
                                selectedSide = seat.isEven ? 'port' : 'starboard';
                                selectedIsStroke = seat == maxSeats;
                              });
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  isSelected ? const Color(0xFF021C4B) : const Color(0xFFF3F4F6),
                              foregroundColor: isSelected ? Colors.white : const Color(0xFF1A1C1C),
                              elevation: 0,
                              padding: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color: isSelected
                                      ? const Color(0xFF021C4B)
                                      : const Color(0xFFD9DADB),
                                ),
                              ),
                            ),
                            child: Text(
                              'Bank $seat',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Boord (kant van je riem)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF5C5F60),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _sideToggleButton(
                            label: 'Bakboord',
                            subtitle: 'Rood',
                            color: const Color(0xFFD0021B),
                            selected: selectedSide == 'port',
                            onTap: () => setSheetState(() => selectedSide = 'port'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _sideToggleButton(
                            label: 'Stuurboord',
                            subtitle: 'Groen',
                            color: const Color(0xFF047857),
                            selected: selectedSide == 'starboard',
                            onTap: () => setSheetState(() => selectedSide = 'starboard'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Telefoon-montage (bepaalt beschikbare sensordata)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF5C5F60),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _mountToggleButton(
                            label: 'Bank / Boord',
                            subtitle: 'Alleen slagtempo (SPM)',
                            icon: Icons.directions_boat,
                            selected: selectedMount == 'hull',
                            onTap: () => setSheetState(() => selectedMount = 'hull'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _mountToggleButton(
                            label: 'Op de Riem',
                            subtitle: 'SPM + inpik-sync (beta)',
                            icon: Icons.rowing,
                            selected: selectedMount == 'oar',
                            onTap: () => setSheetState(() => selectedMount = 'oar'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Ik zit op Slag (tempo-aangever)',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      subtitle: const Text(
                        'Teamgenoten synchroniseren hun inpik op jouw slagtempo',
                        style: TextStyle(fontSize: 12, color: Color(0xFF5C5F60)),
                      ),
                      value: selectedIsStroke,
                      activeThumbColor: const Color(0xFF047857),
                      onChanged: (v) => setSheetState(() => selectedIsStroke = v),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.pop(ctx, true),
                        icon: const Icon(Icons.rowing, color: Colors.white),
                        label: const Text(
                          'Start Roeierscherm',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF047857),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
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

    if (confirmed == true && mounted) {
      final prefs = context.read<UserPreferencesService>();
      _seatNumber = selectedSeat;
      _side = selectedSide;
      _isStroke = selectedIsStroke;
      _mountMode = selectedMount;
      await prefs.saveRowerSetup(
            seatNumber: _seatNumber,
            side: _side,
            isStroke: _isStroke,
            mountMode: _mountMode,
          );
      // Reload calibration specifically for the newly selected mount mode!
      final cal = await prefs.loadCalibrationForMount(_mountMode);
      _calPitch = cal.pitch;
      _calRoll = cal.roll;
      _calAxis = cal.axis;
      _calPolarity = cal.polarity;
      await _setRole('roeier');
    }
  }

  Widget _mountToggleButton({
    required String label,
    required String subtitle,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    const accent = Color(0xFF021C4B);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.1) : const Color(0xFFF9F9F9),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? accent : const Color(0xFFD9DADB),
            width: selected ? 2.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: selected ? accent : const Color(0xFF5C5F60)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: selected ? accent : const Color(0xFF1A1C1C),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 11, color: Color(0xFF5C5F60)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sideToggleButton({
    required String label,
    required String subtitle,
    required Color color,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.14) : const Color(0xFFF9F9F9),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? color : const Color(0xFFD9DADB),
            width: selected ? 2.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: selected ? color : const Color(0xFF1A1C1C),
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 11, color: Color(0xFF5C5F60)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _clearRole() async {
    final prefsService = context.read<UserPreferencesService>();
    widget.onHideNavBar?.call(false);
    try {
      await WakelockPlus.disable();
    } catch (_) {}
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    // Reload mount-specific calibration & haptics prefs saved during the live session
    try {
      final saved = await prefsService.load();
      _hapticsEnabled = saved.hapticsEnabled;
      final cal = await prefsService.loadCalibrationForMount(_mountMode);
      _calPitch = cal.pitch;
      _calRoll = cal.roll;
      _calAxis = cal.axis;
      _calPolarity = cal.polarity;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _selectedRole = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_selectedRole == null || _selectedTrajectory == null) {
      return _buildRoleSelectionScreen();
    }

    return ChangeNotifierProvider(
      create: (context) => LiveRaceProvider(
        context.read<TelemetryRepository>(),
        context.read<LocationService>(),
        AnalyzeTelemetryUseCase(),
        context.read<DataRecordingService>(),
        _selectedTrajectory!,
        selectedTeam: _isSoloMode ? null : _selectedTeam,
        isSoloMode: _isSoloMode,
        isSteer: _selectedRole == 'stuur' || _selectedRole == 'coach',
        isCoachOnly: _selectedRole == 'coach',
        seatNumber: _selectedRole == 'roeier' ? _seatNumber : null,
        side: _selectedRole == 'roeier' ? _side : null,
        isStroke: _selectedRole == 'roeier' ? _isStroke : false,
        mountMode: _mountMode,
        hapticsEnabled: _hapticsEnabled,
        initialPitchOffset: _calPitch,
        initialRollOffset: _calRoll,
        initialLockedAxis: (_calAxis != null && _calPolarity != null)
            ? LockedAxisCalibration(axis: _calAxis!, polarity: _calPolarity!)
            : null,
      ),
      child: (_selectedRole == 'stuur' || _selectedRole == 'coach')
          ? LiveRaceScreen(onStop: _clearRole)
          : RowerLiveRaceScreen(onStop: _clearRole),
    );
  }

  Widget _buildRoleSelectionScreen() {
    final textTheme = Theme.of(context).textTheme;
    final locationService = context.watch<LocationService>();
    final apiService = context.read<ApiService>();

    return Scaffold(
      backgroundColor: const Color(0xFFF9F9F9),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF9F9F9),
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
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadInitialData,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  20,
                  20,
                  locationService.isSimulationMode ? 170 : 28,
                ),
                children: [
                  if (_loadWarning != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFD0021B)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, color: Color(0xFFD0021B), size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _loadWarning!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF991B1B),
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _loadInitialData,
                            child: const Text(
                              'Opnieuw',
                              style: TextStyle(
                                color: Color(0xFF991B1B),
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  if (apiService.isDemoMode)
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF3E0),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFF2994A)),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.science_outlined, color: Color(0xFFD97706), size: 20),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Demo-modus actief — voorbeeldteams en GPX-simulatie beschikbaar.',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF92400E),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // 1. Team Selector
                  Text(
                    'TEAM / SLOEP',
                    style: textTheme.labelSmall?.copyWith(
                      color: const Color(0xFF5C5F60),
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFD9DADB)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _isSoloMode ? '__solo__' : (_selectedTeam?.id ?? '__solo__'),
                        items: [
                          ..._teams.map((t) => DropdownMenuItem(
                                value: t.id,
                                child: Text(
                                  '${t.name} (${t.boatType})',
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                              )),
                          const DropdownMenuItem(
                            value: '__solo__',
                            child: Text(
                              'Solo / Vrije Training (lokaal)',
                              style: TextStyle(color: Color(0xFF5C5F60)),
                            ),
                          ),
                        ],
                        onChanged: (val) {
                          setState(() {
                            if (val == '__solo__' || val == null) {
                              _isSoloMode = true;
                              _selectedTeam = null;
                            } else {
                              _isSoloMode = false;
                              _selectedTeam = _teams.where((t) => t.id == val).firstOrNull;
                            }
                          });
                        },
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // 2. Trajectory Selector
                  Text(
                    'TRAJECT',
                    style: textTheme.labelSmall?.copyWith(
                      color: const Color(0xFF5C5F60),
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFD9DADB)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<Trajectory>(
                        isExpanded: true,
                        value: _selectedTrajectory,
                        items: _trajectories.map((traj) {
                          return DropdownMenuItem(
                            value: traj,
                            child: Text(
                              '${traj.name} · ${traj.formattedDistance}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          setState(() => _selectedTrajectory = val);
                        },
                      ),
                    ),
                  ),
                  if (_selectedTrajectory != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, left: 4),
                      child: Row(
                        children: [
                          Text(
                            _selectedTrajectory!.startBridgeName,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF5C5F60)),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 6),
                            child: Icon(Icons.arrow_forward, size: 13, color: Color(0xFF5C5F60)),
                          ),
                          Flexible(
                            child: Text(
                              _selectedTrajectory!.finishBridgeName,
                              style: const TextStyle(fontSize: 12, color: Color(0xFF5C5F60)),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),

                  const SizedBox(height: 24),

                  // 3. Role Selection
                  Text(
                    'Kies je rol in de boot',
                    style: textTheme.titleLarge?.copyWith(
                      color: const Color(0xFF021C4B),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildRoleCard(
                    title: 'Stuur (Hoofdopname)',
                    description:
                        'Tijd, snelheid (/500m), voorsprong t.o.v. PR, live rivierkaart, crew-sync en officiële teamopname.',
                    icon: Icons.explore,
                    accentColor: const Color(0xFF021C4B),
                    onTap: _selectedTrajectory == null ? () {} : () => _setRole('stuur'),
                  ),
                  const SizedBox(height: 12),
                  _buildRoleCard(
                    title: 'Roeier',
                    description:
                        'Staand & liggend scherm. Groot slagtempo (SPM), live sync met Slag en kanteldata.',
                    subtitleBadge:
                        'Laatst: Bank ${_seatNumber.clamp(1, _selectedTeam != null ? SloopBoatTypes.defaultSeatsFor(_selectedTeam!.boatType) : 8)} · ${_side == "port" ? "Bakboord" : "Stuurboord"}${_isStroke ? " (Slag)" : ""} · ${_mountMode == "oar" ? "Riem" : "Boot"}',
                    icon: Icons.rowing,
                    accentColor: const Color(0xFF047857),
                    onTap: _selectedTrajectory == null ? () {} : _promptRowerDetails,
                  ),
                  const SizedBox(height: 12),
                  _buildRoleCard(
                    title: 'Coach (Meekijken)',
                    description:
                        'Volg live crew-sync, slagtempo en kaart vanaf de kant of volgboot zonder dubbele opnames.',
                    icon: Icons.visibility_outlined,
                    accentColor: const Color(0xFF1D4ED8),
                    onTap: _selectedTrajectory == null ? () {} : () => _setRole('coach'),
                  ),

                  // 4. GPX Simulation Toggle
                  _buildSimulationToggle(locationService),
                ],
              ),
            ),
    );
  }

  Widget _buildSimulationToggle(LocationService locationService) {
    final isSim = locationService.isSimulationMode;
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isSim ? const Color(0xFFFFF3E0) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSim ? const Color(0xFFF2994A) : const Color(0xFFD9DADB),
          width: isSim ? 2 : 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isSim ? const Color(0xFFF2994A) : const Color(0xFFF5F5F5),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.gps_fixed,
              color: isSim ? Colors.white : const Color(0xFF5C5F60),
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'GPX Replay Simulatie',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                Text(
                  'Simuleer GPS + crew-sync op de IJssel in Deventer',
                  style: TextStyle(color: Color(0xFF5C5F60), fontSize: 12),
                ),
              ],
            ),
          ),
          Switch(
            value: isSim,
            activeThumbColor: const Color(0xFFF2994A),
            onChanged: (val) {
              if (val) {
                locationService.enableGpxSimulation(assetPath: 'assets/gpx/bridge_to_bridge.gpx');
              } else {
                locationService.disableGpxSimulation();
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildRoleCard({
    required String title,
    required String description,
    String? subtitleBadge,
    required IconData icon,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFD9DADB)),
      ),
      color: Colors.white,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18.0),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: accentColor, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF021C4B),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF5C5F60),
                      ),
                    ),
                    if (subtitleBadge != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        subtitleBadge,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: accentColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios, size: 16, color: Color(0xFF717C96)),
            ],
          ),
        ),
      ),
    );
  }
}
