import '../models/rowing_models.dart';
import '../models/trajectory.dart';
import '../models/user_models.dart';

/// Offline / Demo fixtures for Deventer IJssel ("Brug tot Brug").
/// Used when the user explicitly enters Demo / Simulation mode from the Login screen
/// so every screen (Teams, Trajectories, Live Race, History, Leaderboard, Profile)
/// works smoothly without failing on missing auth tokens.
class DemoDataStore {
  UserProfile profile = UserProfile(
    id: 'demo-user-1',
    keycloakId: 'demo-kc-1',
    email: 'stuur@ijsselroeiers.nl',
    name: 'Tibor (Demo)',
    preferredPositions: ['Stuur / Coach', 'Slag', 'Bakboord'],
  );

  final List<TeamModel> teams = [
    TeamModel(
      id: 'demo-team-tyr',
      name: 'Tyr',
      boatType: 'Stokvisvaarder',
      myRole: 'leader',
      memberCount: 9,
    ),
    TeamModel(
      id: 'demo-team-freya',
      name: 'Freya',
      boatType: 'Kuikensloep',
      myRole: 'member',
      memberCount: 7,
    ),
  ];

  final Map<String, List<TeamMemberModel>> teamMembers = {
    'demo-team-tyr': [
      const TeamMemberModel(
        userId: 'demo-user-1',
        name: 'Tibor (Demo)',
        email: 'stuur@ijsselroeiers.nl',
        role: 'leader',
        preferredPositions: ['Stuur / Coach', 'Slag'],
      ),
      const TeamMemberModel(
        userId: 'demo-user-2',
        name: 'Bram de Vries',
        email: 'bram@ijsselroeiers.nl',
        role: 'member',
        preferredPositions: ['Slag', 'Bakboord'],
      ),
      const TeamMemberModel(
        userId: 'demo-user-3',
        name: 'Sanne Bakker',
        email: 'sanne@ijsselroeiers.nl',
        role: 'member',
        preferredPositions: ['Stuurboord'],
      ),
      const TeamMemberModel(
        userId: 'demo-user-4',
        name: 'Jeroen Smit',
        email: 'jeroen@ijsselroeiers.nl',
        role: 'steer',
        preferredPositions: ['Stuur / Coach', 'Bakboord'],
      ),
      const TeamMemberModel(
        userId: 'demo-user-5',
        name: 'Lotte Mulder',
        email: 'lotte@ijsselroeiers.nl',
        role: 'member',
        preferredPositions: ['Stuurboord'],
      ),
    ],
    'demo-team-freya': [
      const TeamMemberModel(
        userId: 'demo-user-6',
        name: 'Anouk Visser',
        email: 'anouk@ijsselroeiers.nl',
        role: 'leader',
        preferredPositions: ['Stuur / Coach'],
      ),
      const TeamMemberModel(
        userId: 'demo-user-1',
        name: 'Tibor (Demo)',
        email: 'stuur@ijsselroeiers.nl',
        role: 'member',
        preferredPositions: ['Slag'],
      ),
    ],
  };

  final Map<String, List<TeamInviteModel>> teamInvites = {
    'demo-team-tyr': [
      TeamInviteModel(
        id: 'demo-invite-1',
        email: 'nieuw.lid@ijsselroeiers.nl',
        role: 'member',
        invitedAt: DateTime.now().subtract(const Duration(days: 2)),
      ),
    ],
  };

  final List<Trajectory> trajectories = [
    Trajectory(
      id: 'gpx-deventer',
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
    ),
    Trajectory(
      id: 'demo-traj-upstream',
      name: 'Spoorbrug naar Wilhelminabrug (Tegenstroom)',
      startBridgeName: 'Spoorfietsbrug',
      startNorthLat: 52.2490,
      startNorthLng: 6.1570,
      startSouthLat: 52.2485,
      startSouthLng: 6.1605,
      startDirectionBearing: 315.0,
      finishBridgeName: 'Wilhelminabrug',
      finishNorthLat: 52.2561,
      finishNorthLng: 6.1430,
      finishSouthLat: 52.2550,
      finishSouthLng: 6.1470,
      finishDirectionBearing: 315.0,
    ),
  ];

  final List<HistorySession> history = [
    HistorySession(
      id: 'demo-session-1',
      date: DateTime.now().subtract(const Duration(days: 1, hours: 3)),
      segmentName: 'Deventer Brug tot Brug',
      trajectoryId: 'gpx-deventer',
      teamId: 'demo-team-tyr',
      teamName: 'Tyr',
      boatType: 'Stokvisvaarder',
      timeStr: '06:18.4',
      totalTimeSeconds: 378.4,
      averageSpeedKmh: 12.2,
      averageStrokeRate: 29,
      syncScore: 91,
      windConditions: 'ZW 3 Bft',
      weatherConditions: 'Half bewolkt',
      notes: 'Sterke eindsprint na de bocht bij het Havenkwartier.',
      isPersonalBest: true,
    ),
    HistorySession(
      id: 'demo-session-2',
      date: DateTime.now().subtract(const Duration(days: 5)),
      segmentName: 'Deventer Brug tot Brug',
      trajectoryId: 'gpx-deventer',
      teamId: 'demo-team-tyr',
      teamName: 'Tyr',
      boatType: 'Stokvisvaarder',
      timeStr: '06:29.1',
      totalTimeSeconds: 389.1,
      averageSpeedKmh: 11.8,
      averageStrokeRate: 28,
      syncScore: 84,
      windConditions: 'W 4 Bft',
      weatherConditions: 'Buiig',
      notes: 'Tegenwind op de laatste 400m.',
      isPersonalBest: false,
    ),
    HistorySession(
      id: 'demo-session-3',
      date: DateTime.now().subtract(const Duration(days: 9)),
      segmentName: 'Spoorbrug naar Wilhelminabrug (Tegenstroom)',
      trajectoryId: 'demo-traj-upstream',
      teamId: 'demo-team-freya',
      teamName: 'Freya',
      boatType: 'Kuikensloep',
      timeStr: '08:12.0',
      totalTimeSeconds: 492.0,
      averageSpeedKmh: 9.4,
      averageStrokeRate: 30,
      syncScore: 88,
      windConditions: 'NO 2 Bft',
      weatherConditions: 'Zonnig',
      isPersonalBest: true,
    ),
  ];

  List<LeaderboardEntry> leaderboardFor(String? trajectoryId, {String? boatType}) {
    final base = [
      LeaderboardEntry(
        position: 1,
        team: TeamInfo(id: 'demo-team-ijssel', name: 'IJsselster', boatType: 'Kuikensloep'),
        windConditions: 'ZW 2 Bft',
        weatherConditions: 'Zonnig',
        timeStr: '06:09.2',
        isMyTeam: false,
        averageSpeedKmh: 12.6,
        averageStrokeRate: 30,
        date: DateTime.now().subtract(const Duration(days: 3)),
        totalTimeSeconds: 369.2,
        deltaSeconds: 0.0,
      ),
      LeaderboardEntry(
        position: 2,
        team: TeamInfo(id: 'demo-team-tyr', name: 'Tyr', boatType: 'Stokvisvaarder'),
        windConditions: 'ZW 3 Bft',
        weatherConditions: 'Half bewolkt',
        timeStr: '06:18.4',
        isMyTeam: true,
        averageSpeedKmh: 12.2,
        averageStrokeRate: 29,
        date: DateTime.now().subtract(const Duration(days: 1)),
        totalTimeSeconds: 378.4,
        deltaSeconds: 9.2,
      ),
      LeaderboardEntry(
        position: 3,
        team: TeamInfo(id: 'demo-team-freya', name: 'Freya', boatType: 'Kuikensloep'),
        windConditions: 'W 3 Bft',
        weatherConditions: 'Bewolkt',
        timeStr: '06:26.8',
        isMyTeam: true,
        averageSpeedKmh: 11.9,
        averageStrokeRate: 28,
        date: DateTime.now().subtract(const Duration(days: 6)),
        totalTimeSeconds: 386.8,
        deltaSeconds: 17.6,
      ),
      LeaderboardEntry(
        position: 4,
        team: TeamInfo(id: 'demo-team-hanze', name: 'Hanzesloep', boatType: 'Whaler'),
        windConditions: 'NW 4 Bft',
        weatherConditions: 'Licht regenachtig',
        timeStr: '06:41.5',
        isMyTeam: false,
        averageSpeedKmh: 11.5,
        averageStrokeRate: 27,
        date: DateTime.now().subtract(const Duration(days: 12)),
        totalTimeSeconds: 401.5,
        deltaSeconds: 32.3,
      ),
    ];

    final filtered = boatType == null || boatType.isEmpty
        ? base
        : base.where((e) => e.team.boatType == boatType).toList();

    // Re-number positions and deltas after filtering
    if (filtered.isEmpty) return [];
    final leaderTime = filtered.first.totalTimeSeconds ?? 0.0;
    return List.generate(filtered.length, (i) {
      final entry = filtered[i];
      return LeaderboardEntry(
        position: i + 1,
        team: entry.team,
        windConditions: entry.windConditions,
        weatherConditions: entry.weatherConditions,
        timeStr: entry.timeStr,
        isMyTeam: entry.isMyTeam,
        averageSpeedKmh: entry.averageSpeedKmh,
        averageStrokeRate: entry.averageStrokeRate,
        date: entry.date,
        totalTimeSeconds: entry.totalTimeSeconds,
        deltaSeconds: entry.totalTimeSeconds != null ? entry.totalTimeSeconds! - leaderTime : null,
      );
    });
  }

  TrajectoryBenchmark benchmarkFor(String trajectoryId, {String? teamId}) {
    final matchingHistory = history.where((h) => h.trajectoryId == trajectoryId).toList();
    HistorySession? teamBest;
    for (final h in matchingHistory) {
      if (teamId == null || h.teamId == teamId) {
        if (teamBest == null ||
            (h.totalTimeSeconds ?? double.infinity) <
                (teamBest.totalTimeSeconds ?? double.infinity)) {
          teamBest = h;
        }
      }
    }
    return TrajectoryBenchmark(
      trajectoryId: trajectoryId,
      teamBestTimeSeconds: teamBest?.totalTimeSeconds ?? 378.4,
      teamBestSpeedKmh: teamBest?.averageSpeedKmh ?? 12.2,
      teamBestTeamName: teamBest?.teamName ?? 'Tyr',
      courseRecordTimeSeconds: 369.2,
      courseRecordSpeedKmh: 12.6,
      courseRecordTeamName: 'IJsselster',
      courseRecordBoatType: 'Kuikensloep',
    );
  }
}
