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
  }) async {
    return await _apiService.fetchTrajectoryBenchmark(trajectoryId, teamId: teamId);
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
    required double averageSpeedKmh,
    required double averageStrokeRate,
    int? syncScore,
    String? windConditions,
    String? weatherConditions,
    String? notes,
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

  /// Persists a failed race upload offline so a hard-earned PR is never lost at the finish bridge.
  Future<void> enqueueFailedUpload(PendingRaceUpload upload) async {
    await _preferencesService.enqueuePendingUpload(upload);
  }

  Future<void> removePendingUpload(String id) async {
    await _preferencesService.removePendingUpload(id);
  }

  Future<List<PendingRaceUpload>> loadPendingUploads() async {
    return await _preferencesService.loadPendingUploads();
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
      );
      if (res is Success) {
        await _preferencesService.removePendingUpload(item.id);
        synced++;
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

  Stream<TeamData> get teamDataStream => _websocketService.teamDataStream;
  Stream<WsConnectionState> get connectionStateStream => _websocketService.connectionStateStream;
  WsConnectionState get connectionState => _websocketService.connectionState;
}
