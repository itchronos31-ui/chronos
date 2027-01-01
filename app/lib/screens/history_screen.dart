import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models.dart';
import '../repo.dart';
import '../widgets.dart';

/// Admin: live activity history (who did what, when), filterable by user and text.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  Stream<List<HistoryEntry>> _stream = Repo.historyStream();
  String? _user; // null = everyone
  String _query = '';

  void _resubscribe() => setState(() => _stream = Repo.historyStream());

  Future<void> _clear() async {
    if (!await confirm(
      context,
      title: 'Clear history?',
      message:
          'All activity entries are deleted for everyone. This can\'t be undone.',
      action: 'Clear',
    )) {
      return;
    }
    if (!mounted) return;
    await runWithFeedback(
      context,
      Repo.clearHistory,
      success: 'History cleared',
    );
    _resubscribe();
  }

  IconData _icon(HistoryEntry e) {
    final a = e.action.toLowerCase();
    if (e.source == 'panel') return Icons.touch_app_outlined;
    if (a.startsWith('alarm rang')) return Icons.notifications_active_outlined;
    if (a.contains('logged in') ||
        a.contains('logged out') ||
        a.contains('login')) {
      return Icons.login;
    }
    if (a.contains('user')) return Icons.manage_accounts_outlined;
    if (a.contains('alarm')) return Icons.alarm;
    return Icons.settings_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StreamBuilder<List<HistoryEntry>>(
      stream: _stream,
      builder: (context, snap) {
        final all = snap.data ?? const <HistoryEntry>[];
        final users = {for (final e in all) e.username}.toList()..sort();
        final q = _query.toLowerCase();
        final shown = all
            .where((e) => _user == null || e.username == _user)
            .where(
              (e) =>
                  q.isEmpty ||
                  e.action.toLowerCase().contains(q) ||
                  e.role.toLowerCase().contains(q) ||
                  e.username.toLowerCase().contains(q),
            )
            .toList();
        return Scaffold(
          appBar: AppBar(
            title: const Text('Activity history'),
            actions: [
              IconButton(
                tooltip: 'Reconnect',
                onPressed: _resubscribe,
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: 'Clear history',
                onPressed: _clear,
                icon: const Icon(Icons.delete_sweep_outlined),
              ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          isDense: true,
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<String?>(
                      value: users.contains(_user) ? _user : null,
                      hint: const Text('Everyone'),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Everyone'),
                        ),
                        for (final u in users)
                          DropdownMenuItem<String?>(value: u, child: Text(u)),
                      ],
                      onChanged: (v) => setState(() => _user = v),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: snap.hasError
                    ? EmptyState(
                        icon: Icons.cloud_off,
                        text: friendlyError(snap.error!),
                      )
                    : !snap.hasData
                    ? const Center(child: CircularProgressIndicator())
                    : shown.isEmpty
                    ? const EmptyState(
                        icon: Icons.history,
                        text: 'No activity to show',
                      )
                    : ListView.separated(
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final e = shown[i];
                          final who = e.role.isEmpty
                              ? e.username
                              : '${e.username} · ${e.role}';
                          return ListTile(
                            dense: true,
                            leading: Icon(_icon(e), color: cs.primary),
                            title: Text(e.action),
                            subtitle: Text(
                              '$who · ${DateFormat('MMM d, y  h:mm:ss a').format(e.createdAt)}',
                            ),
                          );
                        },
                      ),
              ),
              if (snap.hasData)
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: Text(
                    'Showing ${shown.length} of the latest ${all.length} entries',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
