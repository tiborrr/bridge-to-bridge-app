import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'package:bridge_to_bridge_app/main.dart';
import 'package:bridge_to_bridge_app/models/rowing_models.dart';
import 'package:bridge_to_bridge_app/models/trajectory.dart';
import 'package:bridge_to_bridge_app/models/user_models.dart';
import 'package:bridge_to_bridge_app/providers/live_race_provider.dart';
import 'package:bridge_to_bridge_app/repositories/telemetry_repository.dart';
import 'package:bridge_to_bridge_app/repositories/trajectory_repository.dart';
import 'package:bridge_to_bridge_app/screens/live_race_screen.dart';
import 'package:bridge_to_bridge_app/screens/login_screen.dart';
import 'package:bridge_to_bridge_app/screens/profile_screen.dart';
import 'package:bridge_to_bridge_app/screens/rower_live_race_screen.dart';
import 'package:bridge_to_bridge_app/screens/team_management_screen.dart';
import 'package:bridge_to_bridge_app/screens/trajectories_screen.dart';
import 'package:bridge_to_bridge_app/services/api_service.dart';
import 'package:bridge_to_bridge_app/services/data_recording_service.dart';
import 'package:bridge_to_bridge_app/services/location_service.dart';
import 'package:bridge_to_bridge_app/services/user_preferences_service.dart';
import 'package:bridge_to_bridge_app/services/websocket_service.dart';
import 'package:bridge_to_bridge_app/theme.dart';
import 'package:bridge_to_bridge_app/usecases/analyze_telemetry_usecase.dart';
import 'package:bridge_to_bridge_app/utils/result.dart';

class _MockApiService extends Mock implements ApiService {}

class _MockTelemetryRepository extends Mock implements TelemetryRepository {}

class _MockTrajectoryRepository extends Mock implements TrajectoryRepository {}

class _FakeUserPreferencesService extends UserPreferencesService {
  @override
  Future<SavedRowingSetup> load() async => const SavedRowingSetup();
}

class _FakeLocationClient implements LocationClient {
  final StreamController<Position> positionController =
      StreamController<Position>.broadcast();

  final Position initialPosition = Position(
    longitude: 6.1505,
    latitude: 52.2524,
    timestamp: DateTime.utc(2026, 6, 14, 10, 15, 0),
    accuracy: 5.0,
    altitude: 8.0,
    altitudeAccuracy: 5.0,
    heading: 142.0,
    headingAccuracy: 2.0,
    speed: 3.72, // ~13.4 km/u
    speedAccuracy: 0.2,
  );

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position?> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => initialPosition;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      positionController.stream;

  @override
  double distanceBetween(
    double startLat,
    double startLng,
    double endLat,
    double endLng,
  ) => 1250.0;

  Future<void> dispose() => positionController.close();
}

final _deventerTrajectory = Trajectory(
  id: 'traj-deventer',
  name: 'Deventer Brug tot Brug',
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

final _sprintTrajectory = Trajectory(
  id: 'traj-sprint',
  name: 'IJssel Sprint 2km',
  startBridgeName: 'Wilhelminabrug',
  startNorthLat: 52.2561,
  startNorthLng: 6.1430,
  startSouthLat: 52.2550,
  startSouthLng: 6.1470,
  startDirectionBearing: 135.0,
  finishBridgeName: 'A1 Brug',
  finishNorthLat: 52.2410,
  finishNorthLng: 6.1650,
  finishSouthLat: 52.2402,
  finishSouthLng: 6.1685,
  finishDirectionBearing: 145.0,
);

final _sampleTrajectories = [_deventerTrajectory, _sprintTrajectory];

final _sampleLiveTelemetry = LiveTelemetry(
  speedKmh: 13.4,
  strokeRate: 31,
  heartRate: 158,
  distanceKm: 0.92,
  timeLeadSeconds: -4,
  userProgressPercent: 46,
  opponentProgressPercent: 42,
  opponent: TeamInfo(id: 'team-2', name: 'IJsselstroom', boatType: '8+'),
);

final _sampleTeamData = TeamData(
  strokeSpm: 31.0,
  syncScore: 89,
  activeRowers: 8,
  referenceSource: 'stroke',
  rateSource: 'stroke',
  referenceClockUncertaintyMs: 12.0,
  seatPrecisions: [
    SeatPrecision(seat: 8, side: 'port', role: 'stroke', offsetMs: 0, spm: 31.0),
    SeatPrecision(seat: 7, side: 'starboard', role: 'rower', offsetMs: 30, spm: 31.0),
    SeatPrecision(seat: 6, side: 'port', role: 'rower', offsetMs: -115, spm: 30.8),
    SeatPrecision(seat: 5, side: 'starboard', role: 'rower', offsetMs: 55, spm: 31.1),
    SeatPrecision(seat: 4, side: 'port', role: 'rower', offsetMs: 185, spm: 30.5),
    SeatPrecision(seat: 3, side: 'starboard', role: 'rower', offsetMs: -25, spm: 31.0),
    SeatPrecision(seat: 2, side: 'port', role: 'rower', offsetMs: -65, spm: 30.9),
    SeatPrecision(seat: 1, side: 'starboard', role: 'rower', offsetMs: 40, spm: 31.0),
  ],
);

final _sampleBenchmark = TrajectoryBenchmark(
  trajectoryId: 'traj-deventer',
  teamBestTimeSeconds: 272.0,
  teamBestSpeedKmh: 13.6,
  teamBestTeamName: 'Tyr',
  courseRecordTimeSeconds: 264.0,
  courseRecordSpeedKmh: 14.0,
  courseRecordTeamName: 'De IJsselmeesters',
  courseRecordBoatType: 'Kuikensloep',
);

final _sampleHistory = [
  HistorySession(
    id: 'run-1',
    date: DateTime.utc(2026, 6, 14, 10, 0),
    segmentName: 'Deventer Brug tot Brug',
    trajectoryId: 'traj-deventer',
    teamId: 'team-2',
    teamName: 'Tyr',
    boatType: 'Stokvisvaarder',
    timeStr: '04:32.4',
    totalTimeSeconds: 272.4,
    averageSpeedKmh: 13.6,
    averageStrokeRate: 31,
    syncScore: 91,
    windConditions: 'ZW 3 Bft',
    weatherConditions: 'Zonnig',
    isPersonalBest: true,
  ),
  HistorySession(
    id: 'run-2',
    date: DateTime.utc(2026, 6, 10, 19, 15),
    segmentName: 'Deventer Brug tot Brug',
    trajectoryId: 'traj-deventer',
    teamId: 'team-2',
    teamName: 'Tyr',
    boatType: 'Stokvisvaarder',
    timeStr: '04:41.0',
    totalTimeSeconds: 281.0,
    averageSpeedKmh: 13.1,
    averageStrokeRate: 29,
    syncScore: 86,
    windConditions: 'W 4 Bft',
    weatherConditions: 'Halfbewolkt',
  ),
  HistorySession(
    id: 'run-3',
    date: DateTime.utc(2026, 6, 4, 18, 30),
    segmentName: 'IJssel Sprint 2km',
    trajectoryId: 'traj-sprint',
    teamId: 'team-6',
    teamName: 'Freya',
    boatType: 'Kuikensloep',
    timeStr: '09:12.2',
    totalTimeSeconds: 552.2,
    averageSpeedKmh: 12.8,
    averageStrokeRate: 28,
    syncScore: 88,
    isPersonalBest: true,
  ),
];

final _sampleLeaderboard = [
  LeaderboardEntry(
    position: 1,
    team: TeamInfo(id: 'team-1', name: 'De IJsselmeesters', boatType: 'Kuikensloep'),
    windConditions: 'ZW 3 Bft',
    weatherConditions: 'Zonnig',
    timeStr: '04:24.0',
    isMyTeam: false,
    averageSpeedKmh: 14.0,
    averageStrokeRate: 32,
    date: DateTime.utc(2026, 6, 12),
    totalTimeSeconds: 264.0,
    deltaSeconds: 0.0,
  ),
  LeaderboardEntry(
    position: 2,
    team: TeamInfo(
      id: 'team-2',
      name: 'Tyr',
      boatType: 'Stokvisvaarder',
    ),
    windConditions: 'ZW 3 Bft',
    weatherConditions: 'Zonnig',
    timeStr: '04:32.4',
    isMyTeam: true,
    averageSpeedKmh: 13.6,
    averageStrokeRate: 31,
    date: DateTime.utc(2026, 6, 14),
    totalTimeSeconds: 272.4,
    deltaSeconds: 8.4,
  ),
  LeaderboardEntry(
    position: 3,
    team: TeamInfo(id: 'team-3', name: 'Hanzesloep', boatType: 'Stokvisvaarder'),
    windConditions: 'W 2 Bft',
    weatherConditions: 'Halfbewolkt',
    timeStr: '04:39.1',
    isMyTeam: false,
    averageSpeedKmh: 13.2,
    averageStrokeRate: 29,
    date: DateTime.utc(2026, 6, 11),
    totalTimeSeconds: 279.1,
    deltaSeconds: 15.1,
  ),
  LeaderboardEntry(
    position: 4,
    team: TeamInfo(id: 'team-4', name: 'Deventer Kracht', boatType: 'Whaler'),
    windConditions: 'NW 4 Bft',
    weatherConditions: 'Bewolkt',
    timeStr: '04:51.0',
    isMyTeam: false,
    averageSpeedKmh: 12.6,
    averageStrokeRate: 28,
    date: DateTime.utc(2026, 6, 9),
    totalTimeSeconds: 291.0,
    deltaSeconds: 27.0,
  ),
];

final _sampleTeams = [
  TeamModel(id: 'team-2', name: 'Tyr', boatType: 'Stokvisvaarder', myRole: 'leader', memberCount: 4),
  TeamModel(id: 'team-6', name: 'Freya', boatType: 'Kuikensloep', myRole: 'member', memberCount: 2),
];

final _sampleRoster = TeamRoster(
  teamId: 'team-2',
  members: const [
    TeamMemberModel(
      userId: 'user-1',
      name: 'Tibor',
      email: 'tibor@brug-tot-brug.nl',
      role: 'leader',
      preferredPositions: ['Stuur / Coach', 'Slag'],
    ),
    TeamMemberModel(
      userId: 'user-2',
      name: 'Bram de Vries',
      email: 'bram@ijssel.nl',
      role: 'member',
      preferredPositions: ['Slag', 'Bakboord'],
    ),
    TeamMemberModel(
      userId: 'user-3',
      name: 'Sanne Bakker',
      email: 'sanne@ijssel.nl',
      role: 'member',
      preferredPositions: ['Stuurboord'],
    ),
  ],
  pendingInvites: [
    TeamInviteModel(
      id: 'inv-1',
      email: 'nieuw.lid@ijssel.nl',
      role: 'member',
      invitedAt: DateTime.utc(2026, 6, 13),
    ),
  ],
);

final _sampleProfile = UserProfile(
  id: 'user-1',
  keycloakId: 'kc-1',
  email: 'tibor@brug-tot-brug.nl',
  name: 'Tibor',
  preferredPositions: ['Stuur / Coach', 'Slag'],
);

const _deventerLocationMap = {
  'latitude': 52.2524,
  'longitude': 6.1505,
  'timestamp': 1781432100000,
  'accuracy': 5.0,
  'altitude': 8.0,
  'altitude_accuracy': 5.0,
  'heading': 142.0,
  'heading_accuracy': 2.0,
  'speed': 3.72,
  'speed_accuracy': 0.2,
};

late Uint8List _offlineTilePng;
late Directory _tempCacheDir;
HttpOverrides? _previousHttpOverrides;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await _loadFonts();
    _offlineTilePng = await _generateOfflineMapTilePng();
    _tempCacheDir = Directory.systemTemp.createTempSync(
      'b2b_screenshot_cache_',
    );
    _previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = _OfflineTileHttpOverrides(_offlineTilePng);
  });

  tearDownAll(() {
    HttpOverrides.global = _previousHttpOverrides;
    if (_tempCacheDir.existsSync()) {
      _tempCacheDir.deleteSync(recursive: true);
    }
  });

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/geolocator'),
        (call) async => switch (call.method) {
          'isLocationServiceEnabled' => true,
          'checkPermission' || 'requestPermission' => 2, // whileInUse
          _ => _deventerLocationMap,
        },
      )
      ..setMockStreamHandler(
        const EventChannel('flutter.baseflow.com/geolocator_updates'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      )
      ..setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => _tempCacheDir.path,
      );
  });

  _MockApiService buildApiService() {
    final api = _MockApiService();
    when(() => api.isDemoMode).thenReturn(false);
    when(() => api.initAuth()).thenAnswer((_) async => false);
    when(
      () => api.fetchTrajectories(),
    ).thenAnswer((_) async => Success(_sampleTrajectories));
    when(
      () => api.fetchUserProfile(),
    ).thenAnswer((_) async => Success(_sampleProfile));
    when(
      () => api.fetchMyTeams(),
    ).thenAnswer((_) async => Success(_sampleTeams));
    when(
      () => api.fetchTeamRoster(any()),
    ).thenAnswer((_) async => Success(_sampleRoster));
    when(
      () => api.fetchHistory(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        scope: any(named: 'scope'),
      ),
    ).thenAnswer((_) async => Success(_sampleHistory));
    when(
      () => api.fetchLeaderboard(
        trajectoryId: any(named: 'trajectoryId'),
        boatType: any(named: 'boatType'),
      ),
    ).thenAnswer((_) async => Success(_sampleLeaderboard));
    when(
      () => api.fetchLiveDashboard(),
    ).thenAnswer((_) async => Success(_sampleLiveTelemetry));
    return api;
  }

  _MockTelemetryRepository buildTelemetryRepo(
    StreamController<TeamData> teamDataController,
  ) {
    final repo = _MockTelemetryRepository();
    when(() => repo.isDemoMode).thenReturn(false);
    when(() => repo.dataVersion).thenReturn(ValueNotifier<int>(0));
    when(() => repo.loadPendingUploads()).thenAnswer((_) async => []);
    when(() => repo.loadPersonalRowerRuns()).thenAnswer(
      (_) async => [
        PersonalRowerRun(
          id: 'run-1',
          dateUtc: DateTime.utc(2026, 6, 14, 10, 0),
          trajectoryName: 'Deventer Brug tot Brug',
          teamName: 'Tyr',
          seatNumber: 6,
          mountMode: 'oar',
          totalSeconds: 272.4,
          averageSpm: 31.0,
          personalInSyncPercent: 88,
          personalAvgOffsetMs: 42.0,
        ),
        PersonalRowerRun(
          id: 'run-2',
          dateUtc: DateTime.utc(2026, 6, 10, 19, 15),
          trajectoryName: 'Deventer Brug tot Brug',
          teamName: 'Tyr',
          seatNumber: 6,
          mountMode: 'oar',
          totalSeconds: 281.0,
          averageSpm: 29.4,
          personalInSyncPercent: 82,
          personalAvgOffsetMs: 55.0,
        ),
      ],
    );
    when(() => repo.flushPendingUploads()).thenAnswer((_) async => 0);
    when(
      () => repo.getLiveDashboard(),
    ).thenAnswer((_) async => Success(_sampleLiveTelemetry));
    when(
      () => repo.getTrajectoryBenchmark(
        any(),
        teamId: any(named: 'teamId'),
        boatType: any(named: 'boatType'),
      ),
    ).thenAnswer((_) async => Success(_sampleBenchmark));
    when(() => repo.clockUncertaintyMs).thenReturn(14.0);
    when(() => repo.loadActiveRaceSnapshot()).thenAnswer((_) async => null);
    when(
      () => repo.getHistory(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        scope: any(named: 'scope'),
      ),
    ).thenAnswer((_) async => Success(_sampleHistory));
    when(
      () => repo.getLeaderboard(
        trajectoryId: any(named: 'trajectoryId'),
        boatType: any(named: 'boatType'),
      ),
    ).thenAnswer((_) async => Success(_sampleLeaderboard));
    when(() => repo.connectToTeam(any())).thenReturn(null);
    when(() => repo.disconnectTeam()).thenReturn(null);
    when(() => repo.sendTelemetry(any())).thenReturn(null);
    when(() => repo.connectionState).thenReturn(WsConnectionState.connected);
    when(
      () => repo.connectionStateStream,
    ).thenAnswer((_) => Stream.value(WsConnectionState.connected));
    when(
      () => repo.teamDataStream,
    ).thenAnswer((_) => teamDataController.stream);
    return repo;
  }

  _MockTrajectoryRepository buildTrajectoryRepo() {
    final repo = _MockTrajectoryRepository();
    when(
      () => repo.getTrajectories(),
    ).thenAnswer((_) async => Success(_sampleTrajectories));
    return repo;
  }

  Widget wrapWithProviders({
    required Widget child,
    required ApiService apiService,
    required LocationService locationService,
    required TelemetryRepository telemetryRepo,
    required TrajectoryRepository trajectoryRepo,
    required DataRecordingService recordingService,
  }) {
    return MultiProvider(
      providers: [
        Provider<ApiService>.value(value: apiService),
        Provider<UserPreferencesService>(create: (_) => _FakeUserPreferencesService()),
        ChangeNotifierProvider<LocationService>.value(value: locationService),
        Provider<TelemetryRepository>.value(value: telemetryRepo),
        Provider<TrajectoryRepository>.value(value: trajectoryRepo),
        Provider<DataRecordingService>.value(value: recordingService),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: child,
      ),
    );
  }

  Future<void> capturePng(
    WidgetTester tester,
    GlobalKey boundaryKey,
    String fileName,
  ) async {
    await tester.runAsync(() async {
      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/screenshots/$fileName.png');
      await file.create(recursive: true);
      await file.writeAsBytes(byteData!.buffer.asUint8List());
    });
  }

  /// Allows layout overflow stripes to paint into screenshots without aborting
  /// capture during local visual debugging. When `STRICT_LAYOUT=true` is passed
  /// (e.g. in CI), `RenderFlex` overflows fail the test immediately.
  void allowVisualOverflowDuringCapture() {
    const strictLayout = bool.fromEnvironment('STRICT_LAYOUT');
    if (strictLayout) return;

    final originalOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      final isOverflow = details.exceptionAsString().contains(
        'A RenderFlex overflowed by',
      );
      if (!isOverflow) {
        originalOnError?.call(details);
      }
    };
    addTearDown(() {
      FlutterError.onError = originalOnError;
    });
  }

  void configurePhoneViewport(
    WidgetTester tester, {
    Size size = const Size(390, 844),
  }) {
    allowVisualOverflowDuringCapture();
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }

  Future<LiveRaceProvider> createActiveRaceProvider({
    required _MockTelemetryRepository telemetryRepo,
    required LocationService locationService,
    required _FakeLocationClient locationClient,
    required DataRecordingService recordingService,
    required StreamController<UserAccelerometerEvent> accelController,
    required StreamController<GyroscopeEvent> gyroController,
    required StreamController<TeamData> teamDataController,
    bool isSteer = true,
    int? seatNumber,
    String? side,
    bool isStroke = false,
    String mountMode = 'oar',
  }) async {
    await locationService.fetchCurrentLocation();
    final provider = LiveRaceProvider(
      telemetryRepo,
      locationService,
      AnalyzeTelemetryUseCase(),
      recordingService,
      _deventerTrajectory,
      selectedTeam: _sampleTeams.first,
      isSteer: isSteer,
      seatNumber: seatNumber,
      side: side,
      isStroke: isStroke,
      mountMode: mountMode,
      hapticsEnabled: false,
      accelerometerStream: accelController.stream,
      gyroscopeStream: gyroController.stream,
      analysisInterval: null,
    );

    // Populate physically consistent active race metrics (1.21 km course, 580 m remaining -> 52% done).
    provider.raceState = RaceState.racing;
    provider.totalRaceDistance = 1210.0;
    provider.currentDistanceToTarget = 580.0;
    provider.elapsedDuration = const Duration(minutes: 2, seconds: 42, milliseconds: 400);
    provider.benchmark = const TrajectoryBenchmark(
      trajectoryId: 'traj-deventer',
      teamBestTimeSeconds: 318.0,
      teamBestSpeedKmh: 13.7,
      teamBestTeamName: 'Tyr',
      courseRecordTimeSeconds: 304.0,
      courseRecordSpeedKmh: 14.3,
      courseRecordTeamName: 'IJsselster',
      courseRecordBoatType: 'Stokvisvaarder',
    );
    provider.wsConnectionState = WsConnectionState.connected;
    provider.currentMetrics = const TelemetryAnalysisResult(
      spm: 31.0,
      pitch: -14.0,
      roll: 3.0,
    );
    provider.traveledPath.addAll(const [
      LatLng(52.2555, 6.1450),
      LatLng(52.2544, 6.1472),
      LatLng(52.2533, 6.1489),
      LatLng(52.2524, 6.1505),
    ]);
    locationClient.positionController.add(locationClient.initialPosition);
    teamDataController.add(_sampleTeamData);
    return provider;
  }

  testWidgets('01_login', (tester) async {
    configurePhoneViewport(tester);
    final api = buildApiService();
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: wrapWithProviders(
          child: const LoginScreen(),
          apiService: api,
          locationService: locationService,
          telemetryRepo: buildTelemetryRepo(teamData),
          trajectoryRepo: buildTrajectoryRepo(),
          recordingService: DataRecordingService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('BRUG TOT BRUG'), findsOneWidget);
    await capturePng(tester, boundary, '01_login');

    locationService.dispose();
    await locationClient.dispose();
    await teamData.close();
  });

  testWidgets('02_role_selection', (tester) async {
    configurePhoneViewport(tester);
    final api = buildApiService();
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: wrapWithProviders(
          child: const MainNavigationScreen(initialIndex: 0),
          apiService: api,
          locationService: locationService,
          telemetryRepo: buildTelemetryRepo(teamData),
          trajectoryRepo: buildTrajectoryRepo(),
          recordingService: DataRecordingService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kies je rol in de boot'), findsOneWidget);
    await capturePng(tester, boundary, '02_role_selection');

    locationService.dispose();
    await locationClient.dispose();
    await teamData.close();
  });

  testWidgets('03_steer_live_metrics', (tester) async {
    configurePhoneViewport(tester);
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
    );
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: LiveRaceScreen(onStop: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SNELHEID'), findsOneWidget);
    expect(find.text('SLAGTEMPO'), findsOneWidget);
    await capturePng(tester, boundary, '03_steer_live_metrics');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('04_steer_live_map', (tester) async {
    configurePhoneViewport(tester);
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
    );
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: LiveRaceScreen(onStop: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('KAART'));
    await tester.pumpAndSettle();
    // Allow offline map tiles to resolve and paint.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();

    expect(find.text('START'), findsOneWidget);
    expect(find.text('FINISH'), findsOneWidget);
    await capturePng(tester, boundary, '04_steer_live_map');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('03b_steer_live_finished', (tester) async {
    configurePhoneViewport(tester);
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
      isSteer: true,
    );
    provider.raceState = RaceState.finished;
    provider.saveStatus = SessionSaveStatus.saved;
    provider.completedSummary = RaceSummary(
      startTime: DateTime.utc(2026, 6, 14, 10, 0),
      endTime: DateTime.utc(2026, 6, 14, 10, 5, 16),
      totalSeconds: 315.6,
      averageSpeedKmh: 13.8,
      averageStrokeRate: 30.8,
      averageSyncScore: 91,
      deltaVsTargetSeconds: -2.4,
      targetLabel: 'Team PR',
      recordedSessionId: 'session_1234',
      timingSource: 'gate',
      isValidForRanking: true,
      splits: const [
        RaceSplit(distanceMeters: 500, elapsedSeconds: 129.5, speedKmh: 13.9, spm: 31.2),
        RaceSplit(distanceMeters: 1000, elapsedSeconds: 260.4, speedKmh: 13.7, spm: 30.5),
      ],
      trackPoints: 140,
    );
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: LiveRaceScreen(onStop: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('RUN VOLTOOID'), findsOneWidget);
    await capturePng(tester, boundary, '03b_steer_live_finished');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('03c_steer_live_daylight', (tester) async {
    configurePhoneViewport(tester);
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
    );
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: LiveRaceScreen(onStop: () {}, initialDaylightMode: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SNELHEID'), findsOneWidget);
    await capturePng(tester, boundary, '03c_steer_live_daylight');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('03d_steer_live_waiting', (tester) async {
    configurePhoneViewport(tester);
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
    );
    provider.raceState = RaceState.waiting;
    provider.elapsedDuration = Duration.zero;
    provider.currentDistanceToTarget = 185.0;
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: LiveRaceScreen(onStop: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('START NU'), findsOneWidget);
    await capturePng(tester, boundary, '03d_steer_live_waiting');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('05_rower_live', (tester) async {
    configurePhoneViewport(tester);
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
      isSteer: false,
      seatNumber: 6,
      side: 'port',
      isStroke: false,
    );
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: RowerLiveRaceScreen(onStop: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SLAGTEMPO (SPM)'), findsOneWidget);
    await capturePng(tester, boundary, '05_rower_live');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('05b_rower_live_landscape', (tester) async {
    configurePhoneViewport(tester, size: const Size(844, 390));
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
      isSteer: false,
      seatNumber: 6,
      side: 'port',
      isStroke: false,
    );
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: RowerLiveRaceScreen(onStop: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SLAGTEMPO (SPM)'), findsOneWidget);
    await capturePng(tester, boundary, '05b_rower_live_landscape');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('05c_rower_live_daylight', (tester) async {
    configurePhoneViewport(tester);
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
      isSteer: false,
      seatNumber: 6,
      side: 'port',
      isStroke: false,
      mountMode: 'oar',
    );
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: RowerLiveRaceScreen(onStop: () {}, initialDaylightMode: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SLAGTEMPO (SPM)'), findsOneWidget);
    await capturePng(tester, boundary, '05c_rower_live_daylight');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('05d_rower_live_stale_sync', (tester) async {
    configurePhoneViewport(tester);
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final telemetryRepo = buildTelemetryRepo(teamData);
    when(() => telemetryRepo.connectionStateStream)
        .thenAnswer((_) => Stream.value(WsConnectionState.reconnecting));
    final accel = StreamController<UserAccelerometerEvent>.broadcast();
    final gyro = StreamController<GyroscopeEvent>.broadcast();
    final provider = await createActiveRaceProvider(
      telemetryRepo: telemetryRepo,
      locationService: locationService,
      locationClient: locationClient,
      recordingService: DataRecordingService(),
      accelController: accel,
      gyroController: gyro,
      teamDataController: teamData,
      isSteer: false,
      seatNumber: 6,
      side: 'port',
      isStroke: false,
      mountMode: 'oar',
    );
    provider.wsConnectionState = WsConnectionState.reconnecting;
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<LiveRaceProvider>.value(
            value: provider,
            child: RowerLiveRaceScreen(onStop: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SYNC KWIJT'), findsOneWidget);
    await capturePng(tester, boundary, '05d_rower_live_stale_sync');

    provider.dispose();
    locationService.dispose();
    await locationClient.dispose();
    await accel.close();
    await gyro.close();
    await teamData.close();
  });

  testWidgets('06_history', (tester) async {
    configurePhoneViewport(tester);
    final api = buildApiService();
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: wrapWithProviders(
          child: const MainNavigationScreen(initialIndex: 1),
          apiService: api,
          locationService: locationService,
          telemetryRepo: buildTelemetryRepo(teamData),
          trajectoryRepo: buildTrajectoryRepo(),
          recordingService: DataRecordingService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Vorige Runs'), findsOneWidget);
    await capturePng(tester, boundary, '06_history');

    locationService.dispose();
    await locationClient.dispose();
    await teamData.close();
  });

  testWidgets('07_leaderboard', (tester) async {
    configurePhoneViewport(tester);
    final api = buildApiService();
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: wrapWithProviders(
          child: const MainNavigationScreen(initialIndex: 2),
          apiService: api,
          locationService: locationService,
          telemetryRepo: buildTelemetryRepo(teamData),
          trajectoryRepo: buildTrajectoryRepo(),
          recordingService: DataRecordingService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();

    expect(find.text('De IJsselmeesters'), findsOneWidget);
    await capturePng(tester, boundary, '07_leaderboard');

    locationService.dispose();
    await locationClient.dispose();
    await teamData.close();
  });

  testWidgets('08_team_management', (tester) async {
    configurePhoneViewport(tester);
    final api = buildApiService();
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: wrapWithProviders(
          child: const TeamManagementScreen(),
          apiService: api,
          locationService: locationService,
          telemetryRepo: buildTelemetryRepo(teamData),
          trajectoryRepo: buildTrajectoryRepo(),
          recordingService: DataRecordingService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Mijn Teams'), findsOneWidget);
    expect(find.text('Tyr'), findsOneWidget);
    await capturePng(tester, boundary, '08_team_management');

    locationService.dispose();
    await locationClient.dispose();
    await teamData.close();
  });

  testWidgets('09_trajectories', (tester) async {
    configurePhoneViewport(tester);
    final api = buildApiService();
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: wrapWithProviders(
          child: const TrajectoriesScreen(),
          apiService: api,
          locationService: locationService,
          telemetryRepo: buildTelemetryRepo(teamData),
          trajectoryRepo: buildTrajectoryRepo(),
          recordingService: DataRecordingService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Trajecten Beheren'), findsOneWidget);
    expect(find.text('Deventer Brug tot Brug'), findsOneWidget);
    await capturePng(tester, boundary, '09_trajectories');

    locationService.dispose();
    await locationClient.dispose();
    await teamData.close();
  });

  testWidgets('10_profile', (tester) async {
    configurePhoneViewport(tester);
    final api = buildApiService();
    final locationClient = _FakeLocationClient();
    final locationService = LocationService(locationClient: locationClient);
    final teamData = StreamController<TeamData>.broadcast();
    final boundary = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: wrapWithProviders(
          child: const ProfileScreen(),
          apiService: api,
          locationService: locationService,
          telemetryRepo: buildTelemetryRepo(teamData),
          trajectoryRepo: buildTrajectoryRepo(),
          recordingService: DataRecordingService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tibor'), findsOneWidget);
    await capturePng(tester, boundary, '10_profile');

    locationService.dispose();
    await locationClient.dispose();
    await teamData.close();
  });
}

/// Loads bundled icon fonts and Flutter's Material Roboto font files under
/// Roboto, Inter, and all GoogleFonts Inter family variants used by [AppTheme]
/// so text renders crisply instead of Ahem boxes.
Future<void> _loadFonts() async {
  final manifest = json.decode(
    await rootBundle.loadString('FontManifest.json'),
  );
  for (final font in manifest as List) {
    final loader = FontLoader(font['family'] as String);
    for (final file in font['fonts'] as List) {
      loader.addFont(rootBundle.load(file['asset'] as String));
    }
    await loader.load();
  }

  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot == null || flutterRoot.isEmpty) return;

  final fontsDir = Directory('$flutterRoot/bin/cache/artifacts/material_fonts');
  if (!fontsDir.existsSync()) return;

  final robotoFiles = fontsDir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.contains('/Roboto-'))
      .toList();
  if (robotoFiles.isEmpty) return;

  File fontFileFor(String name) => robotoFiles.firstWhere(
    (f) => f.path.endsWith('/$name'),
    orElse: () => robotoFiles.first,
  );

  // Collect font family names referenced by AppTheme (e.g., Inter_regular,
  // Inter_500, Inter_600, Inter_700).
  final families = <String>{'Roboto', 'Inter'};
  final theme = AppTheme.lightTheme.textTheme;
  for (final style in [
    theme.displayLarge,
    theme.displayMedium,
    theme.displaySmall,
    theme.headlineLarge,
    theme.headlineMedium,
    theme.headlineSmall,
    theme.titleLarge,
    theme.titleMedium,
    theme.titleSmall,
    theme.bodyLarge,
    theme.bodyMedium,
    theme.bodySmall,
    theme.labelLarge,
    theme.labelMedium,
    theme.labelSmall,
  ]) {
    if (style?.fontFamily != null) {
      families.add(style!.fontFamily!);
    }
  }

  for (final family in families) {
    final loader = FontLoader(family);
    if (family.contains('700') || family.contains('bold')) {
      loader.addFont(
        fontFileFor('Roboto-Bold.ttf').readAsBytes().then(ByteData.sublistView),
      );
    } else if (family.contains('600') || family.contains('500')) {
      loader.addFont(
        fontFileFor(
          'Roboto-Medium.ttf',
        ).readAsBytes().then(ByteData.sublistView),
      );
    } else if (family.contains('regular') || family.contains('400')) {
      loader.addFont(
        fontFileFor(
          'Roboto-Regular.ttf',
        ).readAsBytes().then(ByteData.sublistView),
      );
    } else {
      for (final file in robotoFiles) {
        loader.addFont(file.readAsBytes().then(ByteData.sublistView));
      }
    }
    await loader.load();
  }
}

/// Draws a subtle offline map canvas tile (256x256 PNG) so flutter_map renders
/// cleanly without hitting external tile servers.
Future<Uint8List> _generateOfflineMapTilePng() async {
  const size = 256.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));

  canvas.drawRect(
    const Rect.fromLTWH(0, 0, size, size),
    Paint()..color = const Color(0xFFE6ECF2),
  );
  final gridPaint = Paint()
    ..color = const Color(0xFFD5DFE9)
    ..strokeWidth = 1.0;
  for (double p = 0; p < size; p += 64) {
    canvas.drawLine(Offset(p, 0), Offset(p, size), gridPaint);
    canvas.drawLine(Offset(0, p), Offset(size, p), gridPaint);
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(size.toInt(), size.toInt());
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  return byteData!.buffer.asUint8List();
}

class _OfflineTileHttpOverrides extends HttpOverrides {
  final Uint8List tileBytes;
  _OfflineTileHttpOverrides(this.tileBytes);

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _OfflineTileHttpClient(tileBytes);
}

class _OfflineTileHttpClient implements HttpClient {
  final Uint8List tileBytes;
  _OfflineTileHttpClient(this.tileBytes);

  @override
  bool autoUncompress = true;

  @override
  Duration? connectionTimeout;

  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  int? maxConnectionsPerHost;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _OfflineTileHttpRequest(url, tileBytes);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _OfflineTileHttpRequest(url, tileBytes);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _OfflineTileHttpRequest implements HttpClientRequest {
  @override
  final Uri uri;
  final Uint8List tileBytes;

  _OfflineTileHttpRequest(this.uri, this.tileBytes);

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  bool persistentConnection = true;

  @override
  int contentLength = 0;

  @override
  Future<HttpClientResponse> close() async =>
      _OfflineTileHttpResponse(tileBytes);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _OfflineTileHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final Uint8List tileBytes;
  _OfflineTileHttpResponse(this.tileBytes);

  @override
  int get statusCode => HttpStatus.ok;

  @override
  String get reasonPhrase => 'OK';

  @override
  int get contentLength => tileBytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  bool get persistentConnection => false;

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  HttpHeaders get headers => _FakeHttpHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(tileBytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _values = {'content-type': ['image/png']};

  @override
  List<String>? operator [](String name) => _values[name.toLowerCase()];

  @override
  String? value(String name) => _values[name.toLowerCase()]?.first;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = [value.toString()];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _values.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _values.forEach(action);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
