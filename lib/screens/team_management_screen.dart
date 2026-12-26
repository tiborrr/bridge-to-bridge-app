import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/user_models.dart';
import '../services/api_service.dart';
import '../utils/result.dart';
import '../widgets/app_drawer.dart';

class TeamManagementScreen extends StatefulWidget {
  const TeamManagementScreen({super.key});

  @override
  State<TeamManagementScreen> createState() => _TeamManagementScreenState();
}

class _TeamManagementScreenState extends State<TeamManagementScreen> {
  bool _isLoading = true;
  String? _error;
  String? _currentUserId;
  List<TeamModel> _teams = [];
  final Map<String, TeamRoster> _rosters = {};
  final Set<String> _loadingRosterIds = {};

  @override
  void initState() {
    super.initState();
    _loadTeams();
  }

  Future<void> _loadTeams() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final apiService = context.read<ApiService>();
    final profileFuture = apiService.fetchUserProfile();
    final result = await apiService.fetchMyTeams();
    final profileRes = await profileFuture;

    if (!mounted) return;
    if (profileRes case Success(value: final profile)) {
      _currentUserId = profile.id;
    }
    switch (result) {
      case Success(value: final teams):
        setState(() {
          _teams = teams;
          _isLoading = false;
        });
        for (final t in teams) {
          _loadRoster(t.id);
        }
      case Failure(exception: final e):
        setState(() {
          _isLoading = false;
          _error = 'Kon teams niet laden: $e';
        });
    }
  }

  Future<void> _loadRoster(String teamId) async {
    if (_loadingRosterIds.contains(teamId)) return;
    setState(() => _loadingRosterIds.add(teamId));
    final apiService = context.read<ApiService>();
    final result = await apiService.fetchTeamRoster(teamId);
    if (!mounted) return;
    setState(() {
      _loadingRosterIds.remove(teamId);
      if (result case Success(value: final roster)) {
        _rosters[teamId] = roster;
      }
    });
  }

  void _showInviteDialog(TeamModel team) {
    final emailController = TextEditingController();
    String? errorText;
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text('Nodig lid uit voor ${team.name}'),
              content: TextField(
                controller: emailController,
                decoration: InputDecoration(
                  labelText: 'E-mailadres',
                  hintText: 'bijv. roeier@ijsselroeiers.nl',
                  errorText: errorText,
                ),
                keyboardType: TextInputType.emailAddress,
                autofocus: true,
                onChanged: (_) {
                  if (errorText != null) setDialogState(() => errorText = null);
                },
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Annuleren'),
                ),
                ElevatedButton(
                  onPressed: () {
                    final email = emailController.text.trim();
                    if (email.isEmpty || !email.contains('@') || !email.contains('.')) {
                      setDialogState(() => errorText = 'Vul een geldig e-mailadres in');
                      return;
                    }
                    Navigator.pop(ctx);
                    _inviteMember(team.id, email);
                  },
                  child: const Text('Uitnodigen'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _inviteMember(String teamId, String email) async {
    final apiService = context.read<ApiService>();
    final result = await apiService.inviteTeamMember(teamId, email);

    if (!mounted) return;
    switch (result) {
      case Success():
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Uitnodiging verstuurd naar $email!')),
        );
        await _loadRoster(teamId);
      case Failure(exception: final e):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Uitnodigen mislukt: $e')),
        );
    }
  }

  Future<void> _showTeamDialog({TeamModel? editing}) async {
    final nameController = TextEditingController(text: editing?.name ?? '');
    String selectedBoatType = editing != null && SloopBoatTypes.all.contains(editing.boatType)
        ? editing.boatType
        : SloopBoatTypes.all.first;

    final apiService = context.read<ApiService>();
    final messenger = ScaffoldMessenger.of(context);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (builderContext, setDialogState) {
            return AlertDialog(
              title: Text(editing == null ? 'Nieuw Team' : 'Team Bewerken'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Team / Sloep Naam',
                      hintText: 'bijv. Tyr',
                    ),
                    autofocus: true,
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: selectedBoatType,
                    decoration: const InputDecoration(labelText: 'Boottype / Klasse'),
                    items: SloopBoatTypes.all
                        .map((type) => DropdownMenuItem(value: type, child: Text(type)))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() => selectedBoatType = val);
                      }
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Annuleren'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    final name = nameController.text.trim();
                    if (name.isEmpty) return;
                    Navigator.pop(dialogContext);
                    setState(() => _isLoading = true);

                    final result = editing == null
                        ? await apiService.createTeam(name, selectedBoatType)
                        : await apiService.updateTeam(
                            editing.id,
                            name: name,
                            boatType: selectedBoatType,
                          );

                    if (mounted) {
                      switch (result) {
                        case Success():
                          await _loadTeams();
                        case Failure(exception: final e):
                          setState(() => _isLoading = false);
                          messenger.showSnackBar(
                            SnackBar(content: Text('Opslaan mislukt: $e')),
                          );
                      }
                    }
                  },
                  child: Text(editing == null ? 'Aanmaken' : 'Opslaan'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _confirmDeleteTeam(TeamModel team) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Team verwijderen'),
        content: Text('Weet je zeker dat je "${team.name}" wilt verwijderen?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuleren')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Verwijderen', style: TextStyle(color: Color(0xFFD0021B))),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final res = await context.read<ApiService>().deleteTeam(team.id);
    if (!mounted) return;
    switch (res) {
      case Success():
        await _loadTeams();
      case Failure(exception: final e):
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Fout: $e')));
    }
  }

  Future<void> _changeMemberRole(TeamModel team, TeamMemberModel member, String newRole) async {
    final res = await context.read<ApiService>().updateMemberRole(team.id, member.userId, newRole);
    if (!mounted) return;
    switch (res) {
      case Success():
        await _loadRoster(team.id);
      case Failure(exception: final e):
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Rol wijzigen mislukt: $e')));
    }
  }

  Future<void> _removeMember(TeamModel team, TeamMemberModel member) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Lid verwijderen'),
        content: Text('Weet je zeker dat je ${member.displayName} uit "${team.name}" wilt verwijderen?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuleren')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Verwijderen', style: TextStyle(color: Color(0xFFD0021B))),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final res = await context.read<ApiService>().removeTeamMember(team.id, member.userId);
    if (!mounted) return;
    switch (res) {
      case Success():
        await _loadRoster(team.id);
      case Failure(exception: final e):
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Verwijderen mislukt: $e')));
    }
  }

  Future<void> _leaveTeam(TeamModel team) async {
    if (_currentUserId == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Team verlaten'),
        content: Text('Weet je zeker dat je "${team.name}" wilt verlaten?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuleren')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Verlaten', style: TextStyle(color: Color(0xFFD0021B))),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final res = await context.read<ApiService>().removeTeamMember(team.id, _currentUserId!);
    if (!mounted) return;
    switch (res) {
      case Success():
        await _loadTeams();
      case Failure(exception: final e):
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Verlaten mislukt: $e')));
    }
  }

  Future<void> _revokeInvite(TeamModel team, TeamInviteModel invite) async {
    final res = await context.read<ApiService>().revokeTeamInvite(team.id, invite.id);
    if (!mounted) return;
    switch (res) {
      case Success():
        await _loadRoster(team.id);
      case Failure(exception: final e):
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Intrekken mislukt: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        scrolledUnderElevation: 0,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.0),
          child: Container(color: const Color(0xFFD9DADB), height: 1.0),
        ),
        title: Row(
          children: [
            const Icon(Icons.groups, color: Color(0xFF1D3261)),
            const SizedBox(width: 12),
            Text(
              'Mijn Teams',
              style: textTheme.headlineMedium?.copyWith(
                color: const Color(0xFF1D3261),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        actions: [
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu, color: Color(0xFF1D3261)),
              onPressed: () => Scaffold.of(context).openEndDrawer(),
            ),
          ),
        ],
      ),
      endDrawer: const AppDrawer(),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF021C4B),
        onPressed: () => _showTeamDialog(),
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Nieuw Team', style: TextStyle(color: Colors.white)),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 48, color: Color(0xFF717C96)),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _loadTeams,
                icon: const Icon(Icons.refresh),
                label: const Text('Opnieuw proberen'),
              ),
            ],
          ),
        ),
      );
    }

    if (_teams.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.groups_outlined, size: 56, color: Color(0xFF717C96)),
              const SizedBox(height: 16),
              const Text(
                'Je zit nog niet in een team',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1D3261)),
              ),
              const SizedBox(height: 8),
              const Text(
                'Maak een team aan voor je sloep en nodig je roeiers en stuur uit.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF5C5F60)),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: () => _showTeamDialog(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF021C4B),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text(
                    'Maak een Team',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadTeams,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
        itemCount: _teams.length,
        itemBuilder: (context, index) => _buildTeamCard(_teams[index]),
      ),
    );
  }

  Widget _buildTeamCard(TeamModel team) {
    final roster = _rosters[team.id];
    final isLoadingRoster = _loadingRosterIds.contains(team.id);
    final isLeader = team.isLeader || team.myRole == null;

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF021C4B).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.directions_boat, color: Color(0xFF021C4B)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        team.name,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF021C4B),
                        ),
                      ),
                      Text(
                        '${team.boatType} · ${roster != null ? roster.members.length : team.memberCount} leden',
                        style: const TextStyle(fontSize: 13, color: Color(0xFF5C5F60)),
                      ),
                    ],
                  ),
                ),
                if (isLeader)
                  PopupMenuButton<String>(
                    onSelected: (action) {
                      if (action == 'edit') _showTeamDialog(editing: team);
                      if (action == 'delete') _confirmDeleteTeam(team);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Team bewerken')),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Team verwijderen', style: TextStyle(color: Color(0xFFD0021B))),
                      ),
                    ],
                  )
                else if (_currentUserId != null)
                  PopupMenuButton<String>(
                    onSelected: (action) {
                      if (action == 'leave') _leaveTeam(team);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'leave',
                        child: Text('Team verlaten', style: TextStyle(color: Color(0xFFD0021B))),
                      ),
                    ],
                  ),
              ],
            ),
            const Divider(height: 24, color: Color(0xFFD9DADB)),
            Row(
              children: [
                const Icon(Icons.people, color: Color(0xFF5C5F60), size: 18),
                const SizedBox(width: 8),
                const Text(
                  'Crew & Rollen',
                  style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1D3261)),
                ),
                const Spacer(),
                if (isLeader)
                  TextButton.icon(
                    onPressed: () => _showInviteDialog(team),
                    icon: const Icon(Icons.person_add, size: 18),
                    label: const Text('Nodig uit'),
                  ),
              ],
            ),
            if (isLoadingRoster && roster == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (roster != null) ...[
              ...roster.members.map(
                (member) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: const Color(0xFF1D3261).withValues(alpha: 0.12),
                    child: Text(
                      member.displayName.substring(0, 1).toUpperCase(),
                      style: const TextStyle(
                        color: Color(0xFF1D3261),
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  title: Text(
                    member.displayName,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  subtitle: Text(
                    [
                      member.roleLabel,
                      if (member.preferredPositions.isNotEmpty)
                        member.preferredPositions.join(', '),
                    ].join(' · '),
                    style: const TextStyle(fontSize: 12, color: Color(0xFF5C5F60)),
                  ),
                  trailing: isLeader
                      ? PopupMenuButton<String>(
                          iconSize: 18,
                          onSelected: (val) {
                            if (val == 'remove') {
                              _removeMember(team, member);
                            } else {
                              _changeMemberRole(team, member, val);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'leader', child: Text('Maak Teamleider')),
                            PopupMenuItem(value: 'steer', child: Text('Maak Stuur')),
                            PopupMenuItem(value: 'member', child: Text('Maak Roeier')),
                            PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'remove',
                              child: Text('Verwijder lid', style: TextStyle(color: Color(0xFFD0021B))),
                            ),
                          ],
                        )
                      : null,
                ),
              ),
              if (roster.pendingInvites.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text(
                  'Openstaande uitnodigingen',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF5C5F60)),
                ),
                ...roster.pendingInvites.map(
                  (inv) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.mail_outline, size: 18, color: Color(0xFFF2994A)),
                    title: Text(inv.email, style: const TextStyle(fontSize: 13)),
                    trailing: isLeader
                        ? IconButton(
                            tooltip: 'Uitnodiging intrekken',
                            icon: const Icon(Icons.close, size: 18, color: Color(0xFF717C96)),
                            onPressed: () => _revokeInvite(team, inv),
                          )
                        : null,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
