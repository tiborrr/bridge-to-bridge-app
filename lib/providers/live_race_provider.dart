import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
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
  managedBySteer,
}

class RaceSummary {
  final DateTime startTime;
  final DateTime endTime;
  final double totalSeconds;
  final double averageSpeedKmh;
  final double averageStrokeRate;
  final int? averageSyncScore;
  final double? personalAvgOffsetMs;
  final int? personalInSyncPercent;
  final double? deltaVsTargetSeconds;
  final String? targetLabel;
  final String? recordedSessionId;
  final String? savedSessionId;
  final int trackPoints;
  final String? windConditions;
  final String? weatherConditions;
  final String? notes;

  const RaceSummary({
    required this.startTime,
    required this.endTime,
    required this.totalSeconds,
    required this.averageSpeedKmh,
    required this.averageStrokeRate,
    this.averageSyncScore,
    this.personalAvgOffsetMs,
    this.personalInSyncPercent,
    this.deltaVsTargetSeconds,
    this.targetLabel,
    this.recordedSessionId,
    this.savedSessionId,
    this.trackPoints = 0,
    this.windConditions,
    this.weatherConditions,
    this.notes,
  });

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
    if (averageSpeedKmh <= 0.1) return '--:--';
    final secondsPer500m = 1800.0 / averageSpeedKmh;
    final mins = secondsPer500m ~/ 60;
    final secs = (secondsPer500m % 60).round();
    if (secs == 60) return '${mins + 1}:00';
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }
}

class LiveRaceProvider extends ChangeNotifier {
  final TelemetryRepository _telemetryRepository;
  final LocationService _locationService;
  final AnalyzeTelemetryUseCase _analyzeUseCase;
  final DataRecordingService _dataRecordingService;
  final Trajectory selectedTrajectory;
  final TeamModel? selectedTeam;
  final bool isSoloMode;
  final bool isSteer;
  final int? seatNumber;
  final String? side;
  final bool isStroke;
  final Duration? analysisInterval;
  final bool enableSimulatedCrew;

  LiveRaceProvider(
    this._telemetryRepository,
    this._locationService,
    this._analyzeUseCase,
    this._dataRecordingService,
    this.selectedTrajectory, {
    this.selectedTeam,
    this.isSoloMode = false,
    bool? isSteer,
    this.seatNumber,
    this.side,
    bool? isStroke,
    this.analysisInterval = const Duration(milliseconds: 1000),
    this.enableSimulatedCrew = true,
    Stream<UserAccelerometerEvent>? accelerometerStream,
    Stream<AccelerometerEvent>? rawAccelerometerStream,
    Stream<GyroscopeEvent>? gyroscopeStream,
    bool autoStart = true,
  })  : isSteer = isSteer ?? (seatNumber == null),
        isStroke = isStroke ?? (seatNumber == 8) {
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
  int _myInSyncSamples = 0;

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
  Timer? _simTelemetryTimer;

  TelemetryAnalysisResult? currentMetrics;
  double? _smoothedSpm;

  double _pitchOffset = 0.0;
  double _rollOffset = 0.0;
  bool isCalibrated = false;
  DateTime? lastCalibratedAt;

  RaceState raceState = RaceState.waiting;
  Trajectory? currentTrajectory;
  TrajectoryBenchmark? benchmark;
  BenchmarkTarget benchmarkTarget = BenchmarkTarget.teamPr;

  double? currentDistanceToTarget;
  double? initialDistanceToStart;
  double? totalRaceDistance;
  TeamData? currentTeamData;
  WsConnectionState wsConnectionState = WsConnectionState.disconnected;

  DateTime? _lastSteerBoatStatusAt;
  DateTime? _raceStartTime;
  DateTime? _gpxRaceStartTimestamp;
  DateTime? _latestGpxTimestamp;
  Duration elapsedDuration = Duration.zero;

  SessionSaveStatus saveStatus = SessionSaveStatus.idle;
  String? saveError;
  RaceSummary? completedSummary;
  String? lastRecordedSessionId;
  bool isUpdatingMetadata = false;

  String? _pendingWindConditions;
  String? _pendingWeatherConditions;
  String? _pendingNotes;

  final List<LatLng> traveledPath = [];
  int _simTick = 0;
  bool _disposed = false;

  Position? get currentPosition => _locationService.lastPosition;
  double get currentHeading => _locationService.currentHeading;
  GpsStatus get gpsStatus => _locationService.gpsStatus;
  double? get gpsAccuracyMeters => _locationService.gpsAccuracyMeters;
  String? get gpsErrorMessage => _locationService.gpsErrorMessage;
  bool get isSimulationMode => _locationService.isSimulationMode;
  String get activeTeamName => selectedTeam?.name ?? (isSoloMode ? 'Solo Training' : 'Team');

  /// True when a Steer phone in the same boat has recently broadcast `boat_status`.
  bool get isSteerConnected =>
      _lastSteerBoatStatusAt != null &&
      DateTime.now().difference(_lastSteerBoatStatusAt!).inSeconds <= 20;

  /// Smoothed live speed in km/h (falls back to boat status from steer when rower GPS is weak).
  double get currentSpeedKmh {
    if (_recentSpeedsKmh.isNotEmpty) {
      final sum = _recentSpeedsKmh.reduce((a, b) => a + b);
      return sum / _recentSpeedsKmh.length;
    }
    final local = _locationService.currentSpeedKmh;
    if (local > 0) return local;
    if (!isSteer && currentTeamData?.boatStatus?.speedKmh != null) {
      return currentTeamData!.boatStatus!.speedKmh!;
    }
    return 0.0;
  }

  /// Live pace per 500 meters (e.g. `2:24`) or `--:--` when stationary.
  String get currentPacePer500mText {
    final speed = currentSpeedKmh;
    if (speed < 1.0) return '--:--';
    final secondsPer500m = 1800.0 / speed;
    final mins = secondsPer500m ~/ 60;
    final secs = (secondsPer500m % 60).round();
    if (secs == 60) return '${mins + 1}:00';
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  /// Primary SPM to display: Steer prefers Slag's stroke SPM from crew WebSocket; Rower prefers own IMU SPM.
  double? get displaySpm {
    if (isSteer) {
      if (currentTeamData != null && currentTeamData!.strokeSpm > 0) {
        return currentTeamData!.strokeSpm;
      }
      return _smoothedSpm ?? currentMetrics?.spm;
    }
    return _smoothedSpm ??
        currentMetrics?.spm ??
        (currentTeamData != null && currentTeamData!.strokeSpm > 0
            ? currentTeamData!.strokeSpm
            : null);
  }

  double? get strokeTargetSpm =>
      (currentTeamData != null && currentTeamData!.strokeSpm > 0)
          ? currentTeamData!.strokeSpm
          : null;

  int? get crewSyncScore =>
      (currentTeamData != null && currentTeamData!.syncScore > 0)
          ? currentTeamData!.syncScore
          : null;

  SeatPrecision? get mySeatPrecision {
    if (seatNumber == null || currentTeamData == null) return null;
    for (final p in currentTeamData!.seatPrecisions) {
      if (p.seat == seatNumber) return p;
    }
    return null;
  }

  double get averageRaceSpeedKmh {
    if (_raceSpeedSamples.isEmpty) return currentSpeedKmh;
    return _raceSpeedSamples.reduce((a, b) => a + b) / _raceSpeedSamples.length;
  }

  double get averageRaceStrokeRate {
    if (_raceSpmSamples.isEmpty) return displaySpm ?? 0.0;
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
      return 'Baanrecord';
    }
    return 'Geen doel';
  }

  int? get liveLeadLagSeconds {
    final targetSec = activeTargetTimeSeconds;
    if (targetSec == null || targetSec <= 0) return null;
    if (raceState == RaceState.waiting) return null;
    final prog = progressPercent;
    if (prog < 0.03) return 0;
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

    raceState = _locationService.currentState;
    currentTrajectory = selectedTrajectory;
    totalRaceDistance = selectedTrajectory.distanceMeters;

    _locationService.startTracking([selectedTrajectory]);
    _locationService.addListener(_onLocationServiceChanged);

    _raceStateSubscription = _locationService.raceStateStream.listen(_handleRaceStateChange);

    _distanceSubscription = _locationService.distanceToTargetStream.listen((distance) {
      currentDistanceToTarget = distance;
      if (raceState == RaceState.waiting && initialDistanceToStart == null && distance != null) {
        initialDistanceToStart = distance;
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
            wsConnectionState = state;
            _safeNotify();
          }
        });
      } catch (_) {}
      _teamDataSubscription = _telemetryRepository.teamDataStream.listen(_handleTeamData);
    }
  }

  void _handleTeamData(TeamData data) {
    currentTeamData = data;
    if (raceState == RaceState.racing && data.syncScore > 0) {
      _raceSyncSamples.add(data.syncScore);
    }

    // Track personal rower timing accuracy for post-race summary
    if (!isSteer && !isStroke && raceState == RaceState.racing) {
      final mine = mySeatPrecision;
      if (mine != null) {
        final absMs = mine.offsetMs.abs();
        _myAbsOffsetSamples.add(absMs);
        if (absMs <= 80) _myInSyncSamples++;
      }
    }

    // Multi-device boat sync: Rowers follow Stuur's boat_status race state & fallback telemetry
    // when local GPS is weak (e.g., under bridges or inside waterproof pouches).
    final status = data.boatStatus;
    if (!isSteer && status != null) {
      _lastSteerBoatStatusAt = DateTime.now();

      if (status.raceState == 'racing' && raceState == RaceState.waiting) {
        _locationService.manualStart(selectedTrajectory);
      } else if (status.raceState == 'finished' && raceState == RaceState.racing) {
        _locationService.manualFinish();
      }

      if (currentDistanceToTarget == null && status.distanceToTargetMeters != null) {
        currentDistanceToTarget = status.distanceToTargetMeters;
      }

      if (status.elapsedSeconds != null && raceState == RaceState.racing) {
        final steerDur = Duration(milliseconds: (status.elapsedSeconds! * 1000).round());
        if ((steerDur.inMilliseconds - elapsedDuration.inMilliseconds).abs() > 3000) {
          elapsedDuration = steerDur;
          _raceStartTime = DateTime.now().subtract(steerDur);
        }
      }
    }

    _safeNotify();
  }

  Future<void> _loadBenchmark() async {
    try {
      final result = await _telemetryRepository.getTrajectoryBenchmark(
        selectedTrajectory.id,
        teamId: selectedTeam?.id,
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
      seatPrecisions: precisions,
      boatStatus: BoatStatus(
        speedKmh: currentSpeedKmh,
        raceState: raceState.name,
        elapsedSeconds: elapsedDuration.inMilliseconds / 1000.0,
        distanceToTargetMeters: currentDistanceToTarget,
      ),
    );

    if (raceState == RaceState.racing) {
      _raceSpmSamples.add(spm);
      _raceSyncSamples.add(syncScore);
      if (!isSteer && !isStroke) {
        final mine = mySeatPrecision;
        if (mine != null) {
          final absMs = mine.offsetMs.abs();
          _myAbsOffsetSamples.add(absMs);
          if (absMs <= 80) _myInSyncSamples++;
        }
      }
    }

    _safeNotify();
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
    _raceStartTime = DateTime.now();
    _gpxRaceStartTimestamp = isSimulationMode ? _locationService.lastPosition?.timestamp : null;
    _latestGpxTimestamp = _gpxRaceStartTimestamp;
    elapsedDuration = Duration.zero;
    _raceSpeedSamples.clear();
    _raceSpmSamples.clear();
    _raceSyncSamples.clear();
    _myAbsOffsetSamples.clear();
    _myInSyncSamples = 0;
    completedSummary = null;
    saveStatus = SessionSaveStatus.idle;
    saveError = null;

    lastRecordedSessionId = 'session_${_raceStartTime!.millisecondsSinceEpoch}';
    _dataRecordingService.startRecording(lastRecordedSessionId!);

    if (currentTrajectory != null) {
      totalRaceDistance = _locationService.distanceBetween(
        currentTrajectory!.startCenter.latitude,
        currentTrajectory!.startCenter.longitude,
        currentTrajectory!.finishCenter.latitude,
        currentTrajectory!.finishCenter.longitude,
      );
    }

    // Immediately broadcast start state if Steer so crew phones start in lockstep
    if (isSteer && !isSoloMode && wsConnectionState == WsConnectionState.connected) {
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

    await _dataRecordingService.stopRecording();

    if (isSteer && !isSoloMode && wsConnectionState == WsConnectionState.connected) {
      _broadcastSteerBoatStatus();
    }

    if (currentTrajectory == null || _raceStartTime == null) return;

    final endTime = DateTime.now();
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
      totalSeconds = endTime.difference(_raceStartTime!).inSeconds.toDouble();
    }
    elapsedDuration = Duration(milliseconds: (totalSeconds * 1000).round());

    final avgSpeed = _raceSpeedSamples.isNotEmpty
        ? _raceSpeedSamples.reduce((a, b) => a + b) / _raceSpeedSamples.length
        : (totalRaceDistance != null && totalSeconds > 0
            ? (totalRaceDistance! / 1000.0) / (totalSeconds / 3600.0)
            : 12.0);

    final avgSpm = _raceSpmSamples.isNotEmpty
        ? _raceSpmSamples.reduce((a, b) => a + b) / _raceSpmSamples.length
        : (displaySpm ?? 28.0);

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
      trackPoints: traveledPath.length,
    );

    if (isSoloMode) {
      saveStatus = SessionSaveStatus.localOnly;
      _safeNotify();
      return;
    }

    // Prevent 8 rowers + 1 steer from uploading 9 duplicate team runs to /api/v1/history/.
    // When Stuur is connected in the boat, Stuur is the canonical recorder; Rowers still keep
    // local IMU/GPS data and can manually save if Stuur isn't recording.
    if (!isSteer && isSteerConnected) {
      saveStatus = SessionSaveStatus.managedBySteer;
      _safeNotify();
      return;
    }

    await _persistSummary(completedSummary!);
  }

  Future<void> _persistSummary(RaceSummary summary) async {
    if (currentTrajectory == null) return;
    saveStatus = SessionSaveStatus.saving;
    saveError = null;
    _safeNotify();

    final teamId = selectedTeam?.id ?? '00000000-0000-0000-0000-000000000000';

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
      );
      if (_disposed) return;

      switch (result) {
        case Success(value: final session):
          saveStatus = SessionSaveStatus.saved;
          saveError = null;
          final pendingId =
              summary.recordedSessionId ?? 'pending_${summary.startTime.millisecondsSinceEpoch}';
          try {
            await _telemetryRepository.removePendingUpload(pendingId);
          } catch (_) {}
          completedSummary = summary.copyWith(
            savedSessionId: session.id,
            windConditions: session.windConditions ?? _pendingWindConditions,
            weatherConditions: session.weatherConditions ?? _pendingWeatherConditions,
            notes: session.notes ?? _pendingNotes,
          );
        case Failure(exception: final e):
          saveStatus = SessionSaveStatus.failed;
          saveError = e.toString();
          await _enqueueOfflineBackup(teamId, summary);
      }
    } catch (e) {
      if (_disposed) return;
      saveStatus = SessionSaveStatus.failed;
      saveError = e.toString();
      await _enqueueOfflineBackup(teamId, summary);
    }
    _safeNotify();
  }

  Future<void> _enqueueOfflineBackup(String teamId, RaceSummary summary) async {
    if (currentTrajectory == null) return;
    try {
      await _telemetryRepository.enqueueFailedUpload(PendingRaceUpload(
        id: summary.recordedSessionId ?? 'pending_${summary.startTime.millisecondsSinceEpoch}',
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

  void manualStartRace() {
    _locationService.manualStart(selectedTrajectory);
  }

  void manualFinishRace() {
    _locationService.manualFinish();
  }

  void resetRace() {
    _resetLocalRaceMetrics();
    _locationService.resetRaceState();
    _safeNotify();
  }

  void _resetLocalRaceMetrics() {
    _stopwatchTimer?.cancel();
    _stopwatchTimer = null;
    if (_dataRecordingService.isRecording) {
      _dataRecordingService.stopRecording();
    }
    _raceStartTime = null;
    _gpxRaceStartTimestamp = null;
    _latestGpxTimestamp = null;
    elapsedDuration = Duration.zero;
    initialDistanceToStart = null;
    traveledPath.clear();
    _recentSpeedsKmh.clear();
    _raceSpeedSamples.clear();
    _raceSpmSamples.clear();
    _raceSyncSamples.clear();
    _myAbsOffsetSamples.clear();
    _myInSyncSamples = 0;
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

      if (pos.speed > 0) {
        final kmh = pos.speed * 3.6;
        _recentSpeedsKmh.add(kmh);
        if (_recentSpeedsKmh.length > 4) _recentSpeedsKmh.removeAt(0);
        if (raceState == RaceState.racing) {
          _raceSpeedSamples.add(kmh);
        }
      }

      final point = LatLng(pos.latitude, pos.longitude);
      if (traveledPath.isEmpty ||
          traveledPath.last.latitude != point.latitude ||
          traveledPath.last.longitude != point.longitude) {
        traveledPath.add(point);
      }
    }
    _safeNotify();
  }

  double _lastGyroX = 0;
  double _lastGyroY = 0;
  double _lastGyroZ = 0;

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
        final now = DateTime.now().millisecondsSinceEpoch;
        _accelBuffer.add(AccelerometerData(timestamp: now, x: event.x, y: event.y, z: event.z));
        if (_accelBuffer.length > 1000) _accelBuffer.removeAt(0);

        // Record into DataRecordingService only if raw gravity stream isn't already recording.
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
          final now = DateTime.now().millisecondsSinceEpoch;
          _rawAccelBuffer
              .add(AccelerometerData(timestamp: now, x: event.x, y: event.y, z: event.z));
          if (_rawAccelBuffer.length > 1000) _rawAccelBuffer.removeAt(0);

          // Record raw gravity-included IMU data so offline CSV analysis matches live tilt math.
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
        final now = DateTime.now().millisecondsSinceEpoch;
        _gyroBuffer.add(GyroscopeData(timestamp: now, x: event.x, y: event.y, z: event.z));
        if (_gyroBuffer.length > 1000) _gyroBuffer.removeAt(0);

        _lastGyroX = event.x;
        _lastGyroY = event.y;
        _lastGyroZ = event.z;
      },
      onError: (_) {},
    );
  }

  void _broadcastSteerBoatStatus() {
    _telemetryRepository.sendTelemetry({
      'type': 'boat_status',
      'role': 'steer',
      'speed_kmh': currentSpeedKmh,
      'race_state': raceState.name,
      'elapsed_seconds': elapsedDuration.inMilliseconds / 1000.0,
      'distance_to_target_m': currentDistanceToTarget,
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
    );
    currentMetrics = result;

    if (result.spm != null && result.spm! > 0) {
      _smoothedSpm = _smoothedSpm == null
          ? result.spm!
          : (_smoothedSpm! * 0.65) + (result.spm! * 0.35);

      if (raceState == RaceState.racing) {
        _raceSpmSamples.add(_smoothedSpm!);
      }

      if (!isSteer && !isSoloMode) {
        _telemetryRepository.sendTelemetry({
          'type': 'rower_telemetry',
          'role': isStroke ? 'stroke' : 'rower',
          'seat_number': seatNumber,
          'side': side,
          'spm': _smoothedSpm!,
          'pick_in_time_ms': result.pickInTimeMs,
          'pick_out_time_ms': result.pickOutTimeMs,
          'pick_in_pitch': result.pitch,
          'pick_in_roll': result.roll,
          'pick_out_pitch': result.pickOutPitch,
          'pick_out_roll': result.pickOutRoll,
          'client_sent_ms': DateTime.now().millisecondsSinceEpoch,
        });
      }
    } else if (_accelBuffer.length >= 50) {
      _smoothedSpm = null;
    }

    if (isSteer && !isSoloMode && wsConnectionState == WsConnectionState.connected) {
      _broadcastSteerBoatStatus();
    }

    _safeNotify();
  }

  bool calibrate() {
    final source = _rawAccelBuffer.isNotEmpty ? _rawAccelBuffer : _accelBuffer;
    if (source.isEmpty) {
      if (isSimulationMode) {
        _pitchOffset = 0.0;
        _rollOffset = 0.0;
        isCalibrated = true;
        lastCalibratedAt = DateTime.now();
        _safeNotify();
        return true;
      }
      return false;
    }

    final sampleCount = min(25, source.length);
    final recent = source.sublist(source.length - sampleCount);
    double sumX = 0, sumY = 0, sumZ = 0;
    for (final s in recent) {
      sumX += s.x;
      sumY += s.y;
      sumZ += s.z;
    }
    final avgX = sumX / sampleCount;
    final avgY = sumY / sampleCount;
    final avgZ = sumZ / sampleCount;

    _pitchOffset = atan2(avgY, sqrt(avgX * avgX + avgZ * avgZ)) * 180 / pi;
    _rollOffset = atan2(-avgX, avgZ) * 180 / pi;
    isCalibrated = true;
    lastCalibratedAt = DateTime.now();
    _safeNotify();
    return true;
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
