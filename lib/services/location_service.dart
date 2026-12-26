import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import '../utils/geofence_calculator.dart';
import '../models/trajectory.dart';
import 'gpx_replay_location_client.dart';

enum RaceState {
  waiting,
  racing,
  finished,
}

enum GpsStatus {
  unknown,
  disabled,
  permissionDenied,
  permissionDeniedForever,
  acquiring,
  locked,
  simulated,
}

abstract class LocationClient {
  Future<bool> isLocationServiceEnabled();
  Future<LocationPermission> checkPermission();
  Future<LocationPermission> requestPermission();
  Future<Position?> getCurrentPosition({LocationSettings? locationSettings});
  Stream<Position> getPositionStream({LocationSettings? locationSettings});
  double distanceBetween(
    double startLatitude,
    double startLongitude,
    double endLatitude,
    double endLongitude,
  );
}

class GeolocatorLocationClient implements LocationClient {
  const GeolocatorLocationClient();

  @override
  Future<bool> isLocationServiceEnabled() => Geolocator.isLocationServiceEnabled();

  @override
  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();

  @override
  Future<LocationPermission> requestPermission() => Geolocator.requestPermission();

  @override
  Future<Position?> getCurrentPosition({LocationSettings? locationSettings}) =>
      Geolocator.getCurrentPosition(locationSettings: locationSettings);

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      Geolocator.getPositionStream(locationSettings: locationSettings);

  @override
  double distanceBetween(
    double startLatitude,
    double startLongitude,
    double endLatitude,
    double endLongitude,
  ) =>
      Geolocator.distanceBetween(startLatitude, startLongitude, endLatitude, endLongitude);
}

class LocationService extends ChangeNotifier {
  static const double _maxAcceptedAccuracyMeters = 25.0;
  static const double _maxPlausibleSpeedMps = 12.0; // ~43 km/h upper bound for gig rowing
  static const double _minCrossingSpeedMps = 0.5;
  static const Duration _maxFixAgeForGate = Duration(seconds: 10);

  LocationClient _locationClient;

  LocationService({LocationClient? locationClient})
      : _locationClient = locationClient ?? const GeolocatorLocationClient();

  LocationClient get locationClient => _locationClient;
  bool get isSimulationMode => _locationClient is GpxReplayLocationClient;
  GpxReplayLocationClient? get replayClient =>
      _locationClient is GpxReplayLocationClient ? _locationClient as GpxReplayLocationClient : null;

  PointLatLng? _previousLocation;
  DateTime? _previousTimestamp;
  PointLatLng? get currentLocation => _lastPosition != null
      ? PointLatLng(_lastPosition!.latitude, _lastPosition!.longitude)
      : _previousLocation;
  Position? _lastPosition;
  Position? get lastPosition => _lastPosition;
  DateTime? _lastFixReceivedAt;
  DateTime? get lastFixReceivedAt => _lastFixReceivedAt;

  /// Interpolated crossing timestamp for the most recent gate-triggered start or finish.
  DateTime? lastGateCrossingTimestamp;

  /// True when the last transition into `racing` or `finished` came from a real GPS gate crossing.
  bool lastTransitionWasGateTriggered = false;

  double get currentHeading => _lastPosition?.heading ?? 0.0;
  double get currentSpeedKmh {
    if (_lastPosition == null) return 0.0;
    if (!isSimulationMode && _lastFixReceivedAt != null) {
      if (DateTime.now().difference(_lastFixReceivedAt!).inSeconds > 5) {
        return 0.0;
      }
    }
    return _lastPosition!.speed > 0 ? _lastPosition!.speed * 3.6 : 0.0;
  }

  double? get gpsAccuracyMeters => _lastPosition?.accuracy;

  GpsStatus _gpsStatus = GpsStatus.unknown;
  GpsStatus get gpsStatus => _gpsStatus;
  String? _gpsErrorMessage;
  String? get gpsErrorMessage => _gpsErrorMessage;

  RaceState currentState = RaceState.waiting;
  Trajectory? currentTrajectory;

  final _raceStateController = StreamController<RaceState>.broadcast();
  Stream<RaceState> get raceStateStream => _raceStateController.stream;

  final _distanceTargetController = StreamController<double?>.broadcast();
  Stream<double?> get distanceToTargetStream => _distanceTargetController.stream;

  StreamSubscription<Position>? _positionSubscription;
  List<Trajectory> activeTrajectories = [];

  void _setGpsStatus(GpsStatus status, [String? errorMessage]) {
    _gpsStatus = status;
    _gpsErrorMessage = errorMessage;
    notifyListeners();
  }

  void setLocationClient(LocationClient client) {
    _locationClient = client;
    if (client is GpxReplayLocationClient) {
      _gpsStatus = GpsStatus.simulated;
      _gpsErrorMessage = null;
    } else {
      _gpsStatus = GpsStatus.unknown;
    }
    if (_positionSubscription != null && activeTrajectories.isNotEmpty) {
      final trajectories = List<Trajectory>.from(activeTrajectories);
      _positionSubscription?.cancel();
      _positionSubscription = null;
      startTracking(trajectories);
    }
    notifyListeners();
  }

  Future<void> enableGpxSimulation({
    String assetPath = 'assets/gpx/bridge_to_bridge.gpx',
    Duration baseInterval = const Duration(milliseconds: 500),
    double speedMultiplier = 1.0,
  }) async {
    final client = await GpxReplayLocationClient.fromAsset(
      assetPath,
      baseInterval: baseInterval,
      speedMultiplier: speedMultiplier,
    );
    setLocationClient(client);
  }

  void disableGpxSimulation() {
    if (_locationClient is GpxReplayLocationClient) {
      (_locationClient as GpxReplayLocationClient).dispose();
    }
    setLocationClient(const GeolocatorLocationClient());
  }

  double distanceBetween(
    double startLatitude,
    double startLongitude,
    double endLatitude,
    double endLongitude,
  ) {
    return _locationClient.distanceBetween(
      startLatitude,
      startLongitude,
      endLatitude,
      endLongitude,
    );
  }

  Future<bool> _ensureLocationReady() async {
    if (isSimulationMode) {
      _setGpsStatus(GpsStatus.simulated);
      return true;
    }

    final serviceEnabled = await _locationClient.isLocationServiceEnabled();
    if (!serviceEnabled) {
      _setGpsStatus(GpsStatus.disabled, 'Locatievoorzieningen (GPS) staan uit.');
      return false;
    }

    var permission = await _locationClient.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await _locationClient.requestPermission();
      if (permission == LocationPermission.denied) {
        _setGpsStatus(GpsStatus.permissionDenied, 'Locatietoestemming geweigerd.');
        return false;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      _setGpsStatus(
        GpsStatus.permissionDeniedForever,
        'Locatietoestemming permanent geweigerd. Schakel dit in via Instellingen.',
      );
      return false;
    }

    _setGpsStatus(GpsStatus.acquiring);
    return true;
  }

  Future<void> fetchCurrentLocation() async {
    final ready = await _ensureLocationReady();
    if (!ready) return;

    try {
      final position = await _locationClient.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.low),
      );
      if (position != null) {
        _lastPosition = position;
        _lastFixReceivedAt = DateTime.now();
        // Do NOT seed _previousLocation from an old low-accuracy fix (prevents false start crossings).
        _gpsStatus = isSimulationMode ? GpsStatus.simulated : GpsStatus.locked;
        _gpsErrorMessage = null;
        notifyListeners();
      }
    } catch (_) {}
  }

  LocationSettings _buildTrackingSettings() =>
      buildTrackingSettingsForPlatform(defaultTargetPlatform);

  static LocationSettings buildTrackingSettingsForPlatform(TargetPlatform platform) {
    if (platform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(milliseconds: 1000),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Brug tot Brug GPS actief',
          notificationText: 'Race-timing en brugdetectie lopen op de achtergrond.',
          enableWakeLock: true,
        ),
      );
    }
    if (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        activityType: ActivityType.fitness,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
    );
  }

  Future<void> startTracking(List<Trajectory> trajectories) async {
    activeTrajectories = trajectories;
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    _previousLocation = null;
    _previousTimestamp = null;

    final ready = await _ensureLocationReady();
    if (!ready) return;

    _positionSubscription = _locationClient
        .getPositionStream(locationSettings: _buildTrackingSettings())
        .listen(
      (Position position) {
        final receivedAt = DateTime.now();
        _lastPosition = position;
        _lastFixReceivedAt = receivedAt;
        _gpsStatus = isSimulationMode ? GpsStatus.simulated : GpsStatus.locked;
        _gpsErrorMessage = null;

        final currentLocation = PointLatLng(position.latitude, position.longitude);
        final fixTime = position.timestamp;

        if (currentState == RaceState.waiting || currentState == RaceState.racing) {
          _updateDistanceToTarget(currentLocation);
        }

        // Guard against poor-accuracy fixes causing false crossings without discarding _previousLocation.
        final hasAcceptableAccuracy =
            isSimulationMode || (position.accuracy >= 0 && position.accuracy <= _maxAcceptedAccuracyMeters);
        if (!hasAcceptableAccuracy) {
          notifyListeners();
          return;
        }

        if (_previousLocation != null && _previousTimestamp != null) {
          final segMeters = _locationClient.distanceBetween(
            _previousLocation!.latitude,
            _previousLocation!.longitude,
            currentLocation.latitude,
            currentLocation.longitude,
          );
          final dtMs = fixTime.difference(_previousTimestamp!).inMilliseconds;
          final dtSec = dtMs > 0 ? dtMs / 1000.0 : 0.0;

          // Ignore microscopic jitter (< 1m) without advancing _previousLocation, BUT refresh
          // _previousTimestamp so lying still near the start bridge for >10s never rejects
          // the actual start crossing!
          if (segMeters < 1.0) {
            _previousTimestamp = fixTime;
            notifyListeners();
            return;
          }

          // Reject impossible GPS teleport spikes (> 12 m/s over intervals >= 0.25s)
          final impliedSpeedMps = dtSec >= 0.25 ? segMeters / dtSec : position.speed;
          final isPlausibleSegment = isSimulationMode ||
              (dtMs >= 0 &&
                  dtMs <= _maxFixAgeForGate.inMilliseconds &&
                  (dtSec < 0.25 || impliedSpeedMps <= _maxPlausibleSpeedMps));

          // Use reported GPS speed when valid (>0), otherwise fall back to implied segment speed
          // so a `-1` speed fix never causes a missed gate crossing!
          final effectiveSpeedMps = position.speed > 0
              ? position.speed
              : (dtSec > 0 ? segMeters / dtSec : _minCrossingSpeedMps);

          if (isPlausibleSegment && effectiveSpeedMps >= _minCrossingSpeedMps) {
            if (currentState == RaceState.waiting) {
              _checkForStartCrossing(currentLocation, fixTime);
            } else if (currentState == RaceState.racing && currentTrajectory != null) {
              _checkForFinishCrossing(currentLocation, fixTime);
            }
          }
        }

        _previousLocation = currentLocation;
        _previousTimestamp = fixTime;
        notifyListeners();
      },
      onError: (Object err) {
        _setGpsStatus(GpsStatus.acquiring, 'GPS signaal verstoord: $err');
      },
    );
  }

  /// Manually starts the race (useful when GPS start bridge crossing isn't desired
  /// or for free training sessions).
  void manualStart(Trajectory trajectory) {
    if (currentState == RaceState.racing) return;
    lastTransitionWasGateTriggered = false;
    lastGateCrossingTimestamp = null;
    currentTrajectory = trajectory;
    currentState = RaceState.racing;
    _raceStateController.add(RaceState.racing);
    if (_previousLocation != null) {
      _updateDistanceToTarget(_previousLocation!);
    }
    notifyListeners();
  }

  /// Manually finishes an active race.
  void manualFinish() {
    if (currentState != RaceState.racing) return;
    lastTransitionWasGateTriggered = false;
    lastGateCrossingTimestamp = null;
    currentState = RaceState.finished;
    _raceStateController.add(RaceState.finished);
    notifyListeners();
  }

  /// Resets the race back to waiting (e.g. false start, GPX replay from start, or Run 2).
  void resetRaceState() {
    currentState = RaceState.waiting;
    currentTrajectory = null;
    _previousLocation = null;
    _previousTimestamp = null;
    lastTransitionWasGateTriggered = false;
    lastGateCrossingTimestamp = null;
    _raceStateController.add(RaceState.waiting);
    _distanceTargetController.add(null);
    notifyListeners();
  }

  void stopTracking() {
    _positionSubscription?.cancel();
    _positionSubscription = null;
    _previousLocation = null;
    _previousTimestamp = null;
    _lastPosition = null;
    _lastFixReceivedAt = null;
    lastTransitionWasGateTriggered = false;
    lastGateCrossingTimestamp = null;
    currentState = RaceState.waiting;
    currentTrajectory = null;
    activeTrajectories = [];
    if (!_raceStateController.isClosed) {
      _raceStateController.add(RaceState.waiting);
    }
    if (!_distanceTargetController.isClosed) {
      _distanceTargetController.add(null);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    stopTracking();
    if (_locationClient is GpxReplayLocationClient) {
      (_locationClient as GpxReplayLocationClient).dispose();
    }
    _raceStateController.close();
    _distanceTargetController.close();
    super.dispose();
  }

  void _updateDistanceToTarget(PointLatLng currentLocation) {
    if (currentState == RaceState.waiting) {
      if (activeTrajectories.isEmpty) {
        _distanceTargetController.add(null);
        return;
      }

      double minDistance = double.infinity;
      for (final trajectory in activeTrajectories) {
        final startCenterLat = (trajectory.startNorthLat + trajectory.startSouthLat) / 2;
        final startCenterLng = (trajectory.startNorthLng + trajectory.startSouthLng) / 2;

        final distance = _locationClient.distanceBetween(
          currentLocation.latitude,
          currentLocation.longitude,
          startCenterLat,
          startCenterLng,
        );

        if (distance < minDistance) {
          minDistance = distance;
        }
      }
      _distanceTargetController.add(minDistance);
    } else if (currentState == RaceState.racing && currentTrajectory != null) {
      final finishCenterLat =
          (currentTrajectory!.finishNorthLat + currentTrajectory!.finishSouthLat) / 2;
      final finishCenterLng =
          (currentTrajectory!.finishNorthLng + currentTrajectory!.finishSouthLng) / 2;

      final distance = _locationClient.distanceBetween(
        currentLocation.latitude,
        currentLocation.longitude,
        finishCenterLat,
        finishCenterLng,
      );

      _distanceTargetController.add(distance);
    } else {
      _distanceTargetController.add(null);
    }
  }

  DateTime _interpolateTimestamp(DateTime prevTime, DateTime currTime, double fraction) {
    final dtMs = currTime.difference(prevTime).inMilliseconds;
    if (dtMs <= 0) return currTime;
    return prevTime.add(Duration(milliseconds: (dtMs * fraction).round()));
  }

  void _checkForStartCrossing(PointLatLng currentLocation, DateTime fixTime) {
    if (_previousLocation == null || _previousTimestamp == null) return;

    for (final trajectory in activeTrajectories) {
      final fraction = GeofenceCalculator.crossingFraction(
        boundary: LineSegment(
          PointLatLng(trajectory.startNorthLat, trajectory.startNorthLng),
          PointLatLng(trajectory.startSouthLat, trajectory.startSouthLng),
        ),
        path: LineSegment(_previousLocation!, currentLocation),
        expectedBearing: trajectory.startDirectionBearing,
      );

      if (fraction != null) {
        lastTransitionWasGateTriggered = true;
        lastGateCrossingTimestamp = _interpolateTimestamp(_previousTimestamp!, fixTime, fraction);
        currentState = RaceState.racing;
        currentTrajectory = trajectory;
        _raceStateController.add(RaceState.racing);
        notifyListeners();
        break;
      }
    }
  }

  void _checkForFinishCrossing(PointLatLng currentLocation, DateTime fixTime) {
    if (_previousLocation == null || _previousTimestamp == null || currentTrajectory == null) {
      return;
    }

    final fraction = GeofenceCalculator.crossingFraction(
      boundary: LineSegment(
        PointLatLng(currentTrajectory!.finishNorthLat, currentTrajectory!.finishNorthLng),
        PointLatLng(currentTrajectory!.finishSouthLat, currentTrajectory!.finishSouthLng),
      ),
      path: LineSegment(_previousLocation!, currentLocation),
      expectedBearing: currentTrajectory!.finishDirectionBearing,
    );

    if (fraction != null) {
      lastTransitionWasGateTriggered = true;
      lastGateCrossingTimestamp = _interpolateTimestamp(_previousTimestamp!, fixTime, fraction);
      currentState = RaceState.finished;
      _raceStateController.add(RaceState.finished);
      notifyListeners();
    }
  }
}
