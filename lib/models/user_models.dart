/// Dutch sloeproeien (gig rowing) and classic rowing boat classes.
class SloopBoatTypes {
  static const List<String> all = [
    'Stokvisvaarder',
    'Kuikensloep',
    'Whaler',
    'Houten Sloep',
    'Grote Sloep 12',
    'Sloep 10',
    'Sloep 8',
    'Sloep 6',
    'Gig 8',
    'Gig 6',
    'Gig 4',
    '8+',
    '4+',
    '4-',
    '2x',
    '1x',
  ];

  static int defaultSeatsFor(String boatType) {
    final lower = boatType.toLowerCase();
    if (lower.contains('12')) return 12;
    if (lower.contains('10')) return 10;
    if (lower.contains('1x')) return 1;
    if (lower.contains('2')) return 2;
    if (lower.contains('4')) return 4;
    if (lower.contains('6')) return 6;
    return 8;
  }
}

class UserProfile {
  final String id;
  final String keycloakId;
  final String? email;
  final String? name;
  final List<String> preferredPositions;

  UserProfile({
    required this.id,
    required this.keycloakId,
    this.email,
    this.name,
    required this.preferredPositions,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: json['id']?.toString() ?? '',
      keycloakId: json['keycloak_id']?.toString() ?? '',
      email: json['email']?.toString(),
      name: json['name']?.toString(),
      preferredPositions: List<String>.from(json['preferred_positions'] ?? []),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'preferred_positions': preferredPositions,
    };
  }
}

class TeamModel {
  final String id;
  final String name;
  final String boatType;
  final String? myRole;
  final int memberCount;

  TeamModel({
    required this.id,
    required this.name,
    required this.boatType,
    this.myRole,
    this.memberCount = 0,
  });

  bool get isLeader => myRole == 'leader';

  factory TeamModel.fromJson(Map<String, dynamic> json) {
    return TeamModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      boatType: json['boat_type']?.toString() ?? 'Stokvisvaarder',
      myRole: json['my_role']?.toString(),
      memberCount: (json['member_count'] as num?)?.toInt() ?? 0,
    );
  }

  TeamModel copyWith({
    String? name,
    String? boatType,
    String? myRole,
    int? memberCount,
  }) {
    return TeamModel(
      id: id,
      name: name ?? this.name,
      boatType: boatType ?? this.boatType,
      myRole: myRole ?? this.myRole,
      memberCount: memberCount ?? this.memberCount,
    );
  }
}

class TeamMemberModel {
  final String userId;
  final String? name;
  final String? email;
  final String role; // 'leader', 'steer', 'member'
  final List<String> preferredPositions;

  const TeamMemberModel({
    required this.userId,
    this.name,
    this.email,
    required this.role,
    this.preferredPositions = const [],
  });

  String get displayName {
    if (name != null && name!.trim().isNotEmpty) return name!.trim();
    if (email != null && email!.trim().isNotEmpty) return email!.trim();
    return 'Teamlid';
  }

  String get roleLabel {
    switch (role) {
      case 'leader':
        return 'Teamleider';
      case 'steer':
        return 'Stuur';
      default:
        return 'Roeier';
    }
  }

  factory TeamMemberModel.fromJson(Map<String, dynamic> json) {
    return TeamMemberModel(
      userId: json['user_id']?.toString() ?? '',
      name: json['name']?.toString(),
      email: json['email']?.toString(),
      role: json['role']?.toString() ?? 'member',
      preferredPositions: List<String>.from(json['preferred_positions'] ?? []),
    );
  }
}

class TeamInviteModel {
  final String id;
  final String email;
  final String role;
  final DateTime? invitedAt;

  const TeamInviteModel({
    required this.id,
    required this.email,
    required this.role,
    this.invitedAt,
  });

  factory TeamInviteModel.fromJson(Map<String, dynamic> json) {
    return TeamInviteModel(
      id: json['id']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      role: json['role']?.toString() ?? 'member',
      invitedAt: json['invited_at'] != null
          ? DateTime.tryParse(json['invited_at'].toString())
          : null,
    );
  }
}

class TeamRoster {
  final String teamId;
  final List<TeamMemberModel> members;
  final List<TeamInviteModel> pendingInvites;

  const TeamRoster({
    required this.teamId,
    required this.members,
    required this.pendingInvites,
  });

  factory TeamRoster.fromJson(Map<String, dynamic> json) {
    final membersList = (json['members'] as List? ?? [])
        .map((e) => TeamMemberModel.fromJson(e as Map<String, dynamic>))
        .toList();
    final invitesList = (json['pending_invites'] as List? ?? [])
        .map((e) => TeamInviteModel.fromJson(e as Map<String, dynamic>))
        .toList();
    return TeamRoster(
      teamId: json['team_id']?.toString() ?? '',
      members: membersList,
      pendingInvites: invitesList,
    );
  }
}
