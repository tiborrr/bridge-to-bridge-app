import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/rowing_models.dart';
import '../services/api_service.dart';
import '../services/user_preferences_service.dart';
import '../services/websocket_service.dart';
import '../utils/result.dart';

class TelemetryRepository {
  final ApiService _apiService;
  final WebsocketService _websocketService;
  final UserPreferencesService _preferencesService;

  /// Incremented whenever a race session is saved, updated, or deleted so History &
  /// Leaderboard screens can automatically refresh even when kept mounted in an IndexedStack.
  final ValueNotifier<int> dataVersion = ValueNotifier<int>(0);

  TelemetryRepository(
    this._apiService,
    this._websocketService, {
    UserPreferencesService? preferencesService,
  }) : _preferencesService = preferencesService ?? UserPreferencesService();

  bool get isDemoMode => _apiService.isDemoMode;

  void _bumpDataVersion() {
    dataVersion.value++;
  }

  Future<Result<LiveTelemetry, Exception>> getLiveDashboard() async {
    return await _apiService.fetchLiveDashboard();
  }

  Future<Result<TrajectoryBenchmark, Exception>> getTrajectoryBenchmark(
    String trajectoryId, {
    String? teamId,
    String? boatType,
  }) async {
    final res = await _apiService.fetchTrajectoryBenchmark(
      trajectoryId,
      teamId: teamId,
      boatType: boatType,
    );
    if (res case Success(value: final data)) {
      unawaited(_preferencesService.cacheBenchmark(trajectoryId, teamId, data));
      return res;
    }
    final cached = await _preferencesService.loadCachedBenchmark(trajectoryId, teamId);
    if (cached != null) {
      return Success(cached);
    }
    return res;
  }

  Future<Result<List<LeaderboardEntry>, Exception>> getLeaderboard({
    String? trajectoryId,
    String? boatType,
  }) async {
    return await _apiService.fetchLeaderboard(
      trajectoryId: trajectoryId,
      boatType: boatType,
    );
  }

  Future<Result<List<HistorySession>, Exception>> getHistory({
    String? teamId,
    String? trajectoryId,
    String scope = 'all',
  }) async {
    return await _apiService.fetchHistory(
      teamId: teamId,
      trajectoryId: trajectoryId,
      scope: scope,
    );
  }

  Future<Result<HistorySession, Exception>> saveRaceSession({
    required String teamId,
    required String trajectoryId,
    required DateTime startTime,
    required DateTime endTime,
    required double totalTimeSeconds,
    double? averageSpeedKmh,
    double? averageStrokeRate,
    int? syncScore,
    String? windConditions,
    String? weatherConditions,
    String? notes,
    String? clientSessionId,
    String timingSource = 'gate',
    bool isValidForRanking = true,
    List<RaceSplit> splits = const [],
    double? personalSyncPct,
    double? personalAvgOffsetMs,
  }) async {
    final result = await _apiService.saveRaceSession(
      teamId: teamId,
      trajectoryId: trajectoryId,
      startTime: startTime,
      endTime: endTime,
      totalTimeSeconds: totalTimeSeconds,
      averageSpeedKmh: averageSpeedKmh,
      averageStrokeRate: averageStrokeRate,
      syncScore: syncScore,
      windConditions: windConditions,
      weatherConditions: weatherConditions,
      notes: notes,
      clientSessionId: clientSessionId,
      timingSource: timingSource,
      isValidForRanking: isValidForRanking,
      splits: splits,
      personalSyncPct: personalSyncPct,
      personalAvgOffsetMs: personalAvgOffsetMs,
    );
    if (result is Success) {
      _bumpDataVersion();
    }
    return result;
  }

  Future<Result<HistorySession, Exception>> updateHistorySession(
    String sessionId, {
    String? windConditions,
    String? weatherConditions,
    String? notes,
  }) async {
    final result = await _apiService.updateHistorySession(
      sessionId,
      windConditions: windConditions,
      weatherConditions: weatherConditions,
      notes: notes,
    );
    if (result is Success) {
      _bumpDataVersion();
    }
    return result;
  }

  Future<Result<void, Exception>> deleteHistorySession(String sessionId) async {
    final result = await _apiService.deleteHistorySession(sessionId);
    if (result is Success) {
      _bumpDataVersion();
    }
    return result;
  }

  // --- Crash Recovery & Offline Queue ---

  Future<void> saveActiveRaceSnapshot(ActiveRaceSnapshot snapshot) async {
    await _preferencesService.saveActiveRaceSnapshot(snapshot);
  }

  Future<ActiveRaceSnapshot?> loadActiveRaceSnapshot() async {
    return await _preferencesService.loadActiveRaceSnapshot();
  }

  Future<void> clearActiveRaceSnapshot() async {
    await _preferencesService.clearActiveRaceSnapshot();
  }

  Future<void> saveCalibration({
    required String mountMode,
    required double pitchOffset,
    required double rollOffset,
    int? lockedAxis,
    double? lockedPolarity,
  }) async {
    await _preferencesService.saveCalibration(
      mountMode: mountMode,
      pitchOffset: pitchOffset,
      rollOffset: rollOffset,
      lockedAxis: lockedAxis,
      lockedPolarity: lockedPolarity,
    );
  }

  Future<void> clearCalibration(String mountMode) async {
    await _preferencesService.clearCalibrationForMount(mountMode);
  }

  /// Persists a race upload offline BEFORE uploading so a hard-earned PR is never lost.
  Future<void> enqueueFailedUpload(PendingRaceUpload upload) async {
    await _preferencesService.enqueuePendingUpload(upload);
  }

  Future<void> removePendingUpload(String id) async {
    await _preferencesService.removePendingUpload(id);
  }

  Future<List<PendingRaceUpload>> loadPendingUploads() async {
    return await _preferencesService.loadPendingUploads();
  }

  Future<void> savePersonalRowerRun(PersonalRowerRun run) async {
    await _preferencesService.savePersonalRowerRun(run);
  }

  Future<List<PersonalRowerRun>> loadPersonalRowerRuns() async {
    return await _preferencesService.loadPersonalRowerRuns();
  }

  /// Attempts to flush all queued offline race uploads; returns how many succeeded.
  Future<int> flushPendingUploads() async {
    final pending = await _preferencesService.loadPendingUploads();
    if (pending.isEmpty) return 0;
    int synced = 0;
    for (final item in pending) {
      final res = await saveRaceSession(
        teamId: item.teamId,
        trajectoryId: item.trajectoryId,
        startTime: item.startTime,
        endTime: item.endTime,
        totalTimeSeconds: item.totalTimeSeconds,
        averageSpeedKmh: item.averageSpeedKmh,
        averageStrokeRate: item.averageStrokeRate,
        syncScore: item.syncScore,
        windConditions: item.windConditions,
        weatherConditions: item.weatherConditions,
        notes: item.notes,
        clientSessionId: item.id,
        timingSource: item.timingSource,
        isValidForRanking: item.isValidForRanking,
        splits: item.splits,
        personalSyncPct: item.personalSyncPct,
        personalAvgOffsetMs: item.personalAvgOffsetMs,
      );
      if (res is Success) {
        await _preferencesService.removePendingUpload(item.id);
        synced++;
      } else if (res case Failure(exception: final e)) {
        // Only drop permanently unprocessable schema payloads (422); keep 404/400/5xx in queue
        // so a temporary proxy or backend blip NEVER silently deletes a recorded race.
        if (e is ApiException && e.statusCode == 422) {
          await _preferencesService.removePendingUpload(item.id);
        }
      }
    }
    return synced;
  }

  // Websocket Passthroughs — uses async token provider so reconnects always refresh expired JWTs.
  void connectToTeam(String teamId) {
    _websocketService.connect(
      teamId,
      authToken: _apiService.currentAccessToken,
      tokenProvider: () async {
        if (_apiService.isDemoMode) return null;
        try {
          return await _apiService.getValidToken();
        } catch (_) {
          return _apiService.currentAccessToken;
        }
      },
    );
  }

  void disconnectTeam() {
    _websocketService.disconnect();
  }

  void sendTelemetry(Map<String, dynamic> payload) {
    _websocketService.sendTelemetry(payload);
  }

  int? toServerTimeMs(int clientMs) => _websocketService.toServerTimeMs(clientMs);
  double? get clockUncertaintyMs => _websocketService.clockUncertaintyMs;

  Stream<TeamData> get teamDataStream => _websocketService.teamDataStream;
  Stream<WsConnectionState> get connectionStateStream => _websocketService.connectionStateStream;
  WsConnectionState get connectionState => _websocketService.connectionState;
}
