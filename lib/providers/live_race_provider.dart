import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../models/rowing_models.dart';
import '../models/trajectory.dart';
import '../models/user_models.dart';
import '../repositories/telemetry_repository.dart';
import '../services/data_recording_service.dart';
import '../services/location_service.dart';
import '../services/user_preferences_service.dart';
import '../services/websocket_service.dart';
import '../usecases/analyze_telemetry_usecase.dart';
import '../utils/catch_rotation_calculator.dart';
import '../utils/csv_exporter.dart';
import '../utils/result.dart';
import '../utils/stroke_rate_calculator.dart';

enum BenchmarkTarget {
  teamPr,
  courseRecord,
  none,
}

enum SessionSaveStatus {
  idle,
  saving,
  saved,
  failed,
  localOnly,
  simulatedOnly,
  managedBySteer,
}

class CalibrationOutcome {
  final bool success;
  final String message;

  const CalibrationOutcome({required this.success, required this.message});
}

class RaceSummary {
  final DateTime startTime;
  final DateTime endTime;
  final double totalSeconds;
  final double? averageSpeedKmh;
  final double? averageStrokeRate;
  final int? averageSyncScore;
  final double? personalAvgOffsetMs;
  final int? personalInSyncPercent;
  final double? deltaVsTargetSeconds;
  final String? targetLabel;
  final String? recordedSessionId;
  final String? savedSessionId;
  final String clientSessionId;
  final String timingSource; // 'gate', 'manual', 'partial', 'simulated'
  final bool isValidForRanking;
  final List<RaceSplit> splits;
  final int trackPoints;
  final String? windConditions;
  final String? weatherConditions;
  final String? notes;

  const RaceSummary({
    required this.startTime,
    required this.endTime,
    required this.totalSeconds,
    this.averageSpeedKmh,
    this.averageStrokeRate,
    this.averageSyncScore,
    this.personalAvgOffsetMs,
    this.personalInSyncPercent,
    this.deltaVsTargetSeconds,
    this.targetLabel,
    this.recordedSessionId,
    this.savedSessionId,
    this.clientSessionId = '',
    this.timingSource = 'gate',
    this.isValidForRanking = true,
    this.splits = const [],
    this.trackPoints = 0,
    this.windConditions,
    this.weatherConditions,
    this.notes,
  });

  bool get isSimulated => timingSource == 'simulated';

  RaceSummary copyWith({
    String? savedSessionId,
    String? windConditions,
    String? weatherConditions,
    String? notes,
  }) {
    return RaceSummary(
      startTime: startTime,
      endTime: endTime,
      totalSeconds: totalSeconds,
      averageSpeedKmh: averageSpeedKmh,
      averageStrokeRate: averageStrokeRate,
      averageSyncScore: averageSyncScore,
      personalAvgOffsetMs: personalAvgOffsetMs,
      personalInSyncPercent: personalInSyncPercent,
      deltaVsTargetSeconds: deltaVsTargetSeconds,
      targetLabel: targetLabel,
      recordedSessionId: recordedSessionId,
      savedSessionId: savedSessionId ?? this.savedSessionId,
      clientSessionId: clientSessionId,
      timingSource: timingSource,
      isValidForRanking: isValidForRanking,
      splits: splits,
      trackPoints: trackPoints,
      windConditions: windConditions ?? this.windConditions,
      weatherConditions: weatherConditions ?? this.weatherConditions,
      notes: notes ?? this.notes,
    );
  }

  String get formattedTime {
    final mins = totalSeconds ~/ 60;
    final secs = totalSeconds % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toStringAsFixed(1).padLeft(4, '0')}';
  }

  String get pacePer500m {
    final speed = averageSpeedKmh;
    if (speed == null || speed <= 0.1) return '--:--';
    final secondsPer500m = 1800.0 / speed;
    final mins = secondsPer500m ~/ 60;
    final secs = (secondsPer500m % 60).round();
    if (secs == 60) return '${mins + 1}:00';
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }
}

class LiveRaceProvider extends ChangeNotifier {
  static const int _crewSyncStaleSeconds = 4;
  static const int _gpsStaleSeconds = 5;
  static const int _steerStaleSeconds = 8;
  static const double _maxOwnClockUncertaintyMs = 50.0;
  static const double _maxCombinedClockUncertaintyMs = 80.0;
  static const int _sensorBufferMaxAgeMs = 7500;
  static const int _sensorBufferHardCap = 4000;

  final TelemetryRepository _telemetryRepository;
  final LocationService _locationService;
  final AnalyzeTelemetryUseCase _analyzeUseCase;
  final DataRecordingService _dataRecordingService;
  final Trajectory selectedTrajectory;
  final TeamModel? selectedTeam;
  final bool isSoloMode;
  final bool isSteer;
  final bool isCoachOnly;
  final int? seatNumber;
  final String? side;
  final bool isStroke;
  final Duration? analysisInterval;
  final bool enableSimulatedCrew;
  final DateTime Function() _now;

  String mountMode; // 'oar' or 'hull'
  bool hapticsEnabled;

  LiveRaceProvider(
    this._telemetryRepository,
    this._locationService,
    this._analyzeUseCase,
    this._dataRecordingService,
    this.selectedTrajectory, {
    this.selectedTeam,
    this.isSoloMode = false,
    bool? isSteer,
    this.isCoachOnly = false,
    this.seatNumber,
    this.side,
    bool? isStroke,
    this.mountMode = 'hull',
    this.hapticsEnabled = true,
    double? initialPitchOffset,
    double? initialRollOffset,
    LockedAxisCalibration? initialLockedAxis,
    this.analysisInterval = const Duration(milliseconds: 1000),
    this.enableSimulatedCrew = true,
    DateTime Function()? clock,
    Stream<UserAccelerometerEvent>? accelerometerStream,
    Stream<AccelerometerEvent>? rawAccelerometerStream,
    Stream<GyroscopeEvent>? gyroscopeStream,
    bool autoStart = true,
  })  : isSteer = isSteer ?? (seatNumber == null),
        isStroke = isStroke ?? (seatNumber == 8),
        _now = clock ?? DateTime.now {
    if (initialPitchOffset != null && initialRollOffset != null) {
      _pitchOffset = initialPitchOffset;
      _rollOffset = initialRollOffset;
      isCalibrated = true;
    }
    _lockedAxis = initialLockedAxis;
    if (autoStart) {
      _init(
        accelerometerStream: accelerometerStream,
        rawAccelerometerStream: rawAccelerometerStream,
        gyroscopeStream: gyroscopeStream,
      );
    }
  }

  Future<Result<LiveTelemetry, Exception>>? liveTelemetryFuture;

  final List<AccelerometerData> _accelBuffer = [];
  final List<AccelerometerData> _rawAccelBuffer = [];
  final List<GyroscopeData> _gyroBuffer = [];
  final List<double> _recentSpeedsKmh = [];
  final List<double> _raceSpeedSamples = [];
  final List<double> _raceSpmSamples = [];
  final List<int> _raceSyncSamples = [];
  final List<double> _myAbsOffsetSamples = [];
  final List<RaceSplit> _raceSplits = [];
  int _myInSyncSamples = 0;
  int _nextSplitMeters = 500;
  int _splitIntervalMeters = 500;

  StreamSubscription<UserAccelerometerEvent>? _accelSubscription;
  StreamSubscription<AccelerometerEvent>? _rawAccelSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroSubscription;
  StreamSubscription<RaceState>? _raceStateSubscription;
  StreamSubscription<double?>? _distanceSubscription;
  StreamSubscription<TeamData>? _teamDataSubscription;
  StreamSubscription<WsConnectionState>? _wsStateSubscription;
  StreamSubscription<int>? _gpxProgressSubscription;

  Timer? _analysisTimer;
  Timer? _stopwatchTimer;
  Timer? _freshnessTimer;
  Timer? _simTelemetryTimer;

  TelemetryAnalysisResult? currentMetrics;
  double? _smoothedSpm;

  double _pitchOffset = 0.0;
  double _rollOffset = 0.0;
  LockedAxisCalibration? _lockedAxis;
  int _consecutiveValidSpmWindows = 0;
  int _axisRemountMismatchWindows = 0;
  double _lastRawAccelX = 0.0;
  bool isCalibrated = false;
  DateTime? lastCalibratedAt;
  int? _lastSentCatchTimeMs;
  DateTime? _lastHapticCueAt;

  /// Infers current landscape direction from gravity (handling iOS vs Android axis polarity)
  /// so orientation lock never flips 180°.
  String get preferredLandscapeAxis {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return _lastRawAccelX > 3.0 ? 'landscapeRight' : 'landscapeLeft';
    }
    return _lastRawAccelX < -3.0 ? 'landscapeRight' : 'landscapeLeft';
  }

  void _savePersonalRowerRunSafely(PersonalRowerRun run) {
    try {
      final Future<void> future = _telemetryRepository.savePersonalRowerRun(run);
      unawaited(future.catchError((_) {}));
    } catch (_) {}
  }

  RaceState raceState = RaceState.waiting;
  Trajectory? currentTrajectory;
  TrajectoryBenchmark? benchmark;
  BenchmarkTarget benchmarkTarget = BenchmarkTarget.teamPr;

  double? currentDistanceToTarget;
  double? initialDistanceToStart;
  double? totalRaceDistance;
  TeamData? currentTeamData;
  WsConnectionState wsConnectionState = WsConnectionState.disconnected;

  DateTime? _lastTeamDataAt;
  DateTime? _lastSteerBoatStatusAt;
  int? _lastSeenBoatStatusUpdatedAtMs;
  int? _lastSeenBoatStatusSequence;
  int? _lastSeenResetSequence;
  String? _activeBoatRunId;
  final Set<String> _completedBoatRunIds = {};
  final Set<String> _cancelledBoatRunIds = {};
  String? _steerConfirmedSavedSessionId;
  int _localBoatStatusSequence = 0;

  DateTime? _raceStartTime;
  DateTime? _capturedManualFinishAt;
  bool _startedByGate = false;
  bool _isResumingRecoveredRace = false;
  DateTime? _gpxRaceStartTimestamp;
  DateTime? _latestGpxTimestamp;
  Duration elapsedDuration = Duration.zero;
  String _currentClientSessionId = '';

  SessionSaveStatus saveStatus = SessionSaveStatus.idle;
  String? saveError;
  RaceSummary? completedSummary;
  String? lastRecordedSessionId;
  bool isUpdatingMetadata = false;
  ActiveRaceSnapshot? recoverableRaceSnapshot;

  String? _pendingWindConditions;
  String? _pendingWeatherConditions;
  String? _pendingNotes;

  final List<LatLng> traveledPath = [];
  final List<TrackPoint> raceTrackPoints = [];
  int _simTick = 0;
  bool _disposed = false;

  Position? get currentPosition => _locationService.lastPosition;
  double get currentHeading => _locationService.currentHeading;
  GpsStatus get gpsStatus => _locationService.gpsStatus;
  double? get gpsAccuracyMeters => _locationService.gpsAccuracyMeters;
  String? get gpsErrorMessage => _locationService.gpsErrorMessage;
  bool get isSimulationMode => _locationService.isSimulationMode;
  String get activeTeamName => selectedTeam?.name ?? (isSoloMode ? 'Solo Training' : 'Team');
  List<RaceSplit> get currentSplits => List.unmodifiable(_raceSplits);

  /// True when the phone is mounted on the oar (required for individual catch timing & tilt).
  bool get isOarMount => mountMode == 'oar';

  /// True when GPS has not received a fresh fix within [_gpsStaleSeconds].
  bool get isGpsStale {
    if (isSimulationMode) return false;
    final last = _locationService.lastFixReceivedAt;
    if (last == null) return false;
    return DateTime.now().difference(last).inSeconds > _gpsStaleSeconds;
  }

  /// True once at least one crew sync update has arrived in this session.
  bool get hasReceivedCrewData => _lastTeamDataAt != null;

  /// True when team crew-sync updates have expired (> 4s old) or socket dropped AFTER connecting.
  bool get isCrewSyncStale {
    if (isSimulationMode || isSoloMode) return false;
    if (wsConnectionState == WsConnectionState.reconnecting ||
        wsConnectionState == WsConnectionState.disconnected) {
      return _lastTeamDataAt != null || wsConnectionState == WsConnectionState.reconnecting;
    }
    final last = _lastTeamDataAt;
    if (last == null) return false; // Still waiting at dock for first crew packet
    return DateTime.now().difference(last).inSeconds > _crewSyncStaleSeconds;
  }

  /// NTP one-way clock uncertainty in ms (null if no pong received yet).
  double? get clockUncertaintyMs {
    if (isSimulationMode) return 8.0;
    try {
      return _telemetryRepository.clockUncertaintyMs;
    } catch (_) {
      return null;
    }
  }

  /// Reference (Slag) phone's NTP one-way clock uncertainty in ms.
  double? get referenceClockUncertaintyMs =>
      isSimulationMode ? 8.0 : currentTeamData?.referenceClockUncertaintyMs;

  /// True when individual catch timing is physically & network-timing trustworthy
  /// (both own clock uncertainty <= 50ms, reference clock uncertainty present & <= 50ms,
  /// and combined own+Slag uncertainty <= 80ms).
  bool get isCatchSyncReliable {
    if (!isOarMount) return false;
    if (isSimulationMode) return true;
    final ownUnc = clockUncertaintyMs;
    if (ownUnc == null || ownUnc > _maxOwnClockUncertaintyMs) return false;
    final refUnc = referenceClockUncertaintyMs;
    // If crew data has a catch reference, require that reference's clock to also be synced!
    if (currentTeamData != null && currentTeamData!.seatPrecisions.isNotEmpty) {
      if (refUnc == null ||
          refUnc > _maxOwnClockUncertaintyMs ||
          (ownUnc + refUnc) > _maxCombinedClockUncertaintyMs) {
        return false;
      }
    }
    return true;
  }

  /// True when a Steer phone in the same boat has recently broadcast a live `boat_status`.
  bool get isSteerConnected {
    if (isSimulationMode) return true;
    final status = currentTeamData?.boatStatus;
    if (status == null || !status.steerConnected) return false;
    if (_lastSteerBoatStatusAt == null) return false;
    return DateTime.now().difference(_lastSteerBoatStatusAt!).inSeconds <= _steerStaleSeconds;
  }

  /// True when this device is allowed to send canonical `boat_status` and auto-save for the team.
  bool get isCanonicalRecorder => isSteer && !isCoachOnly;

  /// Seat numbers currently claimed by > 1 connected rower socket.
  List<int> get seatConflicts => isCrewSyncStale ? const [] : (currentTeamData?.seatConflicts ?? const []);

  bool get hasMySeatConflict => seatNumber != null && seatConflicts.contains(seatNumber);

  /// Smoothed live speed in km/h (expires to 0.0 when GPS goes stale).
  double get currentSpeedKmh {
    if (isGpsStale) {
      if (!isSteer && isSteerConnected && currentTeamData?.boatStatus?.speedKmh != null) {
        return currentTeamData!.boatStatus!.speedKmh!;
      }
      return 0.0;
    }
    if (_recentSpeedsKmh.isNotEmpty) {
      final sum = _recentSpeedsKmh.reduce((a, b) => a + b);
      return sum / _recentSpeedsKmh.length;
    }
    final local = _locationService.currentSpeedKmh;
    if (local > 0) return local;
    if (!isSteer && isSteerConnected && currentTeamData?.boatStatus?.speedKmh != null) {
      return currentTeamData!.boatStatus!.speedKmh!;
    }
    return 0.0;
  }

  /// Live pace per 500 meters (e.g. `2:24`) or `--:--` when stationary/stale.
  String get currentPacePer500mText {
    final speed = currentSpeedKmh;
    if (speed < 1.0) return '--:--';
    final secondsPer500m = 1800.0 / speed;
    final mins = secondsPer500m ~/ 60;
    final secs = (secondsPer500m % 60).round();
    if (secs == 60) return '${mins + 1}:00';
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  /// Primary SPM to display:
  /// - Steer/Coach: prefers Slag's live SPM from crew WebSocket (when fresh).
  /// - Rower: strictly prefers own IMU SPM (never silently falls back to stale crew data).
  double? get displaySpm {
    if (isSteer) {
      if (!isCrewSyncStale && currentTeamData != null && currentTeamData!.strokeSpm > 0) {
        return currentTeamData!.strokeSpm;
      }
      return _smoothedSpm ?? currentMetrics?.spm;
    }
    return _smoothedSpm ?? currentMetrics?.spm;
  }

  double? get strokeTargetSpm =>
      (!isCrewSyncStale && currentTeamData != null && currentTeamData!.strokeSpm > 0)
          ? currentTeamData!.strokeSpm
          : null;

  /// Human-readable label for the crew reference rate ("SLAG" vs "GEM. PLOEG").
  String get referenceRateLabel {
    final rateSrc = currentTeamData?.rateSource;
    if (rateSrc == 'average') return 'GEM. PLOEG';
    if (rateSrc == 'stroke') return 'SLAG';
    if (currentTeamData?.referenceSource == 'median') return 'GEM. PLOEG';
    return 'SLAG';
  }

  /// Live crew sync score (null when stale or fewer than 2 active rowers with valid catches).
  int? get crewSyncScore {
    if (isCrewSyncStale || currentTeamData == null) return null;
    if (currentTeamData!.activeRowers < 2) return null;
    return currentTeamData!.syncScore;
  }

  SeatPrecision? get mySeatPrecision {
    if (isCrewSyncStale || seatNumber == null || currentTeamData == null) return null;
    for (final p in currentTeamData!.seatPrecisions) {
      if (p.seat == seatNumber) return p;
    }
    return null;
  }

  double? get averageRaceSpeedKmh {
    if (_raceSpeedSamples.isEmpty) {
      final cur = currentSpeedKmh;
      return cur > 0.5 ? cur : null;
    }
    return _raceSpeedSamples.reduce((a, b) => a + b) / _raceSpeedSamples.length;
  }

  double? get averageRaceStrokeRate {
    if (_raceSpmSamples.isEmpty) return displaySpm;
    return _raceSpmSamples.reduce((a, b) => a + b) / _raceSpmSamples.length;
  }

  int? get averageRaceSyncScore {
    if (_raceSyncSamples.isEmpty) return crewSyncScore;
    final sum = _raceSyncSamples.reduce((a, b) => a + b);
    return (sum / _raceSyncSamples.length).round();
  }

  String get formattedElapsedTime {
    final totalSecs = elapsedDuration.inSeconds;
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  String get formattedElapsedTimeTenths {
    final totalTenths = elapsedDuration.inMilliseconds ~/ 100;
    final mins = totalTenths ~/ 600;
    final secs = (totalTenths % 600) ~/ 10;
    final tenths = totalTenths % 10;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}.$tenths';
  }

  double? get activeTargetTimeSeconds {
    if (benchmark == null) return null;
    switch (benchmarkTarget) {
      case BenchmarkTarget.teamPr:
        return benchmark!.teamBestTimeSeconds ?? benchmark!.courseRecordTimeSeconds;
      case BenchmarkTarget.courseRecord:
        return benchmark!.courseRecordTimeSeconds ?? benchmark!.teamBestTimeSeconds;
      case BenchmarkTarget.none:
        return null;
    }
  }

  String get activeTargetLabel {
    if (benchmark == null || benchmarkTarget == BenchmarkTarget.none) return 'Geen doel';
    if (benchmarkTarget == BenchmarkTarget.teamPr && benchmark!.hasTeamPr) {
      return 'Team PR';
    }
    if (benchmark!.hasCourseRecord) {
      final boatClass = benchmark!.courseRecordBoatType;
      return (boatClass != null && boatClass.isNotEmpty) ? 'Record ($boatClass)' : 'Baanrecord';
    }
    return 'Geen doel';
  }

  /// Lead/lag vs target in whole seconds (negative = ahead, positive = behind).
  /// Returns `null` during waiting or the first 5% of the course to avoid noisy "-0 sec" jitter.
  int? get liveLeadLagSeconds {
    final targetSec = activeTargetTimeSeconds;
    if (targetSec == null || targetSec <= 0) return null;
    if (raceState == RaceState.waiting) return null;
    final prog = progressPercent;
    if (prog < 0.05) return null;
    final expectedSec = targetSec * prog;
    final actualSec = elapsedDuration.inMilliseconds / 1000.0;
    return (actualSec - expectedSec).round();
  }

  String get targetLabel {
    if (raceState == RaceState.waiting) return 'TOT AAN DE START';
    if (raceState == RaceState.racing) return 'TOT AAN DE FINISH';
    return 'RACE VOLTOOID';
  }

  String get distanceText {
    if (currentDistanceToTarget == null) return '--';
    if (currentDistanceToTarget! >= 1000) {
      return '${(currentDistanceToTarget! / 1000).toStringAsFixed(2)} km';
    }
    return '${currentDistanceToTarget!.toStringAsFixed(0)} m';
  }

  double get progressPercent {
    if (raceState == RaceState.finished) return 1.0;
    if (currentDistanceToTarget == null) return 0.0;

    if (raceState == RaceState.waiting) {
      if (initialDistanceToStart == null || initialDistanceToStart! == 0) return 0.0;
      final progress = 1.0 - (currentDistanceToTarget! / initialDistanceToStart!);
      return progress.clamp(0.0, 1.0);
    } else if (raceState == RaceState.racing) {
      if (totalRaceDistance == null || totalRaceDistance! == 0) return 0.0;
      final progress = 1.0 - (currentDistanceToTarget! / totalRaceDistance!);
      return progress.clamp(0.0, 1.0);
    }
    return 0.0;
  }

  void setMountMode(String nextMode) {
    if (mountMode == nextMode) return;
    mountMode = nextMode;
    _lockedAxis = null;
    _safeNotify();
  }

  void setHapticsEnabled(bool enabled) {
    hapticsEnabled = enabled;
    _safeNotify();
  }

  void cycleBenchmarkTarget() {
    switch (benchmarkTarget) {
      case BenchmarkTarget.teamPr:
        benchmarkTarget = BenchmarkTarget.courseRecord;
      case BenchmarkTarget.courseRecord:
        benchmarkTarget = BenchmarkTarget.none;
      case BenchmarkTarget.none:
        benchmarkTarget = BenchmarkTarget.teamPr;
    }
    notifyListeners();
  }

  void _init({
    Stream<UserAccelerometerEvent>? accelerometerStream,
    Stream<AccelerometerEvent>? rawAccelerometerStream,
    Stream<GyroscopeEvent>? gyroscopeStream,
  }) {
    _loadBenchmark();
    _checkCrashRecoverySnapshot();
    _startSensors(
      accelerometerStream: accelerometerStream,
      rawAccelerometerStream: rawAccelerometerStream,
      gyroscopeStream: gyroscopeStream,
    );

    if (analysisInterval != null) {
      _analysisTimer = Timer.periodic(analysisInterval!, (_) {
        analyzeData();
      });
    }

    // Periodic freshness tick ensures stale GPS speed & expired crew sync visibly gray out
    // even when no new packets arrive, and auto-rescues a finished run if Stuur went silent.
    if (analysisInterval != null) {
      _freshnessTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (isGpsStale && _recentSpeedsKmh.isNotEmpty) {
          _recentSpeedsKmh.clear();
        }
        _maybeRescueManagedBySteerRun();
        _safeNotify();
      });
    }

    raceState = _locationService.currentState;
    currentTrajectory = selectedTrajectory;
    totalRaceDistance = selectedTrajectory.distanceMeters;
    _splitIntervalMeters = (totalRaceDistance ?? 2000) < 1800 ? 250 : 500;
    _nextSplitMeters = _splitIntervalMeters;

    _locationService.startTracking([selectedTrajectory]);
    _locationService.addListener(_onLocationServiceChanged);

    _raceStateSubscription = _locationService.raceStateStream.listen(_handleRaceStateChange);

    _distanceSubscription = _locationService.distanceToTargetStream.listen((distance) {
      currentDistanceToTarget = distance;
      if (raceState == RaceState.waiting && initialDistanceToStart == null && distance != null) {
        initialDistanceToStart = distance;
      }
      if (raceState == RaceState.racing) {
        _checkSplitRecording();
      }
      _safeNotify();
    });

    _attachGpxSimulationHooks();

    if (!isSoloMode) {
      final wsTeamId = selectedTeam?.id ?? 'team_brug_tot_brug';
      _telemetryRepository.connectToTeam(wsTeamId);
      try {
        _wsStateSubscription = _telemetryRepository.connectionStateStream.listen((state) {
          if (!isSimulationMode) {
            final prev = wsConnectionState;
            wsConnectionState = state;
            if (prev != WsConnectionState.connected && state == WsConnectionState.connected) {
              // Opportunistically flush any queued offline runs once connectivity returns!
              try {
                final fut = _telemetryRepository.flushPendingUploads();
                unawaited(fut.catchError((_) => 0));
              } catch (_) {}
            }
            _safeNotify();
          }
        });
      } catch (_) {}
      _teamDataSubscription = _telemetryRepository.teamDataStream.listen(_handleTeamData);
    }
  }

  Future<void> _checkCrashRecoverySnapshot() async {
    try {
      final snap = await _telemetryRepository.loadActiveRaceSnapshot();
      if (_disposed || snap == null) return;
      if (snap.trajectoryId == selectedTrajectory.id && raceState == RaceState.waiting) {
        recoverableRaceSnapshot = snap;
        _safeNotify();
      }
    } catch (_) {}
  }

  /// Restores an interrupted race after an OS kill/crash WITHOUT wiping recovered start time,
  /// clientSessionId, or splits when `_locationService.manualStart` fires its async state event.
  void resumeRecoveredRace() {
    final snap = recoverableRaceSnapshot;
    if (snap == null) return;
    recoverableRaceSnapshot = null;
    _isResumingRecoveredRace = true;
    _currentClientSessionId = snap.clientSessionId;
    _activeBoatRunId = snap.clientSessionId;
    _raceStartTime = snap.startTimeUtc.toLocal();
    _startedByGate = snap.timingSource == 'gate';
    _raceSplits
      ..clear()
      ..addAll(snap.splits);
    elapsedDuration = DateTime.now().difference(_raceStartTime!);
    if (elapsedDuration.isNegative) elapsedDuration = Duration.zero;
    if (_raceSplits.isNotEmpty) {
      _nextSplitMeters = _raceSplits.last.distanceMeters + _splitIntervalMeters;
    }
    _locationService.manualStart(selectedTrajectory);
    _safeNotify();
  }

  Future<void> dismissRecoveredRace() async {
    recoverableRaceSnapshot = null;
    try {
      await _telemetryRepository.clearActiveRaceSnapshot();
    } catch (_) {}
    _safeNotify();
  }

  void _triggerHaptic({bool heavy = false}) {
    if (!hapticsEnabled) return;
    try {
      if (heavy) {
        unawaited(HapticFeedback.heavyImpact());
      } else {
        unawaited(HapticFeedback.mediumImpact());
      }
    } catch (_) {}
  }

  void _handleTeamData(TeamData data) {
    currentTeamData = data;
    _lastTeamDataAt = DateTime.now();

    if (raceState == RaceState.racing) {
      if (data.syncScore != null && data.activeRowers >= 2) {
        _raceSyncSamples.add(data.syncScore!);
      }
      // Record Slag's actual stroke rate for Steer's team summary (never Steer's own phone).
      if (isSteer && data.strokeSpm > 0) {
        _raceSpmSamples.add(data.strokeSpm);
      }
    }

    // Track personal rower timing accuracy (only when oar-mounted & clock-synced!)
    if (!isSteer && !isStroke && raceState == RaceState.racing && isCatchSyncReliable) {
      final mine = mySeatPrecision;
      if (mine != null && mine.offsetMs != null) {
        final absMs = mine.offsetMs!.abs();
        _myAbsOffsetSamples.add(absMs);
        if (absMs <= 80) {
          _myInSyncSamples++;
        } else {
          // Optional subtle haptic nudge when noticeably off-rhythm (throttled to 1 per 4s)
          final now = DateTime.now();
          if (absMs >= 130 &&
              (_lastHapticCueAt == null || now.difference(_lastHapticCueAt!).inSeconds >= 4)) {
            _lastHapticCueAt = now;
            _triggerHaptic(heavy: false);
          }
        }
      }
    }

    // Multi-device boat sync: Rowers/Coaches follow live (non-stale) boat_status from Stuur.
    final status = data.boatStatus;
    if (!isCanonicalRecorder && status != null) {
      final bool isFreshStatus = status.steerConnected &&
          ((status.updatedAtMs == null && status.sequence == null) ||
              (status.updatedAtMs != null && status.updatedAtMs != _lastSeenBoatStatusUpdatedAtMs) ||
              (status.sequence != null && status.sequence != _lastSeenBoatStatusSequence));

      if (status.savedSessionId != null &&
          status.savedSessionId!.isNotEmpty &&
          ((status.runId != null && status.runId == _currentClientSessionId) ||
              (status.runId == null && _currentClientSessionId.isEmpty))) {
        _steerConfirmedSavedSessionId = status.savedSessionId;
      }
      if (status.cancelledRunId != null && status.cancelledRunId!.isNotEmpty) {
        _cancelledBoatRunIds.add(status.cancelledRunId!);
      }

      // If Steer disconnected OR moved onto a different run AFTER rower finished as managedBySteer,
      // automatically rescue-upload under the run's clientSessionId!
      if (!status.steerConnected ||
          (status.runId != null &&
              completedSummary != null &&
              status.runId != completedSummary!.clientSessionId)) {
        _maybeRescueManagedBySteerRun();
      }

      if (isFreshStatus) {
        _lastSteerBoatStatusAt = DateTime.now();
        if (status.updatedAtMs != null) {
          _lastSeenBoatStatusUpdatedAtMs = status.updatedAtMs;
        }
        if (status.sequence != null) {
          _lastSeenBoatStatusSequence = status.sequence;
        }

        final incomingRunId =
            (status.runId != null && status.runId!.isNotEmpty) ? status.runId : null;
        final bool isCancelledByPersistentReset = raceState == RaceState.racing &&
            (status.isReset ||
                (status.cancelledRunId != null &&
                    _activeBoatRunId != null &&
                    status.cancelledRunId == _activeBoatRunId) ||
                (status.resetSequence != null &&
                    _lastSeenResetSequence != null &&
                    status.resetSequence! > _lastSeenResetSequence! &&
                    status.raceState == 'waiting'));

        if (status.resetSequence != null) {
          _lastSeenResetSequence = status.resetSequence;
        }

        final bool isRunCompletedOrCancelled = incomingRunId != null &&
            (_completedBoatRunIds.contains(incomingRunId) ||
                _cancelledBoatRunIds.contains(incomingRunId));
        final bool isDistinctNewRun =
            incomingRunId != null && incomingRunId != _activeBoatRunId && !isRunCompletedOrCancelled;

        if (isCancelledByPersistentReset) {
          // Explicit or persistent "Valse start / Reset" from Stuur — cleanly reset crew without saving!
          _resetLocalRaceMetrics();
          _locationService.resetRaceState();
        } else if (status.raceState == 'racing') {
          if (raceState == RaceState.waiting) {
            // Never restart a run the rower already finished (e.g. tapped NIEUWE RUN before stern crossed)!
            if (!isRunCompletedOrCancelled) {
              if (incomingRunId != null) {
                _activeBoatRunId = incomingRunId;
                _currentClientSessionId = incomingRunId;
              }
              _startedByGate = status.startedByGate;
              _locationService.manualStart(selectedTrajectory);
              // Re-apply Steer's run_id & gate flag after async _onRaceStarted
              if (incomingRunId != null) {
                _currentClientSessionId = incomingRunId;
                _activeBoatRunId = incomingRunId;
              }
              _startedByGate = status.startedByGate;
            }
          } else if (raceState == RaceState.finished && isDistinctNewRun) {
            // Genuine Run 2 started by Stuur (distinct runId, NOT a same-run frame after bow finished early!)
            _resetLocalRaceMetrics();
            _locationService.resetRaceState();
            _activeBoatRunId = incomingRunId;
            _currentClientSessionId = incomingRunId;
            _startedByGate = status.startedByGate;
            _locationService.manualStart(selectedTrajectory);
          } else if (raceState == RaceState.racing &&
              incomingRunId != null &&
              !isRunCompletedOrCancelled) {
            // Adopt Steer's canonical run_id & gate-start status so Steer-drop fallbacks deduplicate!
            _activeBoatRunId = incomingRunId;
            _currentClientSessionId = incomingRunId;
            if (status.startedByGate) _startedByGate = true;
          }
        } else if (status.raceState == 'finished' && raceState == RaceState.racing) {
          // Only finish the rower's active race if the finished frame belongs to THIS run (not an old Run 1)!
          final bool matchesActiveRun =
              incomingRunId == null || _activeBoatRunId == null || incomingRunId == _activeBoatRunId;
          if (matchesActiveRun) {
            if (incomingRunId != null) {
              _completedBoatRunIds.add(incomingRunId);
            }
            _locationService.manualFinish();
          }
        }

        if (currentDistanceToTarget == null && status.distanceToTargetMeters != null) {
          currentDistanceToTarget = status.distanceToTargetMeters;
        }

        // Keep rower elapsed timer tightly aligned (within 1.0s) with fresh Steer frames for the active run.
        if (status.elapsedSeconds != null &&
            raceState == RaceState.racing &&
            !isRunCompletedOrCancelled) {
          final steerDur = Duration(milliseconds: (status.elapsedSeconds! * 1000).round());
          final driftMs = (steerDur.inMilliseconds - elapsedDuration.inMilliseconds).abs();
          if (driftMs > 1000) {
            elapsedDuration = steerDur;
            _raceStartTime = DateTime.now().subtract(steerDur);
          }
        }
      }
    }

    _safeNotify();
  }

  bool _isSteerTrackingRun(String clientSessionId) {
    if (!isSteerConnected) return false;
    final steerRunId = currentTeamData?.boatStatus?.runId;
    if (steerRunId == null || steerRunId.isEmpty) return true;
    return steerRunId == clientSessionId;
  }

  /// Automatically rescues a finished team run if Stuur vanished or is tracking a different run
  /// before confirming a server save for this run.
  void _maybeRescueManagedBySteerRun() {
    if (isSteer || isSimulationMode || isSoloMode) return;
    if (raceState != RaceState.finished || completedSummary == null) return;
    if (saveStatus != SessionSaveStatus.managedBySteer) return;
    if (_steerConfirmedSavedSessionId != null) return;
    if (!_isSteerTrackingRun(completedSummary!.clientSessionId)) {
      unawaited(_persistSummary(completedSummary!));
    }
  }

  Future<void> _loadBenchmark() async {
    try {
      final result = await _telemetryRepository.getTrajectoryBenchmark(
        selectedTrajectory.id,
        teamId: selectedTeam?.id,
        boatType: selectedTeam?.boatType,
      );
      if (_disposed) return;
      if (result case Success(value: final data)) {
        benchmark = data;
        if (!data.hasTeamPr && data.hasCourseRecord) {
          benchmarkTarget = BenchmarkTarget.courseRecord;
        }
        _safeNotify();
      }
    } catch (_) {}
  }

  void _attachGpxSimulationHooks() {
    final replay = _locationService.replayClient;
    if (replay == null) return;

    wsConnectionState = WsConnectionState.simulated;
    int lastIdx = replay.currentIndex;

    _gpxProgressSubscription = replay.progressStream.listen((idx) {
      if (idx == 0 && lastIdx > 0) {
        _resetLocalRaceMetrics();
        if (_locationService.currentState != RaceState.waiting) {
          _locationService.resetRaceState();
        }
      }
      lastIdx = idx;
    });

    if (enableSimulatedCrew) {
      _simTelemetryTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
        final client = _locationService.replayClient;
        if (client == null || !client.isPlaying) return;
        _emitSimulatedRowingMetrics();
      });
    }
  }

  void _emitSimulatedRowingMetrics() {
    _simTick++;
    final baseSpm = raceState == RaceState.racing ? 29.0 : 22.0;
    final wave = sin(_simTick * 0.45) * 1.1;
    final spm = baseSpm + wave;

    final catchPitch = -31.0 + sin(_simTick * 0.6) * 2.5 - _pitchOffset;
    final catchRoll = 3.5 + cos(_simTick * 0.5) * 1.8 - _rollOffset;

    currentMetrics = TelemetryAnalysisResult(
      spm: spm,
      pitch: catchPitch,
      roll: catchRoll,
      pickInTimeMs: DateTime.now().millisecondsSinceEpoch,
      pickOutPitch: 27.0 - _pitchOffset,
      pickOutRoll: 1.2 - _rollOffset,
    );
    _smoothedSpm = spm;
    _lastTeamDataAt = DateTime.now();

    final precisions = <SeatPrecision>[];
    double sumAbsOffset = 0;
    for (int seat = 1; seat <= 8; seat++) {
      final seatSide = seat.isEven ? 'port' : 'starboard';
      final isStrokeSeat = seat == 8;
      final offsetMs = isStrokeSeat
          ? 0.0
          : (sin((_simTick + seat * 1.7) * 0.6) * (seat <= 2 ? 125.0 : 65.0));
      sumAbsOffset += offsetMs.abs();
      precisions.add(SeatPrecision(
        seat: seat,
        side: seatSide,
        role: isStrokeSeat ? 'stroke' : 'rower',
        offsetMs: offsetMs,
        spm: spm + (isStrokeSeat ? 0.0 : sin(_simTick + seat) * 0.4),
      ));
    }
    final meanAbs = sumAbsOffset / 7.0;
    final syncScore = (100 - (meanAbs / 3.5)).round().clamp(55, 99);

    currentTeamData = TeamData(
      strokeSpm: spm,
      syncScore: syncScore,
      activeRowers: 8,
      referenceSource: 'stroke',
      seatPrecisions: precisions,
      boatStatus: BoatStatus(
        speedKmh: currentSpeedKmh,
        raceState: raceState.name,
        elapsedSeconds: elapsedDuration.inMilliseconds / 1000.0,
        distanceToTargetMeters: currentDistanceToTarget,
        steerConnected: true,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );

    if (raceState == RaceState.racing) {
      _raceSpmSamples.add(spm);
      _raceSyncSamples.add(syncScore);
      if (!isSteer && !isStroke && isOarMount) {
        final mine = mySeatPrecision;
        if (mine != null && mine.offsetMs != null) {
          final absMs = mine.offsetMs!.abs();
          _myAbsOffsetSamples.add(absMs);
          if (absMs <= 80) _myInSyncSamples++;
        }
      }
    }

    _safeNotify();
  }

  void _checkSplitRecording() {
    final total = totalRaceDistance;
    final remaining = currentDistanceToTarget;
    if (total == null || remaining == null || total <= 0) return;
    final covered = (total - remaining).clamp(0.0, total);
    if (covered >= _nextSplitMeters) {
      _raceSplits.add(RaceSplit(
        distanceMeters: _nextSplitMeters,
        elapsedSeconds: double.parse((elapsedDuration.inMilliseconds / 1000.0).toStringAsFixed(1)),
        speedKmh: currentSpeedKmh > 0.5 ? double.parse(currentSpeedKmh.toStringAsFixed(1)) : null,
        spm: displaySpm != null ? double.parse(displaySpm!.toStringAsFixed(1)) : null,
      ));
      _nextSplitMeters += _splitIntervalMeters;
      _triggerHaptic(heavy: false);
      _persistActiveRaceSnapshot();
    }
  }

  void _persistActiveRaceSnapshot() {
    if (isSimulationMode || isCoachOnly || _raceStartTime == null || _currentClientSessionId.isEmpty) {
      return;
    }
    try {
      final fut = _telemetryRepository.saveActiveRaceSnapshot(ActiveRaceSnapshot(
        clientSessionId: _currentClientSessionId,
        teamId: selectedTeam?.id,
        trajectoryId: selectedTrajectory.id,
        role: isSteer ? 'stuur' : 'roeier',
        startTimeUtc: _raceStartTime!.toUtc(),
        timingSource: _startedByGate ? 'gate' : 'manual',
        splits: List<RaceSplit>.from(_raceSplits),
      ));
      unawaited(fut.catchError((_) {}));
    } catch (_) {}
  }

  void _clearActiveRaceSnapshotSafely() {
    try {
      final fut = _telemetryRepository.clearActiveRaceSnapshot();
      unawaited(fut.catchError((_) {}));
    } catch (_) {}
  }

  Future<void> _handleRaceStateChange(RaceState state) async {
    final oldState = raceState;
    raceState = state;

    if (oldState != RaceState.racing && state == RaceState.racing) {
      _onRaceStarted();
    } else if (oldState == RaceState.racing && state == RaceState.finished) {
      await _onRaceFinished();
    } else if (state == RaceState.waiting) {
      _stopwatchTimer?.cancel();
      _stopwatchTimer = null;
    }

    _safeNotify();
  }

  void _onRaceStarted() {
    final bool isResuming = _isResumingRecoveredRace;
    _isResumingRecoveredRace = false;

    if (!isResuming) {
      if (_locationService.lastTransitionWasGateTriggered) {
        _startedByGate = true;
      } else if (isCanonicalRecorder) {
        _startedByGate = false;
      }
      final gateStart =
          _locationService.lastTransitionWasGateTriggered ? _locationService.lastGateCrossingTimestamp : null;
      _raceStartTime = gateStart ?? DateTime.now();
      _capturedManualFinishAt = null;
      _steerConfirmedSavedSessionId = null;
      recoverableRaceSnapshot = null;

      // Clear previous run's wind/notes so Run 1 metadata never leaks into Run 2!
      _pendingWindConditions = null;
      _pendingWeatherConditions = null;
      _pendingNotes = null;

      _gpxRaceStartTimestamp = isSimulationMode ? _locationService.lastPosition?.timestamp : null;
      _latestGpxTimestamp = _gpxRaceStartTimestamp;
      elapsedDuration = Duration.zero;
      _raceSpeedSamples.clear();
      _raceSpmSamples.clear();
      _raceSyncSamples.clear();
      _myAbsOffsetSamples.clear();
      _raceSplits.clear();
      raceTrackPoints.clear();
      _myInSyncSamples = 0;
      completedSummary = null;
      saveStatus = SessionSaveStatus.idle;
      saveError = null;

      if (_activeBoatRunId != null &&
          !_completedBoatRunIds.contains(_activeBoatRunId) &&
          !_cancelledBoatRunIds.contains(_activeBoatRunId) &&
          !isCanonicalRecorder) {
        _currentClientSessionId = _activeBoatRunId!;
      } else {
        final rand = Random().nextInt(999999).toString().padLeft(6, '0');
        _currentClientSessionId = 'run_${_raceStartTime!.toUtc().millisecondsSinceEpoch}_$rand';
        _activeBoatRunId = _currentClientSessionId;
      }
    }

    lastRecordedSessionId = 'session_${_raceStartTime!.millisecondsSinceEpoch}';
    _dataRecordingService.startRecording(lastRecordedSessionId!);

    if (currentTrajectory != null) {
      totalRaceDistance = _locationService.distanceBetween(
        currentTrajectory!.startCenter.latitude,
        currentTrajectory!.startCenter.longitude,
        currentTrajectory!.finishCenter.latitude,
        currentTrajectory!.finishCenter.longitude,
      );
      _splitIntervalMeters = (totalRaceDistance ?? 2000) < 1800 ? 250 : 500;
      if (!isResuming) {
        _nextSplitMeters = _splitIntervalMeters;
      }
    }

    _persistActiveRaceSnapshot();
    _triggerHaptic(heavy: true);

    // Immediately broadcast start state if canonical Steer so crew phones start in lockstep
    if (isCanonicalRecorder && !isSoloMode && wsConnectionState == WsConnectionState.connected) {
      _broadcastSteerBoatStatus();
    }

    _stopwatchTimer?.cancel();
    _stopwatchTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (raceState != RaceState.racing || _raceStartTime == null) return;
      if (isSimulationMode && _gpxRaceStartTimestamp != null && _latestGpxTimestamp != null) {
        final diff = _latestGpxTimestamp!.difference(_gpxRaceStartTimestamp!);
        if (!diff.isNegative) {
          elapsedDuration = diff;
        }
      } else {
        elapsedDuration = DateTime.now().difference(_raceStartTime!);
      }
      _safeNotify();
    });
  }

  Future<void> _onRaceFinished() async {
    _stopwatchTimer?.cancel();
    _stopwatchTimer = null;

    // Capture exact finish timestamp BEFORE async disk flush!
    final finishedByGate = _locationService.lastTransitionWasGateTriggered;
    final gateFinishTs = finishedByGate ? _locationService.lastGateCrossingTimestamp : null;
    final endTime = gateFinishTs ?? _capturedManualFinishAt ?? DateTime.now();
    _capturedManualFinishAt = null;

    // Mark this run_id as completed so subsequent in-flight `racing` frames from Stuur
    // (when a bow rower finishes before the stern) NEVER wipe the summary or restart the race,
    // and clear _activeBoatRunId so a subsequent standalone Run 2 NEVER reuses Run 1's ID!
    if (_activeBoatRunId != null && _activeBoatRunId!.isNotEmpty) {
      _completedBoatRunIds.add(_activeBoatRunId!);
    }
    if (_currentClientSessionId.isNotEmpty) {
      _completedBoatRunIds.add(_currentClientSessionId);
    }

    _triggerHaptic(heavy: true);
    _clearActiveRaceSnapshotSafely();

    await _dataRecordingService.stopRecording();

    if (isCanonicalRecorder && !isSoloMode && wsConnectionState == WsConnectionState.connected) {
      _broadcastSteerBoatStatus();
    }
    _activeBoatRunId = null;

    if (currentTrajectory == null || _raceStartTime == null) return;

    double totalSeconds;
    if (isSimulationMode && _gpxRaceStartTimestamp != null && _latestGpxTimestamp != null) {
      final gpxDiff = _latestGpxTimestamp!.difference(_gpxRaceStartTimestamp!).inMilliseconds / 1000.0;
      totalSeconds = gpxDiff > 1.0
          ? gpxDiff
          : endTime.difference(_raceStartTime!).inMilliseconds / 1000.0;
    } else {
      totalSeconds = endTime.difference(_raceStartTime!).inMilliseconds / 1000.0;
    }
    if (totalSeconds < 0.1) {
      totalSeconds = max(0.1, endTime.difference(_raceStartTime!).inMilliseconds / 1000.0);
    }
    elapsedDuration = Duration(milliseconds: (totalSeconds * 1000).round());

    // Classify timing validity: ONLY genuine start-gate + finish-gate runs count for PRs & rankings!
    final String timingSource;
    if (isSimulationMode) {
      timingSource = 'simulated';
    } else if (_startedByGate && finishedByGate) {
      timingSource = 'gate';
    } else if (currentDistanceToTarget != null &&
        totalRaceDistance != null &&
        totalRaceDistance! > 0 &&
        (1.0 - (currentDistanceToTarget! / totalRaceDistance!)) < 0.85) {
      timingSource = 'partial';
    } else {
      timingSource = 'manual';
    }
    final isValidForRanking = timingSource == 'gate';

    // Never invent fallback 12.0 km/h or 28.0 SPM — save null when unmeasured.
    final double? avgSpeed = _raceSpeedSamples.isNotEmpty
        ? _raceSpeedSamples.reduce((a, b) => a + b) / _raceSpeedSamples.length
        : (isValidForRanking && totalRaceDistance != null && totalSeconds > 5
            ? (totalRaceDistance! / 1000.0) / (totalSeconds / 3600.0)
            : null);

    final double? avgSpm = _raceSpmSamples.isNotEmpty
        ? _raceSpmSamples.reduce((a, b) => a + b) / _raceSpmSamples.length
        : displaySpm;

    final avgSync = averageRaceSyncScore;
    final personalAvgOffset = _myAbsOffsetSamples.isNotEmpty
        ? _myAbsOffsetSamples.reduce((a, b) => a + b) / _myAbsOffsetSamples.length
        : null;
    final personalInSyncPct = _myAbsOffsetSamples.isNotEmpty
        ? ((_myInSyncSamples / _myAbsOffsetSamples.length) * 100).round()
        : null;

    final targetSec = activeTargetTimeSeconds;
    final deltaVsTarget = targetSec != null ? totalSeconds - targetSec : null;

    completedSummary = RaceSummary(
      startTime: _raceStartTime!,
      endTime: endTime,
      totalSeconds: totalSeconds,
      averageSpeedKmh: avgSpeed,
      averageStrokeRate: avgSpm,
      averageSyncScore: avgSync,
      personalAvgOffsetMs: personalAvgOffset,
      personalInSyncPercent: personalInSyncPct,
      deltaVsTargetSeconds: deltaVsTarget,
      targetLabel: deltaVsTarget != null ? activeTargetLabel : null,
      recordedSessionId: lastRecordedSessionId,
      clientSessionId: _currentClientSessionId.isNotEmpty
          ? _currentClientSessionId
          : 'run_${_raceStartTime!.toUtc().millisecondsSinceEpoch}',
      timingSource: timingSource,
      isValidForRanking: isValidForRanking,
      splits: List<RaceSplit>.from(_raceSplits),
      trackPoints: raceTrackPoints.isNotEmpty ? raceTrackPoints.length : traveledPath.length,
    );

    // Guard 1: GPX simulations NEVER upload to real team history or rankings!
    if (isSimulationMode) {
      saveStatus = SessionSaveStatus.simulatedOnly;
      _safeNotify();
      return;
    }

    // Persist personal rower progress locally even when Stuur uploads the canonical team run
    // so rowers always retain their own SPM & sync trend in History.
    if (!isSteer && (personalInSyncPct != null || avgSpm != null)) {
      _savePersonalRowerRunSafely(
        PersonalRowerRun(
          id: completedSummary!.clientSessionId,
          dateUtc: endTime.toUtc(),
          trajectoryName: currentTrajectory!.name,
          teamName: selectedTeam?.name,
          seatNumber: seatNumber,
          mountMode: mountMode,
          totalSeconds: totalSeconds,
          averageSpm: avgSpm,
          personalInSyncPercent: personalInSyncPct,
          personalAvgOffsetMs: personalAvgOffset,
        ),
      );
    }

    // Guard 2: Solo or Coach-viewer sessions stay local-only.
    if (isSoloMode || isCoachOnly) {
      saveStatus = SessionSaveStatus.localOnly;
      _safeNotify();
      return;
    }

    // Guard 3: Rowers defer canonical team upload ONLY when Stuur is actively connected AND
    // tracking THIS exact run (or already confirmed saved THIS run). Otherwise Rower saves!
    if (!isSteer &&
        (_steerConfirmedSavedSessionId != null ||
            _isSteerTrackingRun(completedSummary!.clientSessionId))) {
      saveStatus = SessionSaveStatus.managedBySteer;
      _safeNotify();
      return;
    }

    await _persistSummary(completedSummary!);
  }

  /// Queue-first idempotent upload: writes offline backup to disk BEFORE calling the network
  /// so closing the summary screen or losing 4G mid-upload NEVER loses a run.
  Future<void> _persistSummary(RaceSummary summary) async {
    if (currentTrajectory == null || summary.isSimulated) return;
    saveStatus = SessionSaveStatus.saving;
    saveError = null;
    _safeNotify();

    final teamId = selectedTeam?.id ?? '00000000-0000-0000-0000-000000000000';
    final pendingId = summary.clientSessionId.isNotEmpty
        ? summary.clientSessionId
        : (summary.recordedSessionId ?? 'pending_${summary.startTime.millisecondsSinceEpoch}');

    // 1. Always persist offline backup FIRST (even if user closes screen immediately after).
    await _enqueueOfflineBackup(teamId, summary, pendingId: pendingId);

    try {
      final result = await _telemetryRepository.saveRaceSession(
        teamId: teamId,
        trajectoryId: currentTrajectory!.id,
        startTime: summary.startTime,
        endTime: summary.endTime,
        totalTimeSeconds: summary.totalSeconds,
        averageSpeedKmh: summary.averageSpeedKmh,
        averageStrokeRate: summary.averageStrokeRate,
        syncScore: summary.averageSyncScore,
        windConditions: _pendingWindConditions,
        weatherConditions: _pendingWeatherConditions,
        notes: _pendingNotes,
        clientSessionId: pendingId,
        timingSource: summary.timingSource,
        isValidForRanking: summary.isValidForRanking,
        splits: summary.splits,
        personalSyncPct: summary.personalInSyncPercent?.toDouble(),
        personalAvgOffsetMs: summary.personalAvgOffsetMs,
      );

      switch (result) {
        case Success(value: final session):
          // Remove offline backup even if the widget already disposed mid-request.
          try {
            await _telemetryRepository.removePendingUpload(pendingId);
          } catch (_) {}
          if (_disposed) return;
          // Ignore stale Run 1 completion if Run 2 has already started!
          if (completedSummary?.clientSessionId != summary.clientSessionId) return;
          saveStatus = SessionSaveStatus.saved;
          saveError = null;
          completedSummary = summary.copyWith(
            savedSessionId: session.id,
            windConditions: session.windConditions ?? _pendingWindConditions,
            weatherConditions: session.weatherConditions ?? _pendingWeatherConditions,
            notes: session.notes ?? _pendingNotes,
          );
          if (isCanonicalRecorder && !isSoloMode && wsConnectionState == WsConnectionState.connected) {
            _telemetryRepository.sendTelemetry({
              'type': 'run_saved',
              'run_id': summary.clientSessionId,
              'saved_session_id': session.id,
            });
          }
        case Failure(exception: final e):
          if (_disposed) return;
          if (completedSummary?.clientSessionId != summary.clientSessionId) return;
          saveStatus = SessionSaveStatus.failed;
          saveError = e.toString();
      }
    } catch (e) {
      if (_disposed) return;
      if (completedSummary?.clientSessionId != summary.clientSessionId) return;
      saveStatus = SessionSaveStatus.failed;
      saveError = e.toString();
    }
    _safeNotify();
  }

  Future<void> _enqueueOfflineBackup(
    String teamId,
    RaceSummary summary, {
    required String pendingId,
  }) async {
    if (currentTrajectory == null) return;
    try {
      await _telemetryRepository.enqueueFailedUpload(PendingRaceUpload(
        id: pendingId,
        teamId: teamId,
        trajectoryId: currentTrajectory!.id,
        startTime: summary.startTime,
        endTime: summary.endTime,
        totalTimeSeconds: summary.totalSeconds,
        averageSpeedKmh: summary.averageSpeedKmh,
        averageStrokeRate: summary.averageStrokeRate,
        syncScore: summary.averageSyncScore,
        windConditions: _pendingWindConditions,
        weatherConditions: _pendingWeatherConditions,
        notes: _pendingNotes,
        timingSource: summary.timingSource,
        isValidForRanking: summary.isValidForRanking,
        splits: summary.splits,
        personalSyncPct: summary.personalInSyncPercent?.toDouble(),
        personalAvgOffsetMs: summary.personalAvgOffsetMs,
      ));
    } catch (_) {}
  }

  Future<void> retrySaveSession({
    String? windConditions,
    String? weatherConditions,
    String? notes,
  }) async {
    if (completedSummary == null) return;
    _pendingWindConditions = windConditions ?? _pendingWindConditions;
    _pendingWeatherConditions = weatherConditions ?? _pendingWeatherConditions;
    _pendingNotes = notes ?? _pendingNotes;
    await _persistSummary(completedSummary!);
  }

  /// Adds or updates wind, weather, and coaching notes on an already-saved race session.
  Future<bool> updateSavedSessionMetadata({
    String? windConditions,
    String? weatherConditions,
    String? notes,
  }) async {
    final summary = completedSummary;
    if (summary == null) return false;
    _pendingWindConditions = windConditions;
    _pendingWeatherConditions = weatherConditions;
    _pendingNotes = notes;

    if (summary.isSimulated) {
      completedSummary = summary.copyWith(
        windConditions: windConditions,
        weatherConditions: weatherConditions,
        notes: notes,
      );
      _safeNotify();
      return true;
    }

    // If not saved yet (e.g. failed or managedBySteer), persist now with metadata
    if (summary.savedSessionId == null || saveStatus != SessionSaveStatus.saved) {
      await _persistSummary(summary);
      return saveStatus == SessionSaveStatus.saved;
    }

    isUpdatingMetadata = true;
    _safeNotify();

    try {
      final result = await _telemetryRepository.updateHistorySession(
        summary.savedSessionId!,
        windConditions: windConditions,
        weatherConditions: weatherConditions,
        notes: notes,
      );
      if (_disposed) return false;
      isUpdatingMetadata = false;
      if (result case Success(value: final updated)) {
        completedSummary = summary.copyWith(
          windConditions: updated.windConditions ?? windConditions,
          weatherConditions: updated.weatherConditions ?? weatherConditions,
          notes: updated.notes ?? notes,
        );
        _safeNotify();
        return true;
      }
      _safeNotify();
      return false;
    } catch (_) {
      if (!_disposed) {
        isUpdatingMetadata = false;
        _safeNotify();
      }
      return false;
    }
  }

  /// Freezes the exact finish timestamp the moment the user taps `FINISH NU` (before dialog).
  void captureManualFinishTimestamp() {
    _capturedManualFinishAt = DateTime.now();
  }

  void clearCapturedManualFinishTimestamp() {
    _capturedManualFinishAt = null;
  }

  void manualStartRace() {
    _locationService.manualStart(selectedTrajectory);
  }

  void manualFinishRace() {
    _locationService.manualFinish();
  }

  /// Cancels a false start without saving any run and resets all crew phones to `waiting`.
  void cancelFalseStart() {
    final cancelledRunId = _activeBoatRunId ?? (_currentClientSessionId.isNotEmpty ? _currentClientSessionId : null);
    if (cancelledRunId != null && cancelledRunId.isNotEmpty) {
      _cancelledBoatRunIds.add(cancelledRunId);
    }
    _resetLocalRaceMetrics();
    _locationService.resetRaceState();
    _clearActiveRaceSnapshotSafely();
    if (isCanonicalRecorder && !isSoloMode && wsConnectionState == WsConnectionState.connected) {
      _localBoatStatusSequence++;
      _telemetryRepository.sendTelemetry({
        'type': 'race_reset',
        'role': 'steer',
        'sequence': _localBoatStatusSequence,
        'cancelled_run_id': cancelledRunId,
        'distance_to_target_m': currentDistanceToTarget,
      });
    }
    _safeNotify();
  }

  void resetRace() {
    _resetLocalRaceMetrics();
    _locationService.resetRaceState();
    _clearActiveRaceSnapshotSafely();
    _safeNotify();
  }

  void _resetLocalRaceMetrics() {
    _stopwatchTimer?.cancel();
    _stopwatchTimer = null;
    if (_dataRecordingService.isRecording) {
      _dataRecordingService.stopRecording();
    }
    _activeBoatRunId = null;
    _currentClientSessionId = '';
    _raceStartTime = null;
    _capturedManualFinishAt = null;
    _startedByGate = false;
    _gpxRaceStartTimestamp = null;
    _latestGpxTimestamp = null;
    _pendingWindConditions = null;
    _pendingWeatherConditions = null;
    _pendingNotes = null;
    _steerConfirmedSavedSessionId = null;
    elapsedDuration = Duration.zero;
    initialDistanceToStart = null;
    traveledPath.clear();
    raceTrackPoints.clear();
    _recentSpeedsKmh.clear();
    _raceSpeedSamples.clear();
    _raceSpmSamples.clear();
    _raceSyncSamples.clear();
    _myAbsOffsetSamples.clear();
    _raceSplits.clear();
    _myInSyncSamples = 0;
    _nextSplitMeters = _splitIntervalMeters;
    completedSummary = null;
    saveStatus = SessionSaveStatus.idle;
    saveError = null;
  }

  void _onLocationServiceChanged() {
    final pos = _locationService.lastPosition;
    if (pos != null) {
      if (isSimulationMode) {
        _latestGpxTimestamp = pos.timestamp;
        if (raceState == RaceState.racing && _gpxRaceStartTimestamp != null) {
          final diff = pos.timestamp.difference(_gpxRaceStartTimestamp!);
          if (!diff.isNegative) {
            elapsedDuration = diff;
          }
        }
      }

      if (pos.speed >= 0) {
        final kmh = pos.speed * 3.6;
        _recentSpeedsKmh.add(kmh);
        if (_recentSpeedsKmh.length > 4) _recentSpeedsKmh.removeAt(0);
        if (raceState == RaceState.racing && kmh > 0.5) {
          _raceSpeedSamples.add(kmh);
        }
      }

      final point = LatLng(pos.latitude, pos.longitude);
      if (traveledPath.isEmpty ||
          traveledPath.last.latitude != point.latitude ||
          traveledPath.last.longitude != point.longitude) {
        traveledPath.add(point);
        if (raceState == RaceState.racing) {
          raceTrackPoints.add(TrackPoint(
            point: point,
            timestampUtc: pos.timestamp.toUtc(),
          ));
        }
      }
    }
    _safeNotify();
  }

  double _lastGyroX = 0;
  double _lastGyroY = 0;
  double _lastGyroZ = 0;
  int _hwClockOffsetMs = 0;
  final List<int> _hwClockOffsetWindow = [];

  /// Aligns hardware sensor timestamps to current wall clock using a rolling minimum-latency
  /// offset (`min(wallMs - hwMs)` over the last 40 samples — identical to NTP minimum-RTT).
  /// Handles iOS post-sleep `systemUptime` jumps (>500ms step) cleanly without baking in
  /// a one-off OS event delivery delay as a permanent catch bias!
  int _resolveSensorTimestampMs(DateTime eventTimestamp) {
    final hwMs = eventTimestamp.millisecondsSinceEpoch;
    final wallMs = _now().millisecondsSinceEpoch;
    final rawOffset = wallMs - hwMs;
    if (_hwClockOffsetWindow.isEmpty || (rawOffset - _hwClockOffsetMs).abs() > 500) {
      _hwClockOffsetWindow
        ..clear()
        ..add(rawOffset);
      _hwClockOffsetMs = rawOffset;
      return wallMs;
    }
    _hwClockOffsetWindow.add(rawOffset);
    if (_hwClockOffsetWindow.length > 40) {
      _hwClockOffsetWindow.removeAt(0);
    }
    // Smallest (wall - hw) corresponds to the event delivered with the least OS queue latency.
    _hwClockOffsetMs = _hwClockOffsetWindow.reduce(min);
    return hwMs + _hwClockOffsetMs;
  }

  void _trimSensorBuffer<T>(List<T> buffer, int Function(T) tsOf, int latestTs) {
    final cutoff = latestTs - _sensorBufferMaxAgeMs;
    while (buffer.length > 50 && tsOf(buffer.first) < cutoff) {
      buffer.removeAt(0);
    }
    if (buffer.length > _sensorBufferHardCap) {
      buffer.removeRange(0, buffer.length - _sensorBufferHardCap);
    }
  }

  void _startSensors({
    Stream<UserAccelerometerEvent>? accelerometerStream,
    Stream<AccelerometerEvent>? rawAccelerometerStream,
    Stream<GyroscopeEvent>? gyroscopeStream,
  }) {
    final accelStream = accelerometerStream ??
        userAccelerometerEventStream(samplingPeriod: const Duration(milliseconds: 10));
    final gyroStream = gyroscopeStream ??
        gyroscopeEventStream(samplingPeriod: const Duration(milliseconds: 10));

    final gravityStream = rawAccelerometerStream ??
        (accelerometerStream == null
            ? accelerometerEventStream(samplingPeriod: const Duration(milliseconds: 10))
            : null);

    _accelSubscription = accelStream.listen(
      (event) {
        final now = _resolveSensorTimestampMs(event.timestamp);
        _accelBuffer.add(AccelerometerData(timestamp: now, x: event.x, y: event.y, z: event.z));
        _trimSensorBuffer(_accelBuffer, (d) => d.timestamp, now);

        if (gravityStream == null) {
          final loc = _locationService.currentLocation;
          _dataRecordingService.addDataPoint(
            timestamp: now,
            accelX: event.x,
            accelY: event.y,
            accelZ: event.z,
            gyroX: _lastGyroX,
            gyroY: _lastGyroY,
            gyroZ: _lastGyroZ,
            latitude: loc?.latitude ?? 0.0,
            longitude: loc?.longitude ?? 0.0,
          );
        }
      },
      onError: (_) {},
    );

    if (gravityStream != null) {
      _rawAccelSubscription = gravityStream.listen(
        (event) {
          final now = _resolveSensorTimestampMs(event.timestamp);
          _lastRawAccelX = event.x;
          _rawAccelBuffer
              .add(AccelerometerData(timestamp: now, x: event.x, y: event.y, z: event.z));
          _trimSensorBuffer(_rawAccelBuffer, (d) => d.timestamp, now);

          final loc = _locationService.currentLocation;
          _dataRecordingService.addDataPoint(
            timestamp: now,
            accelX: event.x,
            accelY: event.y,
            accelZ: event.z,
            gyroX: _lastGyroX,
            gyroY: _lastGyroY,
            gyroZ: _lastGyroZ,
            latitude: loc?.latitude ?? 0.0,
            longitude: loc?.longitude ?? 0.0,
          );
        },
        onError: (_) {},
      );
    }

    _gyroSubscription = gyroStream.listen(
      (event) {
        final now = _resolveSensorTimestampMs(event.timestamp);
        _gyroBuffer.add(GyroscopeData(timestamp: now, x: event.x, y: event.y, z: event.z));
        _trimSensorBuffer(_gyroBuffer, (d) => d.timestamp, now);

        _lastGyroX = event.x;
        _lastGyroY = event.y;
        _lastGyroZ = event.z;
      },
      onError: (_) {},
    );
  }

  void _broadcastSteerBoatStatus() {
    if (!isCanonicalRecorder) return;
    _localBoatStatusSequence++;
    _telemetryRepository.sendTelemetry({
      'type': 'boat_status',
      'role': 'steer',
      'sequence': _localBoatStatusSequence,
      'run_id': _currentClientSessionId.isNotEmpty ? _currentClientSessionId : null,
      'started_by_gate': _startedByGate,
      'speed_kmh': currentSpeedKmh,
      'race_state': raceState.name,
      'elapsed_seconds': elapsedDuration.inMilliseconds / 1000.0,
      'distance_to_target_m': currentDistanceToTarget,
      if (completedSummary?.savedSessionId != null)
        'saved_session_id': completedSummary!.savedSessionId,
    });
  }

  void analyzeData() {
    if (isSimulationMode &&
        (_locationService.replayClient?.isPlaying ?? false) &&
        _accelBuffer.length < 50) {
      return;
    }

    final result = _analyzeUseCase.execute(
      accelBuffer: _accelBuffer,
      gyroBuffer: _gyroBuffer,
      gravityAccelBuffer: _rawAccelBuffer.length >= 50 ? _rawAccelBuffer : null,
      pitchOffset: _pitchOffset,
      rollOffset: _rollOffset,
      lockedAxis: _lockedAxis,
      detectCatchRotation: isOarMount,
    );
    currentMetrics = result;

    if (result.spm != null && result.spm! > 0) {
      _consecutiveValidSpmWindows++;
      // Lock oar surge axis + polarity ONLY after 5 consecutive valid rhythmic rowing windows
      // while actively racing or moving (>= 3.5 km/h) AND with real rowing surge energy (>= 1.1 m/s²),
      // so dock rocking, carrying the boat, and ambient noise NEVER lock the axis!
      final bool isMovingOrRacing =
          raceState == RaceState.racing || isSimulationMode || currentSpeedKmh >= 3.5;
      if (isOarMount && _lockedAxis == null && _consecutiveValidSpmWindows >= 5 && isMovingOrRacing) {
        final axisStats = _computeLinearAxisStdDevs(_accelBuffer);
        final maxStd = axisStats.reduce(max);
        if (maxStd >= 1.1) {
          final candidate = CatchRotationCalculator.detectDominantAxis(_accelBuffer);
          if (candidate != null) {
            _lockedAxis = candidate;
            _axisRemountMismatchWindows = 0;
            try {
              final fut = _telemetryRepository.saveCalibration(
                mountMode: mountMode,
                pitchOffset: _pitchOffset,
                rollOffset: _rollOffset,
                lockedAxis: candidate.axis,
                lockedPolarity: candidate.polarity,
              );
              unawaited(fut.catchError((_) {}));
            } catch (_) {}
          }
        }
      } else if (isOarMount && _lockedAxis != null && isMovingOrRacing) {
        // Periodic remount verification: detects both a different dominant axis AND a 180° same-axis
        // polarity flip; after 4 consecutive mismatched windows, unlocks so the phone re-locks cleanly!
        final axisStats = _computeLinearAxisStdDevs(_accelBuffer);
        final lockedStd = axisStats[_lockedAxis!.axis];
        final maxStd = axisStats.reduce(max);
        final candidate = maxStd >= 1.1 ? CatchRotationCalculator.detectDominantAxis(_accelBuffer) : null;
        final bool axisChanged = maxStd >= 1.1 && maxStd > lockedStd * 1.6;
        final bool polarityFlipped = candidate != null &&
            candidate.axis == _lockedAxis!.axis &&
            candidate.polarity != _lockedAxis!.polarity;
        if (axisChanged || polarityFlipped) {
          _axisRemountMismatchWindows++;
          if (_axisRemountMismatchWindows >= 4) {
            _lockedAxis = null;
            _axisRemountMismatchWindows = 0;
          }
        } else {
          _axisRemountMismatchWindows = 0;
        }
      }

      // Responsive smoothing (~2-3 strokes for 26->34 SPM step change)
      _smoothedSpm = _smoothedSpm == null
          ? result.spm!
          : (_smoothedSpm! * 0.45) + (result.spm! * 0.55);

      if (!isSteer && raceState == RaceState.racing) {
        _raceSpmSamples.add(_smoothedSpm!);
      }

      if (!isSteer && !isSoloMode) {
        final nowMs = _now().millisecondsSinceEpoch;
        final catchAgeMs =
            result.pickInTimeMs != null ? (nowMs - result.pickInTimeMs!) : null;
        final bool hasFreshOarCatch = isOarMount &&
            result.pickInTimeMs != null &&
            result.pickInTimeMs != _lastSentCatchTimeMs &&
            catchAgeMs != null &&
            catchAgeMs >= -250 &&
            catchAgeMs <= 4500;
        if (hasFreshOarCatch) {
          _lastSentCatchTimeMs = result.pickInTimeMs;
        }
        final int? catchServerMs = hasFreshOarCatch
            ? _telemetryRepository.toServerTimeMs(result.pickInTimeMs!)
            : null;

        _telemetryRepository.sendTelemetry({
          'type': 'rower_telemetry',
          'role': isStroke ? 'stroke' : 'rower',
          'seat_number': seatNumber,
          'side': side,
          'mount_mode': mountMode,
          'spm': _smoothedSpm!,
          'pick_in_time_ms': hasFreshOarCatch ? result.pickInTimeMs : null,
          'catch_server_ms': catchServerMs,
          'clock_uncertainty_ms': _telemetryRepository.clockUncertaintyMs,
          'pick_out_time_ms': hasFreshOarCatch ? result.pickOutTimeMs : null,
          'pick_in_pitch': hasFreshOarCatch ? result.pitch : null,
          'pick_in_roll': hasFreshOarCatch ? result.roll : null,
          'pick_out_pitch': hasFreshOarCatch ? result.pickOutPitch : null,
          'pick_out_roll': hasFreshOarCatch ? result.pickOutRoll : null,
          'client_sent_ms': DateTime.now().millisecondsSinceEpoch,
        });
      }
    } else if (_accelBuffer.length >= 50) {
      _consecutiveValidSpmWindows = 0;
      _smoothedSpm = null;
    }

    if (isCanonicalRecorder && !isSoloMode && wsConnectionState == WsConnectionState.connected) {
      _broadcastSteerBoatStatus();
    }

    _safeNotify();
  }

  /// Clears saved calibration & axis lock for the current mount mode so the rower can re-lock fresh.
  void resetCalibration() {
    _pitchOffset = 0.0;
    _rollOffset = 0.0;
    _lockedAxis = null;
    _consecutiveValidSpmWindows = 0;
    isCalibrated = false;
    lastCalibratedAt = null;
    try {
      final fut = _telemetryRepository.clearCalibration(mountMode);
      unawaited(fut.catchError((_) {}));
    } catch (_) {}
    _safeNotify();
  }

  /// Calibrates resting orientation with a real duration + stillness check (requires >= 1.5s
  /// and >= 20 samples of steady stillness) and persists offsets per [mountMode] without
  /// saving any unconfirmed rest axis lock.
  CalibrationOutcome calibrateWithFeedback() {
    final source = _rawAccelBuffer.isNotEmpty ? _rawAccelBuffer : _accelBuffer;
    if (source.isEmpty) {
      if (isSimulationMode) {
        _pitchOffset = 0.0;
        _rollOffset = 0.0;
        isCalibrated = true;
        lastCalibratedAt = DateTime.now();
        _safeNotify();
        return const CalibrationOutcome(
          success: true,
          message: 'Sensoren gekalibreerd (simulatie).',
        );
      }
      return const CalibrationOutcome(
        success: false,
        message: 'Nog geen sensordata ontvangen — wacht 2 seconden en probeer opnieuw.',
      );
    }

    final latestTs = source.last.timestamp;
    final recent = source.where((s) => latestTs - s.timestamp <= 2500).toList();
    final spanMs = recent.length >= 2 ? (recent.last.timestamp - recent.first.timestamp) : 0;
    if (recent.length < 20 || spanMs < 1500) {
      return const CalibrationOutcome(
        success: false,
        message: 'Houd de riem minstens 2 seconden stil voor kalibratie.',
      );
    }

    final sampleCount = recent.length;
    double sumX = 0, sumY = 0, sumZ = 0;
    for (final s in recent) {
      sumX += s.x;
      sumY += s.y;
      sumZ += s.z;
    }
    final avgX = sumX / sampleCount;
    final avgY = sumY / sampleCount;
    final avgZ = sumZ / sampleCount;

    double varTotal = 0;
    for (final s in recent) {
      final dx = s.x - avgX;
      final dy = s.y - avgY;
      final dz = s.z - avgZ;
      varTotal += dx * dx + dy * dy + dz * dz;
    }
    final variance = varTotal / sampleCount;
    if (variance > 0.35) {
      return const CalibrationOutcome(
        success: false,
        message: 'Te veel beweging tijdens kalibreren — houd de riem 2 seconden stil en probeer opnieuw.',
      );
    }

    _pitchOffset = atan2(avgY, sqrt(avgX * avgX + avgZ * avgZ)) * 180 / pi;
    _rollOffset = atan2(-avgX, avgZ) * 180 / pi;
    // Clear any stale axis lock on fresh calibration so the next 3 rhythmic rowing strokes lock cleanly.
    _lockedAxis = null;
    _consecutiveValidSpmWindows = 0;
    isCalibrated = true;
    lastCalibratedAt = DateTime.now();

    try {
      final fut = _telemetryRepository.saveCalibration(
        mountMode: mountMode,
        pitchOffset: _pitchOffset,
        rollOffset: _rollOffset,
        lockedAxis: null,
        lockedPolarity: null,
      );
      unawaited(fut.catchError((_) {}));
    } catch (_) {}

    _safeNotify();
    return const CalibrationOutcome(
      success: true,
      message: 'Nulpunt gekalibreerd en opgeslagen voor deze montage.',
    );
  }

  /// Convenience boolean wrapper kept for backward compatibility.
  bool calibrate() => calibrateWithFeedback().success;

  List<double> _computeLinearAxisStdDevs(List<AccelerometerData> samples) {
    if (samples.length < 2) return const [0.0, 0.0, 0.0];
    final n = samples.length;
    double sx = 0, sy = 0, sz = 0;
    for (final s in samples) {
      sx += s.x;
      sy += s.y;
      sz += s.z;
    }
    final mx = sx / n, my = sy / n, mz = sz / n;
    double vx = 0, vy = 0, vz = 0;
    for (final s in samples) {
      vx += (s.x - mx) * (s.x - mx);
      vy += (s.y - my) * (s.y - my);
      vz += (s.z - mz) * (s.z - mz);
    }
    return [sqrt(vx / n), sqrt(vy / n), sqrt(vz / n)];
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _locationService.removeListener(_onLocationServiceChanged);
    _accelSubscription?.cancel();
    _rawAccelSubscription?.cancel();
    _gyroSubscription?.cancel();
    _analysisTimer?.cancel();
    _stopwatchTimer?.cancel();
    _freshnessTimer?.cancel();
    _simTelemetryTimer?.cancel();
    _raceStateSubscription?.cancel();
    _distanceSubscription?.cancel();
    _teamDataSubscription?.cancel();
    _wsStateSubscription?.cancel();
    _gpxProgressSubscription?.cancel();
    if (_dataRecordingService.isRecording) {
      unawaited(_dataRecordingService.stopRecording());
    }
    _locationService.stopTracking();
    if (!isSoloMode) {
      _telemetryRepository.disconnectTeam();
    }
    super.dispose();
  }
}
