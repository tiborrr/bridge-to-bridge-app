import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import 'package:go_router/go_router.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final apiService = context.read<ApiService>();
    final currentPath = GoRouterState.of(context).uri.path;

    return Drawer(
      backgroundColor: colorScheme.surface,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Row(
                children: [
                  const Icon(Icons.directions_boat, color: Color(0xFF1D3261), size: 32),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'BRUG TOT BRUG',
                          style: textTheme.titleMedium?.copyWith(
                            color: const Color(0xFF1D3261),
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                        ),
                        if (apiService.isDemoMode)
                          Container(
                            margin: const EdgeInsets.only(top: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF3E0),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFFF2994A)),
                            ),
                            child: const Text(
                              'DEMO MODUS',
                              style: TextStyle(
                                color: Color(0xFFD97706),
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFD9DADB)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  _buildDrawerItem(
                    context,
                    icon: Icons.timer_outlined,
                    title: 'Training',
                    selected: currentPath == '/',
                    onTap: () {
                      Navigator.pop(context);
                      context.go('/');
                    },
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.history,
                    title: 'Historie',
                    selected: currentPath == '/history',
                    onTap: () {
                      Navigator.pop(context);
                      context.go('/history');
                    },
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.leaderboard_outlined,
                    title: 'Ranglijst',
                    selected: currentPath == '/leaderboard',
                    onTap: () {
                      Navigator.pop(context);
                      context.go('/leaderboard');
                    },
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    child: Divider(height: 1, color: Color(0xFFD9DADB)),
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.group,
                    title: 'Mijn Team',
                    selected: currentPath == '/team',
                    onTap: () {
                      Navigator.pop(context);
                      context.go('/team');
                    },
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.map_outlined,
                    title: 'Trajecten Beheren',
                    selected: currentPath.startsWith('/trajectories'),
                    onTap: () {
                      Navigator.pop(context);
                      context.go('/trajectories');
                    },
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.person,
                    title: 'Mijn Profiel',
                    selected: currentPath == '/profile',
                    onTap: () {
                      Navigator.pop(context);
                      context.go('/profile');
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFD9DADB)),
            _buildDrawerItem(
              context,
              icon: apiService.isDemoMode ? Icons.login : Icons.logout,
              title: apiService.isDemoMode ? 'Inloggen met account' : 'Uitloggen',
              selected: false,
              onTap: () async {
                await apiService.logout();
                if (context.mounted) {
                  context.go('/login');
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 4.0),
      selected: selected,
      selectedTileColor: const Color(0xFF1D3261).withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      leading: Icon(
        icon,
        color: selected ? const Color(0xFF021C4B) : const Color(0xFF5C5F60),
      ),
      title: Text(
        title,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: const Color(0xFF1D3261),
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
      ),
      onTap: onTap,
    );
  }
}
