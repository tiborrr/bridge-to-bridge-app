import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class SavedRowingSetup {
  final String? teamId;
  final String? trajectoryId;
  final String? role; // 'stuur' or 'roeier'
  final int seatNumber;
  final String side; // 'port' or 'starboard'
  final bool isStroke;
  final bool hasSavedRowerSeat;
  final bool highContrastDaylight;
  final bool orientationLocked;
  final String? lockedOrientationAxis; // 'portrait' or 'landscape'

  const SavedRowingSetup({
    this.teamId,
    this.trajectoryId,
    this.role,
    this.seatNumber = 4,
    this.side = 'port',
    this.isStroke = false,
    this.hasSavedRowerSeat = false,
    this.highContrastDaylight = false,
    this.orientationLocked = false,
    this.lockedOrientationAxis,
  });
}

class PendingRaceUpload {
  final String id;
  final String teamId;
  final String trajectoryId;
  final DateTime startTime;
  final DateTime endTime;
  final double totalTimeSeconds;
  final double averageSpeedKmh;
  final double averageStrokeRate;
  final int? syncScore;
  final String? windConditions;
  final String? weatherConditions;
  final String? notes;

  const PendingRaceUpload({
    required this.id,
    required this.teamId,
    required this.trajectoryId,
    required this.startTime,
    required this.endTime,
    required this.totalTimeSeconds,
    required this.averageSpeedKmh,
    required this.averageStrokeRate,
    this.syncScore,
    this.windConditions,
    this.weatherConditions,
    this.notes,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'team_id': teamId,
        'trajectory_id': trajectoryId,
        'start_time': startTime.toIso8601String(),
        'end_time': endTime.toIso8601String(),
        'total_time_seconds': totalTimeSeconds,
        'average_speed_kmh': averageSpeedKmh,
        'average_stroke_rate': averageStrokeRate,
        'sync_score': syncScore,
        'wind_conditions': windConditions,
        'weather_conditions': weatherConditions,
        'notes': notes,
      };

  factory PendingRaceUpload.fromJson(Map<String, dynamic> json) => PendingRaceUpload(
        id: json['id'].toString(),
        teamId: json['team_id'].toString(),
        trajectoryId: json['trajectory_id'].toString(),
        startTime: DateTime.parse(json['start_time'].toString()),
        endTime: DateTime.parse(json['end_time'].toString()),
        totalTimeSeconds: (json['total_time_seconds'] as num).toDouble(),
        averageSpeedKmh: (json['average_speed_kmh'] as num).toDouble(),
        averageStrokeRate: (json['average_stroke_rate'] as num).toDouble(),
        syncScore: (json['sync_score'] as num?)?.toInt(),
        windConditions: json['wind_conditions']?.toString(),
        weatherConditions: json['weather_conditions']?.toString(),
        notes: json['notes']?.toString(),
      );
}

class UserPreferencesService {
  static const _kTeamId = 'pref_team_id';
  static const _kTrajectoryId = 'pref_trajectory_id';
  static const _kRole = 'pref_role';
  static const _kSeatNumber = 'pref_seat_number';
  static const _kSide = 'pref_side';
  static const _kIsStroke = 'pref_is_stroke';
  static const _kDaylight = 'pref_high_contrast_daylight';
  static const _kOrientationLocked = 'pref_orientation_locked';
  static const _kLockedAxis = 'pref_locked_orientation_axis';
  static const _kPendingUploads = 'pending_race_uploads_v1';

  Future<SavedRowingSetup> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasSeat = prefs.containsKey(_kSeatNumber);
      final seat = prefs.getInt(_kSeatNumber) ?? 4;
      return SavedRowingSetup(
        teamId: prefs.getString(_kTeamId),
        trajectoryId: prefs.getString(_kTrajectoryId),
        role: prefs.getString(_kRole),
        seatNumber: seat,
        side: prefs.getString(_kSide) ?? 'port',
        isStroke: prefs.getBool(_kIsStroke) ?? false,
        hasSavedRowerSeat: hasSeat,
        highContrastDaylight: prefs.getBool(_kDaylight) ?? false,
        orientationLocked: prefs.getBool(_kOrientationLocked) ?? false,
        lockedOrientationAxis: prefs.getString(_kLockedAxis),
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
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kSeatNumber, seatNumber);
      await prefs.setString(_kSide, side);
      await prefs.setBool(_kIsStroke, isStroke);
      await prefs.setString(_kRole, 'roeier');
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
}
