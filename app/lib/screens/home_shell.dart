import 'dart:async';

import 'package:flutter/material.dart';

import '../models.dart';
import '../repo.dart';
import 'account_screen.dart';
import 'alarms_screen.dart';
import 'approvals_screen.dart';
import 'device_screen.dart';
import 'history_screen.dart';
import 'users_screen.dart';

/// Bottom navigation. Everyone gets Alarms + Account; superintendents also get Approvals;
/// administrators also get Users, History and Device. (The database enforces the same split.)
class HomeShell extends StatefulWidget {
  final Profile profile;
  final VoidCallback onProfileChanged;
  const HomeShell({
    super.key,
    required this.profile,
    required this.onProfileChanged,
  });

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  /// Waiting alarms, for the badge on the Approvals tab (superintendents only).
  int _waiting = 0;
  StreamSubscription<List<Alarm>>? _waitingSub;

  @override
  void initState() {
    super.initState();
    if (widget.profile.canApprove) {
      _waitingSub = Repo.alarmsStream().listen((all) {
        final n = all.where((a) => a.status == AlarmStatus.pending).length;
        if (mounted && n != _waiting) setState(() => _waiting = n);
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    _waitingSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final pages = <(NavigationDestination, Widget)>[
      (
        const NavigationDestination(icon: Icon(Icons.alarm), label: 'Alarms'),
        AlarmsScreen(
          profile: p,
          onOpenApprovals: () => setState(() => _index = 1),
        ),
      ),
      if (p.canApprove)
        (
          NavigationDestination(
            icon: _ApprovalsIcon(waiting: _waiting, selected: false),
            selectedIcon: _ApprovalsIcon(waiting: _waiting, selected: true),
            label: 'Approvals',
          ),
          const ApprovalsScreen(),
        ),
      if (p.isAdmin) ...[
        (
          const NavigationDestination(
            icon: Icon(Icons.group_outlined),
            label: 'Users',
          ),
          UsersScreen(me: p),
        ),
        (
          const NavigationDestination(
            icon: Icon(Icons.history),
            label: 'History',
          ),
          const HistoryScreen(),
        ),
        (
          const NavigationDestination(
            icon: Icon(Icons.developer_board),
            label: 'Device',
          ),
          const DeviceScreen(),
        ),
      ],
      (
        const NavigationDestination(
          icon: Icon(Icons.person_outline),
          label: 'Account',
        ),
        AccountScreen(profile: p),
      ),
    ];
    final index = _index.clamp(0, pages.length - 1);
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (Repo.isDemo)
            Material(
              color: Theme.of(context).colorScheme.tertiaryContainer,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    'DEMO MODE · ${p.username} (${p.role}) · data is not saved',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onTertiaryContainer,
                    ),
                  ),
                ),
              ),
            ),
          ValueListenableBuilder<bool>(
            valueListenable: Repo.reconnecting,
            builder: (context, lost, _) => !lost
                ? const SizedBox.shrink()
                : Material(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: const SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: EdgeInsets.all(6),
                        child: Text(
                          'Connection lost - reconnecting. The list may be out of date.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: Repo.isDemo,
              child: IndexedStack(
                index: index,
                children: [for (final pg in pages) pg.$2],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [for (final pg in pages) pg.$1],
      ),
    );
  }
}

/// Approvals tab icon with the number waiting. On the (scarlet) selected tab the badge turns
/// white with a scarlet number so it stays visible.
class _ApprovalsIcon extends StatelessWidget {
  final int waiting;
  final bool selected;
  const _ApprovalsIcon({required this.waiting, required this.selected});

  @override
  Widget build(BuildContext context) {
    final scarlet = Theme.of(context).colorScheme.tertiary;
    return Badge(
      isLabelVisible: waiting > 0,
      label: Text('$waiting'),
      backgroundColor: selected ? Colors.white : null,
      textColor: selected ? scarlet : null,
      child: const Icon(Icons.fact_check_outlined),
    );
  }
}
