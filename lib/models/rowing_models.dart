class TeamInfo {
  final String id;
  final String name;
  final String boatType;

  TeamInfo({required this.id, required this.name, required this.boatType});

  factory TeamInfo.fromJson(Map<String, dynamic> json) {
    return TeamInfo(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Onbekend team',
      boatType: json['boat_type']?.toString() ?? 'Sloep',
    );
  }
}

class LeaderboardEntry {
  final int position;
  final TeamInfo team;
  final String windConditions;
  final String weatherConditions;
  final String timeStr;
  final bool isMyTeam;
  final double? averageSpeedKmh;
  final int? averageStrokeRate;
  final DateTime? date;
  final double? totalTimeSeconds;
  final double? deltaSeconds;

  LeaderboardEntry({
    required this.position,
    required this.team,
    required this.windConditions,
    required this.weatherConditions,
    required this.timeStr,
    this.isMyTeam = false,
    this.averageSpeedKmh,
    this.averageStrokeRate,
    this.date,
    this.totalTimeSeconds,
    this.deltaSeconds,
  });

  factory LeaderboardEntry.fromJson(Map<String, dynamic> json) {
    return LeaderboardEntry(
      position: (json['position'] as num?)?.toInt() ?? 0,
      team: TeamInfo.fromJson(json['team'] as Map<String, dynamic>),
      windConditions: json['wind_conditions']?.toString() ?? '',
      weatherConditions: json['weather_conditions']?.toString() ?? '',
      timeStr: json['time_str']?.toString() ?? '--:--',
      isMyTeam: json['is_my_team'] == true,
      averageSpeedKmh: (json['average_speed_kmh'] as num?)?.toDouble(),
      averageStrokeRate: (json['average_stroke_rate'] as num?)?.toInt(),
      date: json['date'] != null ? DateTime.tryParse(json['date'].toString()) : null,
      totalTimeSeconds: (json['total_time_seconds'] as num?)?.toDouble(),
      deltaSeconds: (json['delta_seconds'] as num?)?.toDouble(),
    );
  }
}

class LiveTelemetry {
  final double speedKmh;
  final int strokeRate;
  final int heartRate;
  final double distanceKm;
  final int timeLeadSeconds;
  final int userProgressPercent;
  final int opponentProgressPercent;
  final TeamInfo opponent;

  LiveTelemetry({
    required this.speedKmh,
    required this.strokeRate,
    required this.heartRate,
    required this.distanceKm,
    required this.timeLeadSeconds,
    required this.userProgressPercent,
    required this.opponentProgressPercent,
    required this.opponent,
  });

  factory LiveTelemetry.fromJson(Map<String, dynamic> json) {
    return LiveTelemetry(
      speedKmh: (json['speed_kmh'] as num).toDouble(),
      strokeRate: (json['stroke_rate'] as num).toInt(),
      heartRate: (json['heart_rate'] as num).toInt(),
      distanceKm: (json['distance_km'] as num).toDouble(),
      timeLeadSeconds: (json['time_lead_seconds'] as num).toInt(),
      userProgressPercent: (json['user_progress_percent'] as num).toInt(),
      opponentProgressPercent: (json['opponent_progress_percent'] as num).toInt(),
      opponent: TeamInfo.fromJson(json['opponent'] as Map<String, dynamic>),
    );
  }
}

class TrajectoryBenchmark {
  final String trajectoryId;
  final double? teamBestTimeSeconds;
  final double? teamBestSpeedKmh;
  final String? teamBestTeamName;
  final double? courseRecordTimeSeconds;
  final double? courseRecordSpeedKmh;
  final String? courseRecordTeamName;
  final String? courseRecordBoatType;

  const TrajectoryBenchmark({
    required this.trajectoryId,
    this.teamBestTimeSeconds,
    this.teamBestSpeedKmh,
    this.teamBestTeamName,
    this.courseRecordTimeSeconds,
    this.courseRecordSpeedKmh,
    this.courseRecordTeamName,
    this.courseRecordBoatType,
  });

  bool get hasTeamPr => teamBestTimeSeconds != null && teamBestTimeSeconds! > 0;
  bool get hasCourseRecord => courseRecordTimeSeconds != null && courseRecordTimeSeconds! > 0;

  factory TrajectoryBenchmark.fromJson(Map<String, dynamic> json) {
    return TrajectoryBenchmark(
      trajectoryId: json['trajectory_id']?.toString() ?? '',
      teamBestTimeSeconds: (json['team_best_time_seconds'] as num?)?.toDouble(),
      teamBestSpeedKmh: (json['team_best_speed_kmh'] as num?)?.toDouble(),
      teamBestTeamName: json['team_best_team_name']?.toString(),
      courseRecordTimeSeconds: (json['course_record_time_seconds'] as num?)?.toDouble(),
      courseRecordSpeedKmh: (json['course_record_speed_kmh'] as num?)?.toDouble(),
      courseRecordTeamName: json['course_record_team_name']?.toString(),
      courseRecordBoatType: json['course_record_boat_type']?.toString(),
    );
  }
}

class HistorySession {
  final String id;
  final DateTime date;
  final String segmentName;
  final String timeStr;
  final double averageSpeedKmh;
  final int averageStrokeRate;
  final String? trajectoryId;
  final String? teamId;
  final String? teamName;
  final String? boatType;
  final double? totalTimeSeconds;
  final int? syncScore;
  final String? windConditions;
  final String? weatherConditions;
  final String? notes;
  final bool isPersonalBest;

  HistorySession({
    required this.id,
    required this.date,
    required this.segmentName,
    required this.timeStr,
    required this.averageSpeedKmh,
    required this.averageStrokeRate,
    this.trajectoryId,
    this.teamId,
    this.teamName,
    this.boatType,
    this.totalTimeSeconds,
    this.syncScore,
    this.windConditions,
    this.weatherConditions,
    this.notes,
    this.isPersonalBest = false,
  });

  /// Pace per 500 meters formatted as `M:SS`, derived from [averageSpeedKmh].
  String get pacePer500m {
    if (averageSpeedKmh <= 0.1) return '--:--';
    final secondsPer500m = 1800.0 / averageSpeedKmh;
    final mins = secondsPer500m ~/ 60;
    final secs = (secondsPer500m % 60).round();
    if (secs == 60) {
      return '${mins + 1}:00';
    }
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  factory HistorySession.fromJson(Map<String, dynamic> json) {
    return HistorySession(
      id: json['id']?.toString() ?? '',
      date: DateTime.tryParse(json['date']?.toString() ?? '') ?? DateTime.now(),
      segmentName: json['segment_name']?.toString() ?? 'Onbekend traject',
      timeStr: json['time_str']?.toString() ?? '--:--',
      averageSpeedKmh: (json['average_speed_kmh'] as num?)?.toDouble() ?? 0.0,
      averageStrokeRate: (json['average_stroke_rate'] as num?)?.toInt() ?? 0,
      trajectoryId: json['trajectory_id']?.toString(),
      teamId: json['team_id']?.toString(),
      teamName: json['team_name']?.toString(),
      boatType: json['boat_type']?.toString(),
      totalTimeSeconds: (json['total_time_seconds'] as num?)?.toDouble(),
      syncScore: (json['sync_score'] as num?)?.toInt(),
      windConditions: json['wind_conditions']?.toString(),
      weatherConditions: json['weather_conditions']?.toString(),
      notes: json['notes']?.toString(),
      isPersonalBest: json['is_personal_best'] == true,
    );
  }
}
