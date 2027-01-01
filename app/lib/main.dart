import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'models.dart';
import 'repo.dart';
import 'theme.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: AppConfig.supabaseUrl,
    publishableKey: AppConfig.supabaseAnonKey,
  );
  runApp(const ChronosApp());
}

class ChronosApp extends StatelessWidget {
  const ChronosApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chronos',
      debugShowCheckedModeBanner: false,
      // Sky blue / cloud white / scarlet (see theme.dart). Always light, so the brand
      // colours look the same on every phone.
      theme: chronosTheme(),
      themeMode: ThemeMode.light,
      home: const AuthGate(),
    );
  }
}

/// Shows the login screen or the app, following the Supabase session. After login it loads
/// the user's profile (role, admin flag) and refuses deactivated accounts.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  late final StreamSubscription<AuthState> _sub;
  Profile? _profile;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Repo.demoProfile.addListener(_onDemoChanged);
    _sub = Supabase.instance.client.auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.signedIn ||
          s.event == AuthChangeEvent.initialSession ||
          s.event == AuthChangeEvent.signedOut ||
          s.event == AuthChangeEvent.userUpdated) {
        _loadProfile();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub.cancel();
    Repo.demoProfile.removeListener(_onDemoChanged);
    super.dispose();
  }

  void _onDemoChanged() => setState(() {});

  /// Back in the app: pick up role changes or a deactivation made meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _profile != null) _loadProfile();
  }

  Future<void> _loadProfile() async {
    if (!mounted) return;
    if (Supabase.instance.client.auth.currentSession == null) {
      // Close anything open on top (e.g. the alarm editor) so the login page shows.
      Navigator.of(context).popUntil((r) => r.isFirst);
      setState(() {
        _profile = null;
        _loading = false;
      });
      return;
    }
    // With a profile already showing, refresh it quietly.
    if (_profile == null) setState(() => _loading = true);
    try {
      final p = await Repo.myProfile();
      if (!mounted) return;
      if (p == null || !p.active) {
        _error = 'This account is not active. Ask the administrator.';
        // Local only, so it also works if the server already dropped the session.
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
        return; // the signed-out event shows the login page with _error
      }
      setState(() {
        _profile = p;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_profile != null) return; // quiet refresh failed: keep what we have
      setState(() {
        _error = friendlyError(e);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final demo = Repo.demoProfile.value;
    if (demo != null) {
      return HomeShell(
        key: ValueKey('demo-${demo.username}'),
        profile: demo,
        onProfileChanged: () {},
      );
    }
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) return LoginScreen(initialError: _error);
    final p = _profile;
    if (p == null) {
      // Logged in, but the profile couldn't be loaded (usually no internet).
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 56),
              const SizedBox(height: 12),
              Text(_error ?? 'Could not load your account'),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _loadProfile,
                child: const Text('Try again'),
              ),
              TextButton(
                onPressed: () => Supabase.instance.client.auth.signOut(
                  scope: SignOutScope.local,
                ),
                child: const Text('Log out'),
              ),
            ],
          ),
        ),
      );
    }
    return HomeShell(
      // Rebuilt from scratch when the tabs this user may see change.
      key: ValueKey('${p.id}-${p.isAdmin}-${p.canApprove}'),
      profile: p,
      onProfileChanged: _loadProfile,
    );
  }
}
