import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/rowing_models.dart';
import '../models/trajectory.dart';
import '../models/user_models.dart';

class SavedRowingSetup {
  final String? teamId;
  final String? trajectoryId;
  final String? role; // 'stuur', 'coach', or 'roeier'
  final int seatNumber;
  final String side; // 'port' or 'starboard'
  final bool isStroke;
  final bool hasSavedRowerSeat;
  final String mountMode; // 'oar' or 'hull'
  final bool hapticsEnabled;
  final bool highContrastDaylight;
  final bool orientationLocked;
  final String? lockedOrientationAxis; // 'portrait', 'landscapeLeft', 'landscapeRight'
  final double? calibratedPitchOffset;
  final double? calibratedRollOffset;
  final int? calibratedAxis;
  final double? calibratedPolarity;

  const SavedRowingSetup({
    this.teamId,
    this.trajectoryId,
    this.role,
    this.seatNumber = 4,
    this.side = 'port',
    this.isStroke = false,
    this.hasSavedRowerSeat = false,
    this.mountMode = 'hull',
    this.hapticsEnabled = true,
    this.highContrastDaylight = false,
    this.orientationLocked = false,
    this.lockedOrientationAxis,
    this.calibratedPitchOffset,
    this.calibratedRollOffset,
    this.calibratedAxis,
    this.calibratedPolarity,
  });
}

class ActiveRaceSnapshot {
  final String clientSessionId;
  final String? teamId;
  final String trajectoryId;
  final String role;
  final DateTime startTimeUtc;
  final String timingSource;
  final List<RaceSplit> splits;

  const ActiveRaceSnapshot({
    required this.clientSessionId,
    this.teamId,
    required this.trajectoryId,
    required this.role,
    required this.startTimeUtc,
    this.timingSource = 'gate',
    this.splits = const [],
  });

  Map<String, dynamic> toJson() => {
        'client_session_id': clientSessionId,
        'team_id': teamId,
        'trajectory_id': trajectoryId,
        'role': role,
        'start_time_utc': startTimeUtc.toUtc().toIso8601String(),
        'timing_source': timingSource,
        'splits': splits.map((s) => s.toJson()).toList(),
      };

  factory ActiveRaceSnapshot.fromJson(Map<String, dynamic> json) => ActiveRaceSnapshot(
        clientSessionId: json['client_session_id'].toString(),
        teamId: json['team_id']?.toString(),
        trajectoryId: json['trajectory_id'].toString(),
        role: json['role']?.toString() ?? 'stuur',
        startTimeUtc: DateTime.parse(json['start_time_utc'].toString()).toUtc(),
        timingSource: json['timing_source']?.toString() ?? 'gate',
        splits: (json['splits'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(RaceSplit.fromJson)
            .toList(),
      );
}

class PendingRaceUpload {
  final String id;
  final String teamId;
  final String trajectoryId;
  final DateTime startTime;
  final DateTime endTime;
  final double totalTimeSeconds;
  final double? averageSpeedKmh;
  final double? averageStrokeRate;
  final int? syncScore;
  final String? windConditions;
  final String? weatherConditions;
  final String? notes;
  final String timingSource;
  final bool isValidForRanking;
  final List<RaceSplit> splits;
  final double? personalSyncPct;
  final double? personalAvgOffsetMs;

  const PendingRaceUpload({
    required this.id,
    required this.teamId,
    required this.trajectoryId,
    required this.startTime,
    required this.endTime,
    required this.totalTimeSeconds,
    this.averageSpeedKmh,
    this.averageStrokeRate,
    this.syncScore,
    this.windConditions,
    this.weatherConditions,
    this.notes,
    this.timingSource = 'gate',
    this.isValidForRanking = true,
    this.splits = const [],
    this.personalSyncPct,
    this.personalAvgOffsetMs,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'team_id': teamId,
        'trajectory_id': trajectoryId,
        'start_time': startTime.toUtc().toIso8601String(),
        'end_time': endTime.toUtc().toIso8601String(),
        'total_time_seconds': totalTimeSeconds,
        'average_speed_kmh': averageSpeedKmh,
        'average_stroke_rate': averageStrokeRate,
        'sync_score': syncScore,
        'wind_conditions': windConditions,
        'weather_conditions': weatherConditions,
        'notes': notes,
        'timing_source': timingSource,
        'is_valid_for_ranking': isValidForRanking,
        'splits': splits.map((s) => s.toJson()).toList(),
        'personal_sync_pct': personalSyncPct,
        'personal_avg_offset_ms': personalAvgOffsetMs,
      };

  factory PendingRaceUpload.fromJson(Map<String, dynamic> json) => PendingRaceUpload(
        id: json['id'].toString(),
        teamId: json['team_id'].toString(),
        trajectoryId: json['trajectory_id'].toString(),
        startTime: DateTime.parse(json['start_time'].toString()),
        endTime: DateTime.parse(json['end_time'].toString()),
        totalTimeSeconds: (json['total_time_seconds'] as num).toDouble(),
        averageSpeedKmh: (json['average_speed_kmh'] as num?)?.toDouble(),
        averageStrokeRate: (json['average_stroke_rate'] as num?)?.toDouble(),
        syncScore: (json['sync_score'] as num?)?.toInt(),
        windConditions: json['wind_conditions']?.toString(),
        weatherConditions: json['weather_conditions']?.toString(),
        notes: json['notes']?.toString(),
        timingSource: json['timing_source']?.toString() ?? 'gate',
        isValidForRanking: json['is_valid_for_ranking'] != false,
        splits: (json['splits'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(RaceSplit.fromJson)
            .toList(),
        personalSyncPct: (json['personal_sync_pct'] as num?)?.toDouble(),
        personalAvgOffsetMs: (json['personal_avg_offset_ms'] as num?)?.toDouble(),
      );
}

class UserPreferencesService {
  static const _kTeamId = 'pref_team_id';
  static const _kTrajectoryId = 'pref_trajectory_id';
  static const _kRole = 'pref_role';
  static const _kSeatNumber = 'pref_seat_number';
  static const _kSide = 'pref_side';
  static const _kIsStroke = 'pref_is_stroke';
  static const _kMountMode = 'pref_mount_mode';
  static const _kHaptics = 'pref_haptics_enabled';
  static const _kDaylight = 'pref_high_contrast_daylight';
  static const _kOrientationLocked = 'pref_orientation_locked';
  static const _kLockedAxis = 'pref_locked_orientation_axis';
  static const _kCalPitchPrefix = 'pref_cal_pitch_';
  static const _kCalRollPrefix = 'pref_cal_roll_';
  static const _kCalAxisPrefix = 'pref_cal_axis_';
  static const _kCalPolPrefix = 'pref_cal_pol_';
  static const _kPendingUploads = 'pending_race_uploads_v1';
  static const _kPersonalRowerRuns = 'personal_rower_runs_v1';
  static const _kActiveRaceSnapshot = 'active_race_snapshot_v1';
  static const _kCachedTeams = 'cache_teams_v1';
  static const _kCachedTrajectories = 'cache_trajectories_v1';
  static const _kCachedBenchmarkPrefix = 'cache_benchmark_v1_';

  Future<SavedRowingSetup> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasSeat = prefs.containsKey(_kSeatNumber);
      final seat = prefs.getInt(_kSeatNumber) ?? 4;
      final mountMode = prefs.getString(_kMountMode) ?? 'hull';
      return SavedRowingSetup(
        teamId: prefs.getString(_kTeamId),
        trajectoryId: prefs.getString(_kTrajectoryId),
        role: prefs.getString(_kRole),
        seatNumber: seat,
        side: prefs.getString(_kSide) ?? 'port',
        isStroke: prefs.getBool(_kIsStroke) ?? false,
        hasSavedRowerSeat: hasSeat,
        mountMode: mountMode,
        hapticsEnabled: prefs.getBool(_kHaptics) ?? true,
        highContrastDaylight: prefs.getBool(_kDaylight) ?? false,
        orientationLocked: prefs.getBool(_kOrientationLocked) ?? false,
        lockedOrientationAxis: prefs.getString(_kLockedAxis),
        calibratedPitchOffset: prefs.getDouble('$_kCalPitchPrefix$mountMode'),
        calibratedRollOffset: prefs.getDouble('$_kCalRollPrefix$mountMode'),
        calibratedAxis: prefs.getInt('$_kCalAxisPrefix$mountMode'),
        calibratedPolarity: prefs.getDouble('$_kCalPolPrefix$mountMode'),
      );
    } catch (_) {
      return const SavedRowingSetup();
    }
  }

  Future<void> saveTeamId(String? teamId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (teamId == null) {
        await prefs.remove(_kTeamId);
      } else {
        await prefs.setString(_kTeamId, teamId);
      }
    } catch (_) {}
  }

  Future<void> saveTrajectoryId(String trajectoryId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kTrajectoryId, trajectoryId);
    } catch (_) {}
  }

  Future<void> saveRowerSetup({
    required int seatNumber,
    required String side,
    required bool isStroke,
    String? mountMode,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kSeatNumber, seatNumber);
      await prefs.setString(_kSide, side);
      await prefs.setBool(_kIsStroke, isStroke);
      if (mountMode != null) {
        await prefs.setString(_kMountMode, mountMode);
      }
      await prefs.setString(_kRole, 'roeier');
    } catch (_) {}
  }

  Future<void> saveMountMode(String mountMode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kMountMode, mountMode);
    } catch (_) {}
  }

  Future<void> saveHapticsEnabled(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kHaptics, enabled);
    } catch (_) {}
  }

  Future<({double? pitch, double? roll, int? axis, double? polarity})> loadCalibrationForMount(
    String mountMode,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (
        pitch: prefs.getDouble('$_kCalPitchPrefix$mountMode'),
        roll: prefs.getDouble('$_kCalRollPrefix$mountMode'),
        axis: prefs.getInt('$_kCalAxisPrefix$mountMode'),
        polarity: prefs.getDouble('$_kCalPolPrefix$mountMode'),
      );
    } catch (_) {
      return (pitch: null, roll: null, axis: null, polarity: null);
    }
  }

  Future<void> clearCalibrationForMount(String mountMode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_kCalPitchPrefix$mountMode');
      await prefs.remove('$_kCalRollPrefix$mountMode');
      await prefs.remove('$_kCalAxisPrefix$mountMode');
      await prefs.remove('$_kCalPolPrefix$mountMode');
    } catch (_) {}
  }

  Future<void> saveCalibration({
    required String mountMode,
    required double pitchOffset,
    required double rollOffset,
    int? lockedAxis,
    double? lockedPolarity,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('$_kCalPitchPrefix$mountMode', pitchOffset);
      await prefs.setDouble('$_kCalRollPrefix$mountMode', rollOffset);
      if (lockedAxis != null) {
        await prefs.setInt('$_kCalAxisPrefix$mountMode', lockedAxis);
      } else {
        await prefs.remove('$_kCalAxisPrefix$mountMode');
      }
      if (lockedPolarity != null) {
        await prefs.setDouble('$_kCalPolPrefix$mountMode', lockedPolarity);
      } else {
        await prefs.remove('$_kCalPolPrefix$mountMode');
      }
    } catch (_) {}
  }

  Future<void> saveRole(String role) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kRole, role);
    } catch (_) {}
  }

  Future<void> saveDaylightMode(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kDaylight, enabled);
    } catch (_) {}
  }

  Future<void> saveOrientationLocked(bool locked, {String? axis}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kOrientationLocked, locked);
      if (axis != null) {
        await prefs.setString(_kLockedAxis, axis);
      } else if (!locked) {
        await prefs.remove(_kLockedAxis);
      }
    } catch (_) {}
  }

  // --- Crash Recovery ---

  Future<void> saveActiveRaceSnapshot(ActiveRaceSnapshot snapshot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kActiveRaceSnapshot, jsonEncode(snapshot.toJson()));
    } catch (_) {}
  }

  Future<ActiveRaceSnapshot?> loadActiveRaceSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kActiveRaceSnapshot);
      if (raw == null || raw.isEmpty) return null;
      final snap = ActiveRaceSnapshot.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      // Ignore stale snapshots older than 4 hours.
      if (DateTime.now().toUtc().difference(snap.startTimeUtc).inHours >= 4) {
        await clearActiveRaceSnapshot();
        return null;
      }
      return snap;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearActiveRaceSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kActiveRaceSnapshot);
    } catch (_) {}
  }

  // --- Offline Read Caches (for offline race starts) ---

  Future<void> cacheTeams(List<TeamModel> teams) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = teams
          .map((t) => {
                'id': t.id,
                'name': t.name,
                'boat_type': t.boatType,
                'my_role': t.myRole,
                'member_count': t.memberCount,
              })
          .toList();
      await prefs.setString(_kCachedTeams, jsonEncode(encoded));
    } catch (_) {}
  }

  Future<List<TeamModel>> loadCachedTeams() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kCachedTeams);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => TeamModel.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> cacheTrajectories(List<Trajectory> trajectories) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = trajectories.map((t) => {'id': t.id, ...t.toJson()}).toList();
      await prefs.setString(_kCachedTrajectories, jsonEncode(encoded));
    } catch (_) {}
  }

  Future<List<Trajectory>> loadCachedTrajectories() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kCachedTrajectories);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => Trajectory.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> cacheBenchmark(String trajectoryId, String? teamId, TrajectoryBenchmark b) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_kCachedBenchmarkPrefix${trajectoryId}_${teamId ?? 'none'}';
      await prefs.setString(key, jsonEncode(b.toJson()));
    } catch (_) {}
  }

  Future<TrajectoryBenchmark?> loadCachedBenchmark(String trajectoryId, String? teamId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_kCachedBenchmarkPrefix${trajectoryId}_${teamId ?? 'none'}';
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;
      return TrajectoryBenchmark.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  // --- Offline Upload Queue ---

  Future<List<PendingRaceUpload>> loadPendingUploads() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kPendingUploads);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => PendingRaceUpload.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> enqueuePendingUpload(PendingRaceUpload upload) async {
    try {
      final existing = await loadPendingUploads();
      existing.removeWhere((u) => u.id == upload.id);
      existing.add(upload);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPendingUploads, jsonEncode(existing.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> removePendingUpload(String id) async {
    try {
      final existing = await loadPendingUploads();
      existing.removeWhere((u) => u.id == id);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPendingUploads, jsonEncode(existing.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  // --- Personal Rower Progress (persisted even on Steer-recorded team runs) ---

  Future<List<PersonalRowerRun>> loadPersonalRowerRuns() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kPersonalRowerRuns);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(PersonalRowerRun.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePersonalRowerRun(PersonalRowerRun run) async {
    try {
      final existing = await loadPersonalRowerRuns();
      existing.removeWhere((r) => r.id == run.id);
      existing.insert(0, run);
      if (existing.length > 50) {
        existing.removeRange(50, existing.length);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kPersonalRowerRuns,
        jsonEncode(existing.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }
}

class PersonalRowerRun {
  final String id;
  final DateTime dateUtc;
  final String trajectoryName;
  final String? teamName;
  final int? seatNumber;
  final String mountMode;
  final double totalSeconds;
  final double? averageSpm;
  final int? personalInSyncPercent;
  final double? personalAvgOffsetMs;

  const PersonalRowerRun({
    required this.id,
    required this.dateUtc,
    required this.trajectoryName,
    this.teamName,
    this.seatNumber,
    this.mountMode = 'hull',
    required this.totalSeconds,
    this.averageSpm,
    this.personalInSyncPercent,
    this.personalAvgOffsetMs,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'date_utc': dateUtc.toUtc().toIso8601String(),
        'trajectory_name': trajectoryName,
        'team_name': teamName,
        'seat_number': seatNumber,
        'mount_mode': mountMode,
        'total_seconds': totalSeconds,
        'average_spm': averageSpm,
        'personal_in_sync_pct': personalInSyncPercent,
        'personal_avg_offset_ms': personalAvgOffsetMs,
      };

  factory PersonalRowerRun.fromJson(Map<String, dynamic> json) => PersonalRowerRun(
        id: json['id'].toString(),
        dateUtc: DateTime.parse(json['date_utc'].toString()).toUtc(),
        trajectoryName: json['trajectory_name']?.toString() ?? '',
        teamName: json['team_name']?.toString(),
        seatNumber: (json['seat_number'] as num?)?.toInt(),
        mountMode: json['mount_mode']?.toString() ?? 'hull',
        totalSeconds: (json['total_seconds'] as num?)?.toDouble() ?? 0.0,
        averageSpm: (json['average_spm'] as num?)?.toDouble(),
        personalInSyncPercent: (json['personal_in_sync_pct'] as num?)?.toInt(),
        personalAvgOffsetMs: (json['personal_avg_offset_ms'] as num?)?.toDouble(),
      );
}
