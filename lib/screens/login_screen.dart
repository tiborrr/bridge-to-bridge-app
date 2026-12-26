import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../utils/result.dart';
import 'package:go_router/go_router.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final ApiService _apiService;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _apiService = context.read<ApiService>();
    _checkExistingAuth();
  }

  Future<void> _checkExistingAuth() async {
    final isLoggedIn = await _apiService.initAuth();
    if (isLoggedIn) {
      if (!mounted) return;
      context.go('/');
    }
  }

  Future<void> _login() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final result = await _apiService.loginWithOidc();

    if (mounted) {
      switch (result) {
        case Success():
          context.go('/');
        case Failure(exception: final e):
          setState(() {
            _isLoading = false;
            _errorMessage = 'Inloggen mislukt: $e';
          });
      }
    }
  }

  void _enterDemoMode() {
    _apiService.enterDemoMode();
    context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: const BoxDecoration(
                    color: Color(0xFFEEEEEE),
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.directions_boat,
                      size: 36,
                      color: Color(0xFF1D3261),
                    ),
                  ),
                ),
                Text(
                  'BRUG TOT BRUG',
                  style: textTheme.headlineLarge?.copyWith(
                    color: const Color(0xFF1D3261),
                    fontWeight: FontWeight.bold,
                    letterSpacing: 2.0,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Sloeproeien op de IJssel — live telemetrie, crew-sync en tijden',
                  style: textTheme.bodyMedium?.copyWith(
                    color: const Color(0xFF5C5F60),
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 40),
                if (_errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colorScheme.error.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colorScheme.error.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(color: colorScheme.error, fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: _isLoading ? null : _login,
                    icon: _isLoading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.login, size: 20, color: Colors.white),
                    label: Text(
                      'Inloggen',
                      style: textTheme.labelMedium?.copyWith(color: Colors.white, fontSize: 15),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1D3261),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: _enterDemoMode,
                    icon: const Icon(Icons.play_circle_outline, size: 20, color: Color(0xFF27AE60)),
                    label: const Text(
                      'Direct doorgaan (Demo / Simulatie)',
                      style: TextStyle(color: Color(0xFF27AE60), fontWeight: FontWeight.bold),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF27AE60), width: 1.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Demo-modus laadt voorbeeldteams, ranglijst en GPX-simulatie op de IJssel zonder account.',
                  style: textTheme.labelSmall?.copyWith(color: const Color(0xFF717C96)),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: MediaQuery.of(context).padding.bottom),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
