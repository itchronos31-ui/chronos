import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models.dart';
import '../repo.dart';
import '../widgets.dart';

/// Admin: list, create, edit and delete user accounts. Roles are free text.
class UsersScreen extends StatefulWidget {
  final Profile me;
  const UsersScreen({super.key, required this.me});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  late Future<List<Profile>> _future = Repo.users();

  void _reload() => setState(() => _future = Repo.users());

  Future<void> _open({Profile? user}) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => UserEditScreen(user: user, me: widget.me),
      ),
    );
    if (changed == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Users'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add-user', // unique: all tabs are in the tree at once
        onPressed: () => _open(),
        icon: const Icon(Icons.person_add),
        label: const Text('Add user'),
      ),
      body: FutureBuilder<List<Profile>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off,
              text: friendlyError(snap.error!),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final users = snap.data!;
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.separated(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: users.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final u = users[i];
                final cs = Theme.of(context).colorScheme;
                return ListTile(
                  onTap: () => _open(user: u),
                  leading: CircleAvatar(
                    backgroundColor: u.active
                        ? cs.primaryContainer
                        : cs.surfaceContainerHighest,
                    child: Text(u.username.substring(0, 1).toUpperCase()),
                  ),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          u.fullName.isNotEmpty ? u.fullName : u.username,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (u.id == widget.me.id)
                        Text(
                          '  (you)',
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                    ],
                  ),
                  subtitle: Text(
                    '@${u.username} · ${u.role}'
                    '${u.active ? '' : ' · deactivated'}',
                  ),
                  trailing: (u.isAdmin || u.canApprove)
                      ? Wrap(
                          spacing: 4,
                          children: [
                            if (u.canApprove)
                              Chip(
                                label: const Text('Approver'),
                                visualDensity: VisualDensity.compact,
                                backgroundColor: cs.secondaryContainer,
                              ),
                            if (u.isAdmin)
                              Chip(
                                label: const Text('Admin'),
                                visualDensity: VisualDensity.compact,
                                backgroundColor: cs.tertiaryContainer,
                              ),
                          ],
                        )
                      : null,
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class UserEditScreen extends StatefulWidget {
  final Profile? user;
  final Profile me;
  const UserEditScreen({super.key, this.user, required this.me});

  @override
  State<UserEditScreen> createState() => _UserEditScreenState();
}

class _UserEditScreenState extends State<UserEditScreen> {
  final _form = GlobalKey<FormState>();
  late final _username = TextEditingController(
    text: widget.user?.username ?? '',
  );
  late final _fullName = TextEditingController(
    text: widget.user?.fullName ?? '',
  );
  late final _role = TextEditingController(text: widget.user?.role ?? '');
  final _password = TextEditingController();
  late bool _isAdmin = widget.user?.isAdmin ?? false;
  late bool _canApprove = widget.user?.canApprove ?? false;
  late bool _active = widget.user?.active ?? true;
  bool _busy = false;
  bool _showPass = false;

  bool get _isNew => widget.user == null;
  bool get _isMe => widget.user?.id == widget.me.id;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final ok = await runWithFeedback(context, () {
      if (_isNew) {
        return Repo.createUser(
          username: _username.text.trim(),
          password: _password.text,
          role: _role.text.trim(),
          fullName: _fullName.text.trim(),
          isAdmin: _isAdmin,
          canApprove: _canApprove,
        );
      }
      return Repo.updateUser(
        username: widget.user!.username,
        password: _password.text,
        role: _role.text.trim(),
        fullName: _fullName.text.trim(),
        isAdmin: _isAdmin,
        canApprove: _canApprove,
        active: _active,
      );
    }, success: _isNew ? 'User created' : 'User updated');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final u = widget.user!;
    if (!await confirm(
      context,
      title: 'Delete ${u.username}?',
      message:
          'The account is removed and can no longer log in. '
          'Their past activity stays in the history.',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final ok = await runWithFeedback(
      context,
      () => Repo.deleteUser(u.username),
      success: 'User deleted',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'Add user' : 'Edit ${widget.user!.username}'),
        actions: [
          if (!_isNew && !_isMe)
            IconButton(
              tooltip: 'Delete user',
              onPressed: _busy ? null : _delete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _username,
              enabled: _isNew,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Username',
                helperText: 'Used to log in. 3-16 letters, digits, . _ -',
                border: OutlineInputBorder(),
              ),
              validator: (v) {
                final s = (v ?? '').trim();
                if (!RegExp(r'^[A-Za-z0-9._-]{3,16}$').hasMatch(s)) {
                  return '3-16 characters: letters, digits, . _ -';
                }
                if (['panel', 'system'].contains(s.toLowerCase())) {
                  return 'That name is reserved';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _fullName,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Full name (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _role,
              // A superintendent who can't approve would leave every alarm waiting.
              onChanged: (v) {
                if (v.trim().toLowerCase() == 'superintendent') {
                  setState(() => _canApprove = true);
                }
              },
              maxLength: 24,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Role',
                helperText: 'Type any role, e.g. Faculty',
                border: OutlineInputBorder(),
              ),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Enter a role' : null,
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final r in rolePresets)
                  ActionChip(
                    label: Text(r),
                    onPressed: () => setState(() {
                      _role.text = r;
                      // Picking the Superintendent role turns on approving too.
                      if (r == 'Superintendent') _canApprove = true;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _password,
              obscureText: !_showPass,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: _isNew
                    ? 'Password'
                    : 'New password (leave empty to keep)',
                helperText: 'At least 6 characters',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _showPass ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () => setState(() => _showPass = !_showPass),
                ),
              ),
              validator: (v) {
                final s = v ?? '';
                if (_isNew && s.isEmpty) return 'Enter a password';
                if (s.isNotEmpty && s.length < 6) {
                  return 'At least 6 characters';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              title: const Text('Administrator'),
              subtitle: const Text(
                'Can manage users, see history and change device settings',
              ),
              value: _isAdmin,
              onChanged: _isMe ? null : (v) => setState(() => _isAdmin = v),
            ),
            SwitchListTile(
              title: const Text('Superintendent (approves alarms)'),
              subtitle: const Text(
                'Alarms that other users add or change only ring after a '
                'superintendent approves them',
              ),
              value: _canApprove,
              onChanged: (v) => setState(() => _canApprove = v),
            ),
            if (!_isNew)
              SwitchListTile(
                title: const Text('Active'),
                subtitle: const Text('Deactivated accounts can\'t log in'),
                value: _active,
                onChanged: _isMe ? null : (v) => setState(() => _active = v),
              ),
            if (!_isNew)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Created ${DateFormat.yMMMd().format(widget.user!.createdAt.toLocal())}',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.save),
              label: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_isNew ? 'Create user' : 'Save changes'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
