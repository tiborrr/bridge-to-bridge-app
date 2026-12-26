import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import '../models/rowing_models.dart';
import '../models/trajectory.dart';
import '../models/user_models.dart';
import '../utils/result.dart';
import 'demo_data.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;

  ApiException(this.statusCode, this.message);

  @override
  String toString() {
    return 'ApiException ($statusCode): $message';
  }
}

class AuthenticatedClient extends http.BaseClient {
  final ApiService apiService;
  final http.Client _inner;

  AuthenticatedClient(this.apiService, this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final token = await apiService.getValidToken();
    if (token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    return _inner.send(request).timeout(ApiService.requestTimeout);
  }
}

class ApiService {
  static const Duration requestTimeout = Duration(seconds: 10);

  static String get baseUrl =>
      '${dotenv.env['API_BASE_URL'] ?? 'https://brug-tot-brug.casteleijn.com'}/api/v1';
  static String get keycloakUrl =>
      dotenv.env['KEYCLOAK_URL'] ?? 'https://auth.brug-tot-brug.casteleijn.com/realms/bridge-realm';
  static const String clientId = 'bridge-client';
  static const String redirectUrl = 'bridgeapp://login-callback';
  static String get discoveryUrl => '$keycloakUrl/.well-known/openid-configuration';

  final FlutterAppAuth _appAuth;
  final FlutterSecureStorage _secureStorage;
  late final AuthenticatedClient _httpClient;
  final http.Client _baseHttpClient;
  final DemoDataStore _demoStore = DemoDataStore();

  ApiService({
    FlutterAppAuth? appAuth,
    FlutterSecureStorage? secureStorage,
    http.Client? httpClient,
  })  : _appAuth = appAuth ?? const FlutterAppAuth(),
        _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _baseHttpClient = httpClient ?? http.Client() {
    _httpClient = AuthenticatedClient(this, _baseHttpClient);
  }

  String? _accessToken;
  String? _refreshToken;
  DateTime? _accessTokenExpiration;
  Future<bool>? _refreshFuture;
  bool _isDemoMode = false;

  bool get isDemoMode => _isDemoMode;
  bool get isAuthenticated => _accessToken != null;
  String? get currentAccessToken => _accessToken;

  void enterDemoMode() {
    _isDemoMode = true;
  }

  void exitDemoMode() {
    _isDemoMode = false;
  }

  Future<bool> initAuth() async {
    _accessToken = await _secureStorage.read(key: 'access_token');
    _refreshToken = await _secureStorage.read(key: 'refresh_token');
    final expiresStr = await _secureStorage.read(key: 'access_token_expiration');

    if (expiresStr != null) {
      _accessTokenExpiration = DateTime.tryParse(expiresStr);
    }

    if (_accessToken == null) return false;

    try {
      await getValidToken();
      _isDemoMode = false;
      return true;
    } catch (e) {
      // Only treat the user as logged out if the server explicitly revoked/rejected the token
      // and cleared credentials. On transient network/offline failures, keep the user signed in
      // so they can still start an offline race using cached teams & courses.
      if (_accessToken != null) {
        _isDemoMode = false;
        return true;
      }
      return false;
    }
  }

  Future<String?> getValidToken() async {
    if (_accessToken == null) {
      throw Exception('Je sessie is verlopen. Log alsjeblieft opnieuw in.');
    }

    // Check expiration using UTC and a 2-minute safety margin
    if (_accessTokenExpiration != null &&
        DateTime.now()
            .toUtc()
            .isAfter(_accessTokenExpiration!.toUtc().subtract(const Duration(minutes: 2)))) {
      if (_refreshFuture != null) {
        await _refreshFuture;
      } else {
        _refreshFuture = _refreshTokens();
        try {
          await _refreshFuture;
        } finally {
          _refreshFuture = null;
        }
      }
    }

    if (_accessToken == null) {
      throw Exception('Je sessie is verlopen. Log alsjeblieft opnieuw in.');
    }
    return _accessToken;
  }

  /// Returns true only when an OAuth error indicates the refresh token itself was
  /// rejected/revoked by Keycloak (`invalid_grant`, `invalid_token`, `unauthorized_client`).
  /// Transient network, DNS, timeout, or 5xx errors return false so credentials are preserved!
  bool _isTerminalAuthRejection(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('invalid_grant') ||
        msg.contains('invalid_token') ||
        msg.contains('unauthorized_client') ||
        msg.contains('session not active') ||
        msg.contains('token is not active');
  }

  Future<bool> _refreshTokens() async {
    if (_refreshToken == null) return false;

    try {
      final TokenResponse response = await _appAuth.token(TokenRequest(
        clientId,
        redirectUrl,
        discoveryUrl: discoveryUrl,
        refreshToken: _refreshToken,
        scopes: ['openid', 'profile', 'email'],
        allowInsecureConnections: kDebugMode,
      ));

      if (response.accessToken != null) {
        debugPrint('Token refreshed successfully.');
        await _saveTokens(response);
        return true;
      } else {
        debugPrint('Failed to refresh token: No tokens received.');
      }
    } catch (e) {
      debugPrint('Exception during token refresh: $e');
      if (_isTerminalAuthRejection(e)) {
        await logout();
      }
    }
    return false;
  }

  Future<Result<void, Exception>> loginWithOidc() async {
    try {
      final result = await _appAuth.authorizeAndExchangeCode(
        AuthorizationTokenRequest(
          clientId,
          redirectUrl,
          discoveryUrl: discoveryUrl,
          scopes: ['openid', 'profile', 'email'],
          allowInsecureConnections: kDebugMode,
        ),
      );

      if (result.accessToken != null) {
        debugPrint('Logged in successfully.');
        await _saveTokens(result);
        _isDemoMode = false;
        return const Success(null);
      } else {
        return Failure(Exception('Inloggen is geannuleerd.'));
      }
    } catch (e) {
      debugPrint('Exception during login: $e');
      return Failure(Exception('Auth error: $e'));
    }
  }

  Future<void> _saveTokens(TokenResponse response) async {
    _accessToken = response.accessToken;
    _refreshToken = response.refreshToken;
    _accessTokenExpiration = response.accessTokenExpirationDateTime;

    await _secureStorage.write(key: 'access_token', value: _accessToken);
    if (_refreshToken != null) {
      await _secureStorage.write(key: 'refresh_token', value: _refreshToken);
    }
    if (_accessTokenExpiration != null) {
      await _secureStorage.write(
        key: 'access_token_expiration',
        value: _accessTokenExpiration!.toIso8601String(),
      );
    }
  }

  // --- Generic HTTP Wrappers with 401 refresh retry ---

  dynamic _handleResponse(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return null;
      return jsonDecode(response.body);
    } else {
      throw ApiException(response.statusCode, response.body);
    }
  }

  Future<http.Response> _sendWithRetry(Future<http.Response> Function() requestFn) async {
    var response = await requestFn();
    if (response.statusCode == 401 && _refreshToken != null) {
      final refreshed = await _refreshTokens();
      if (refreshed) {
        response = await requestFn();
      }
    }
    return response;
  }

  Future<dynamic> _get(String endpoint) async {
    final response = await _sendWithRetry(() => _httpClient.get(Uri.parse('$baseUrl$endpoint')));
    return _handleResponse(response);
  }

  Future<dynamic> _post(String endpoint, {Map<String, dynamic>? body}) async {
    final response = await _sendWithRetry(
      () => _httpClient.post(
        Uri.parse('$baseUrl$endpoint'),
        headers: {'Content-Type': 'application/json'},
        body: body != null ? jsonEncode(body) : null,
      ),
    );
    return _handleResponse(response);
  }

  Future<dynamic> _put(String endpoint, {Map<String, dynamic>? body}) async {
    final response = await _sendWithRetry(
      () => _httpClient.put(
        Uri.parse('$baseUrl$endpoint'),
        headers: {'Content-Type': 'application/json'},
        body: body != null ? jsonEncode(body) : null,
      ),
    );
    return _handleResponse(response);
  }

  Future<dynamic> _patch(String endpoint, {Map<String, dynamic>? body}) async {
    final response = await _sendWithRetry(
      () => _httpClient.patch(
        Uri.parse('$baseUrl$endpoint'),
        headers: {'Content-Type': 'application/json'},
        body: body != null ? jsonEncode(body) : null,
      ),
    );
    return _handleResponse(response);
  }

  Future<dynamic> _delete(String endpoint) async {
    final response = await _sendWithRetry(() => _httpClient.delete(Uri.parse('$baseUrl$endpoint')));
    return _handleResponse(response);
  }

  // --- Endpoints ---

  Future<Result<LiveTelemetry, Exception>> fetchLiveDashboard() async {
    if (_isDemoMode) {
      return Success(LiveTelemetry(
        speedKmh: 12.2,
        strokeRate: 29,
        heartRate: 158,
        distanceKm: 1.4,
        timeLeadSeconds: -3,
        userProgressPercent: 50,
        opponentProgressPercent: 48,
        opponent: TeamInfo(id: 'demo-team-ijssel', name: 'IJsselster', boatType: 'Kuikensloep'),
      ));
    }
    try {
      final data = await _get('/dashboard/live');
      return Success(LiveTelemetry.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<TrajectoryBenchmark, Exception>> fetchTrajectoryBenchmark(
    String trajectoryId, {
    String? teamId,
    String? boatType,
  }) async {
    if (_isDemoMode) {
      return Success(_demoStore.benchmarkFor(trajectoryId, teamId: teamId));
    }
    try {
      final params = <String, String>{};
      if (teamId != null && teamId.isNotEmpty) params['team_id'] = teamId;
      if (boatType != null && boatType.isNotEmpty) params['boat_type'] = boatType;
      final query = params.isEmpty
          ? ''
          : '?${params.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
      final data = await _get('/trajectories/$trajectoryId/benchmark$query');
      return Success(TrajectoryBenchmark.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<List<LeaderboardEntry>, Exception>> fetchLeaderboard({
    String? trajectoryId,
    String? boatType,
  }) async {
    if (_isDemoMode) {
      return Success(_demoStore.leaderboardFor(trajectoryId, boatType: boatType));
    }
    try {
      final params = <String, String>{};
      if (trajectoryId != null && trajectoryId.isNotEmpty) {
        params['trajectory_id'] = trajectoryId;
      }
      if (boatType != null && boatType.isNotEmpty) {
        params['boat_type'] = boatType;
      }
      final query = params.isEmpty
          ? ''
          : '?${params.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
      final data = await _get('/leaderboard/$query');
      return Success(
        List<LeaderboardEntry>.from((data as List).map((model) => LeaderboardEntry.fromJson(model))),
      );
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<List<HistorySession>, Exception>> fetchHistory({
    String? teamId,
    String? trajectoryId,
    String scope = 'all',
  }) async {
    if (_isDemoMode) {
      var list = List<HistorySession>.from(_demoStore.history);
      if (teamId != null && teamId.isNotEmpty) {
        list = list.where((h) => h.teamId == teamId).toList();
      }
      if (trajectoryId != null && trajectoryId.isNotEmpty) {
        list = list.where((h) => h.trajectoryId == trajectoryId).toList();
      }
      list.sort((a, b) => b.date.compareTo(a.date));
      return Success(list);
    }
    try {
      final params = <String, String>{'scope': scope};
      if (teamId != null && teamId.isNotEmpty) params['team_id'] = teamId;
      if (trajectoryId != null && trajectoryId.isNotEmpty) params['trajectory_id'] = trajectoryId;
      final query =
          '?${params.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
      final data = await _get('/history/$query');
      return Success(
        List<HistorySession>.from((data as List).map((model) => HistorySession.fromJson(model))),
      );
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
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
    if (_isDemoMode) {
      final mins = (totalTimeSeconds ~/ 60).toString().padLeft(2, '0');
      final secs = (totalTimeSeconds % 60).toStringAsFixed(1).padLeft(4, '0');
      final team = _demoStore.teams.where((t) => t.id == teamId).firstOrNull;
      final traj = _demoStore.trajectories.where((t) => t.id == trajectoryId).firstOrNull;
      if (clientSessionId != null) {
        final existing = _demoStore.history
            .where((h) => h.clientSessionId == clientSessionId)
            .firstOrNull;
        if (existing != null) return Success(existing);
      }
      final session = HistorySession(
        id: 'demo-session-${DateTime.now().millisecondsSinceEpoch}',
        date: endTime.toUtc(),
        segmentName: traj?.name ?? 'Deventer Brug tot Brug',
        trajectoryId: trajectoryId,
        teamId: team?.id ?? teamId,
        teamName: team?.name ?? 'Solo Training',
        boatType: team?.boatType ?? 'Stokvisvaarder',
        timeStr: '$mins:$secs',
        totalTimeSeconds: totalTimeSeconds,
        averageSpeedKmh: averageSpeedKmh ?? 0.0,
        averageStrokeRate: averageStrokeRate?.round() ?? 0,
        syncScore: syncScore,
        windConditions: windConditions,
        weatherConditions: weatherConditions,
        notes: notes,
        timingSource: timingSource,
        isValidForRanking: isValidForRanking && timingSource == 'gate',
        clientSessionId: clientSessionId,
        splits: splits,
        personalSyncPct: personalSyncPct,
        personalAvgOffsetMs: personalAvgOffsetMs,
      );
      _demoStore.history.insert(0, session);
      return Success(session);
    }
    try {
      final body = <String, dynamic>{
        'team_id': teamId,
        'trajectory_id': trajectoryId,
        'start_time': startTime.toUtc().toIso8601String(),
        'end_time': endTime.toUtc().toIso8601String(),
        'total_time_seconds': totalTimeSeconds,
        if (averageSpeedKmh != null) 'average_speed_kmh': averageSpeedKmh,
        if (averageStrokeRate != null) 'average_stroke_rate': averageStrokeRate,
        if (syncScore != null) 'sync_score': syncScore,
        if (windConditions != null && windConditions.isNotEmpty) 'wind_conditions': windConditions,
        if (weatherConditions != null && weatherConditions.isNotEmpty)
          'weather_conditions': weatherConditions,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
        if (clientSessionId != null && clientSessionId.isNotEmpty)
          'client_session_id': clientSessionId,
        'timing_source': timingSource,
        'is_valid_for_ranking': isValidForRanking && timingSource == 'gate',
        if (splits.isNotEmpty) 'splits': splits.map((s) => s.toJson()).toList(),
        if (personalSyncPct != null) 'personal_sync_pct': personalSyncPct,
        if (personalAvgOffsetMs != null) 'personal_avg_offset_ms': personalAvgOffsetMs,
      };
      final data = await _post('/history/', body: body);
      return Success(HistorySession.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<HistorySession, Exception>> updateHistorySession(
    String sessionId, {
    String? windConditions,
    String? weatherConditions,
    String? notes,
  }) async {
    if (_isDemoMode) {
      final idx = _demoStore.history.indexWhere((s) => s.id == sessionId);
      if (idx == -1) return Failure(Exception('Sessie niet gevonden'));
      final prev = _demoStore.history[idx];
      final updated = HistorySession(
        id: prev.id,
        date: prev.date,
        segmentName: prev.segmentName,
        timeStr: prev.timeStr,
        averageSpeedKmh: prev.averageSpeedKmh,
        averageStrokeRate: prev.averageStrokeRate,
        trajectoryId: prev.trajectoryId,
        teamId: prev.teamId,
        teamName: prev.teamName,
        boatType: prev.boatType,
        totalTimeSeconds: prev.totalTimeSeconds,
        syncScore: prev.syncScore,
        windConditions: windConditions ?? prev.windConditions,
        weatherConditions: weatherConditions ?? prev.weatherConditions,
        notes: notes ?? prev.notes,
        isPersonalBest: prev.isPersonalBest,
      );
      _demoStore.history[idx] = updated;
      return Success(updated);
    }
    try {
      final body = <String, dynamic>{
        if (windConditions != null) 'wind_conditions': windConditions,
        if (weatherConditions != null) 'weather_conditions': weatherConditions,
        if (notes != null) 'notes': notes,
      };
      final data = await _patch('/history/$sessionId', body: body);
      return Success(HistorySession.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<void, Exception>> deleteHistorySession(String sessionId) async {
    if (_isDemoMode) {
      _demoStore.history.removeWhere((s) => s.id == sessionId);
      return const Success(null);
    }
    try {
      await _delete('/history/$sessionId');
      return const Success(null);
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<List<Trajectory>, Exception>> fetchTrajectories() async {
    if (_isDemoMode) {
      return Success(List<Trajectory>.from(_demoStore.trajectories));
    }
    try {
      final data = await _get('/trajectories/');
      return Success(
        List<Trajectory>.from((data as List).map((model) => Trajectory.fromJson(model))),
      );
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<Trajectory, Exception>> createTrajectory(Trajectory trajectory) async {
    if (_isDemoMode) {
      final created = Trajectory(
        id: 'demo-traj-${DateTime.now().millisecondsSinceEpoch}',
        name: trajectory.name,
        startBridgeName: trajectory.startBridgeName,
        startNorthLat: trajectory.startNorthLat,
        startNorthLng: trajectory.startNorthLng,
        startSouthLat: trajectory.startSouthLat,
        startSouthLng: trajectory.startSouthLng,
        startDirectionBearing: trajectory.startDirectionBearing,
        finishBridgeName: trajectory.finishBridgeName,
        finishNorthLat: trajectory.finishNorthLat,
        finishNorthLng: trajectory.finishNorthLng,
        finishSouthLat: trajectory.finishSouthLat,
        finishSouthLng: trajectory.finishSouthLng,
        finishDirectionBearing: trajectory.finishDirectionBearing,
      );
      _demoStore.trajectories.add(created);
      return Success(created);
    }
    try {
      final data = await _post('/trajectories/', body: trajectory.toJson());
      return Success(Trajectory.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<Trajectory, Exception>> updateTrajectory(Trajectory trajectory) async {
    if (_isDemoMode) {
      final idx = _demoStore.trajectories.indexWhere((t) => t.id == trajectory.id);
      if (idx != -1) {
        _demoStore.trajectories[idx] = trajectory;
      }
      return Success(trajectory);
    }
    try {
      final data = await _put('/trajectories/${trajectory.id}', body: trajectory.toJson());
      return Success(Trajectory.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<void, Exception>> deleteTrajectory(String id) async {
    if (_isDemoMode) {
      _demoStore.trajectories.removeWhere((t) => t.id == id);
      return const Success(null);
    }
    try {
      await _delete('/trajectories/$id');
      return const Success(null);
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  // --- Users & Profiles ---

  Future<Result<UserProfile, Exception>> fetchUserProfile() async {
    if (_isDemoMode) {
      return Success(UserProfile(
        id: _demoStore.profile.id,
        keycloakId: _demoStore.profile.keycloakId,
        email: _demoStore.profile.email,
        name: _demoStore.profile.name,
        preferredPositions: List<String>.from(_demoStore.profile.preferredPositions),
      ));
    }
    try {
      final data = await _get('/users/me/preferences');
      return Success(UserProfile.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<UserProfile, Exception>> updateUserProfile(UserProfile profile) async {
    if (_isDemoMode) {
      _demoStore.profile = UserProfile(
        id: profile.id,
        keycloakId: profile.keycloakId,
        email: profile.email,
        name: profile.name,
        preferredPositions: List<String>.from(profile.preferredPositions),
      );
      return Success(_demoStore.profile);
    }
    try {
      final data = await _put('/users/me/preferences', body: profile.toJson());
      return Success(UserProfile.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  // --- Teams, Members & Invites ---

  Future<Result<List<TeamModel>, Exception>> fetchMyTeams() async {
    if (_isDemoMode) {
      return Success(List<TeamModel>.from(_demoStore.teams));
    }
    try {
      final data = await _get('/teams/');
      return Success(
        List<TeamModel>.from((data as List).map((model) => TeamModel.fromJson(model))),
      );
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<TeamRoster, Exception>> fetchTeamRoster(String teamId) async {
    if (_isDemoMode) {
      return Success(TeamRoster(
        teamId: teamId,
        members: List<TeamMemberModel>.from(_demoStore.teamMembers[teamId] ?? []),
        pendingInvites: List<TeamInviteModel>.from(_demoStore.teamInvites[teamId] ?? []),
      ));
    }
    try {
      final data = await _get('/teams/$teamId/members');
      return Success(TeamRoster.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<TeamModel, Exception>> createTeam(String name, String boatType) async {
    if (_isDemoMode) {
      final team = TeamModel(
        id: 'demo-team-${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        boatType: boatType,
        myRole: 'leader',
        memberCount: 1,
      );
      _demoStore.teams.add(team);
      _demoStore.teamMembers[team.id] = [
        TeamMemberModel(
          userId: _demoStore.profile.id,
          name: _demoStore.profile.name,
          email: _demoStore.profile.email,
          role: 'leader',
          preferredPositions: List<String>.from(_demoStore.profile.preferredPositions),
        ),
      ];
      return Success(team);
    }
    try {
      final data = await _post('/teams/', body: {
        'name': name,
        'boat_type': boatType,
      });
      return Success(TeamModel.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<TeamModel, Exception>> updateTeam(
    String teamId, {
    String? name,
    String? boatType,
  }) async {
    if (_isDemoMode) {
      final idx = _demoStore.teams.indexWhere((t) => t.id == teamId);
      if (idx == -1) return Failure(Exception('Team niet gevonden'));
      final updated = _demoStore.teams[idx].copyWith(name: name, boatType: boatType);
      _demoStore.teams[idx] = updated;
      return Success(updated);
    }
    try {
      final body = <String, dynamic>{
        if (name != null) 'name': name,
        if (boatType != null) 'boat_type': boatType,
      };
      final data = await _patch('/teams/$teamId', body: body);
      return Success(TeamModel.fromJson(data));
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<void, Exception>> deleteTeam(String teamId) async {
    if (_isDemoMode) {
      _demoStore.teams.removeWhere((t) => t.id == teamId);
      _demoStore.teamMembers.remove(teamId);
      _demoStore.teamInvites.remove(teamId);
      return const Success(null);
    }
    try {
      await _delete('/teams/$teamId');
      return const Success(null);
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<void, Exception>> inviteTeamMember(String teamId, String email) async {
    if (_isDemoMode) {
      _demoStore.teamInvites.putIfAbsent(teamId, () => []).add(
            TeamInviteModel(
              id: 'demo-inv-${DateTime.now().millisecondsSinceEpoch}',
              email: email,
              role: 'member',
              invitedAt: DateTime.now(),
            ),
          );
      return const Success(null);
    }
    try {
      await _post('/teams/$teamId/invite', body: {'email': email});
      return const Success(null);
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<void, Exception>> updateMemberRole(
    String teamId,
    String userId,
    String role,
  ) async {
    if (_isDemoMode) {
      final list = _demoStore.teamMembers[teamId];
      if (list != null) {
        final idx = list.indexWhere((m) => m.userId == userId);
        if (idx != -1) {
          final m = list[idx];
          list[idx] = TeamMemberModel(
            userId: m.userId,
            name: m.name,
            email: m.email,
            role: role,
            preferredPositions: m.preferredPositions,
          );
        }
      }
      return const Success(null);
    }
    try {
      await _patch('/teams/$teamId/members/$userId', body: {'role': role});
      return const Success(null);
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<void, Exception>> removeTeamMember(String teamId, String userId) async {
    if (_isDemoMode) {
      _demoStore.teamMembers[teamId]?.removeWhere((m) => m.userId == userId);
      return const Success(null);
    }
    try {
      await _delete('/teams/$teamId/members/$userId');
      return const Success(null);
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<Result<void, Exception>> revokeTeamInvite(String teamId, String inviteId) async {
    if (_isDemoMode) {
      _demoStore.teamInvites[teamId]?.removeWhere((i) => i.id == inviteId);
      return const Success(null);
    }
    try {
      await _delete('/teams/$teamId/invites/$inviteId');
      return const Success(null);
    } on Exception catch (e) {
      return Failure(e);
    } catch (e) {
      return Failure(Exception(e.toString()));
    }
  }

  Future<void> logout() async {
    await _secureStorage.deleteAll();
    _accessToken = null;
    _refreshToken = null;
    _accessTokenExpiration = null;
    _isDemoMode = false;
  }
}
