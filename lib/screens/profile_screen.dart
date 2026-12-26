import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../models/user_models.dart';
import '../services/api_service.dart';
import '../utils/result.dart';
import '../widgets/app_drawer.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _isLoading = true;
  String? _error;
  UserProfile? _profile;
  List<TeamModel> _teams = [];

  final List<String> _availablePositions = const [
    'Bakboord',
    'Stuurboord',
    'Slag',
    'Stuur / Coach',
  ];

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final apiService = context.read<ApiService>();
    final profileFuture = apiService.fetchUserProfile();
    final teamsFuture = apiService.fetchMyTeams();

    final result = await profileFuture;
    final teamsResult = await teamsFuture;

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      switch (result) {
        case Success(value: final profile):
          _profile = profile;
        case Failure(exception: final e):
          _error = 'Kon profiel niet laden: $e';
      }
      if (teamsResult case Success(value: final teams)) {
        _teams = teams;
      }
    });
  }

  Future<void> _togglePosition(String position, bool isSelected) async {
    if (_profile == null) return;

    setState(() {
      if (isSelected) {
        if (!_profile!.preferredPositions.contains(position)) {
          _profile!.preferredPositions.add(position);
        }
      } else {
        _profile!.preferredPositions.remove(position);
      }
    });

    final apiService = context.read<ApiService>();
    final result = await apiService.updateUserProfile(_profile!);

    if (!mounted) return;
    switch (result) {
      case Success(value: final updated):
        setState(() => _profile = updated);
      case Failure(exception: final e):
        setState(() {
          if (isSelected) {
            _profile!.preferredPositions.remove(position);
          } else {
            _profile!.preferredPositions.add(position);
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fout bij opslaan, wijziging ongedaan gemaakt: $e')),
        );
    }
  }

  Future<void> _editName() async {
    if (_profile == null) return;

    final controller = TextEditingController(text: _profile!.name ?? '');
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Naam wijzigen'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: 'Jouw naam'),
          autofocus: true,
          textCapitalization: TextCapitalization.words,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuleren'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Opslaan'),
          ),
        ],
      ),
    );

    if (newName != null && newName.trim() != (_profile!.name ?? '')) {
      if (!mounted) return;

      final updatedProfile = UserProfile(
        id: _profile!.id,
        keycloakId: _profile!.keycloakId,
        email: _profile!.email,
        name: newName.trim(),
        preferredPositions: _profile!.preferredPositions,
      );

      setState(() => _isLoading = true);
      final apiService = context.read<ApiService>();
      final result = await apiService.updateUserProfile(updatedProfile);

      if (mounted) {
        setState(() => _isLoading = false);
        switch (result) {
          case Success(value: final p):
            setState(() => _profile = p);
          case Failure(exception: final e):
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('Fout bij opslaan naam: $e')));
        }
      }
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
            const Icon(Icons.person, color: Color(0xFF1D3261)),
            const SizedBox(width: 12),
            Text(
              'Mijn Profiel',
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
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null || _profile == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.person_off, size: 48, color: Color(0xFF717C96)),
                        const SizedBox(height: 12),
                        Text(_error ?? 'Geen profiel gevonden.', textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: _loadProfile,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Opnieuw proberen'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadProfile,
                  child: ListView(
                    padding: const EdgeInsets.all(20.0),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 28,
                                backgroundColor: const Color(0xFF021C4B),
                                child: Text(
                                  (_profile!.name != null && _profile!.name!.trim().isNotEmpty
                                          ? _profile!.name!.trim()[0]
                                          : 'R')
                                      .toUpperCase(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _profile!.name != null && _profile!.name!.trim().isNotEmpty
                                          ? _profile!.name!
                                          : 'Roeier',
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF021C4B),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _profile!.email ?? '',
                                      style: const TextStyle(fontSize: 13, color: Color(0xFF5C5F60)),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit, color: Color(0xFF1D3261)),
                                tooltip: 'Naam bewerken',
                                onPressed: _editName,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      const Text(
                        'Voorkeursposities in de boot',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF021C4B),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Gebruikt voor je teamsamenstelling en standaardinstelling bij het starten:',
                        style: TextStyle(fontSize: 13, color: Color(0xFF5C5F60)),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10.0,
                        runSpacing: 10.0,
                        children: _availablePositions.map((pos) {
                          final isSelected = _profile!.preferredPositions.contains(pos);
                          return FilterChip(
                            label: Text(
                              pos,
                              style: TextStyle(
                                color: isSelected ? Colors.white : const Color(0xFF021C4B),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            selected: isSelected,
                            onSelected: (selected) => _togglePosition(pos, selected),
                            backgroundColor: Colors.white,
                            selectedColor: const Color(0xFF021C4B),
                            checkmarkColor: Colors.white,
                            side: BorderSide(
                              color: isSelected
                                  ? const Color(0xFF021C4B)
                                  : const Color(0xFFD9DADB),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 28),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Mijn Teams',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF021C4B),
                            ),
                          ),
                          TextButton(
                            onPressed: () => context.go('/team'),
                            child: const Text('Beheren'),
                          ),
                        ],
                      ),
                      if (_teams.isEmpty)
                        const Text(
                          'Je bent nog geen lid van een team.',
                          style: TextStyle(color: Color(0xFF5C5F60)),
                        )
                      else
                        ..._teams.map(
                          (t) => Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: const Icon(Icons.directions_boat, color: Color(0xFF1D3261)),
                              title: Text(
                                t.name,
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(t.boatType),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => context.go('/team'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
    );
  }
}
