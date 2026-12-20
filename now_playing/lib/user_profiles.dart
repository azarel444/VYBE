import 'package:flutter/material.dart';
import 'settings.dart';

/// Local appearance presets. Switching does not change playback or pairing.
class UserProfilesDialog extends StatefulWidget {
  final AppSettings settings;
  final bool headUnit;
  const UserProfilesDialog({super.key, required this.settings, this.headUnit = false});

  @override
  State<UserProfilesDialog> createState() => _UserProfilesDialogState();
}

class _UserProfilesDialogState extends State<UserProfilesDialog> {
  AppSettings get settings => widget.settings;
  bool _busy = false;
  String? _error;

  Future<void> _perform(Future<void> Function() action, {bool close = false}) async {
    if (_busy || !settings.userProfilesReady) return;
    setState(() { _busy = true; _error = null; });
    try {
      await action();
      if (!mounted) return;
      setState(() => _busy = false);
      if (close) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is ArgumentError ? error.message.toString() : 'Could not save profile. Please try again.';
      });
    }
  }

  Future<String?> _askName(String title, {String initial = ''}) async {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          maxLength: 32,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(labelText: 'Profile name'),
          onChanged: (text) => value = text,
          onFieldSubmitted: (text) => Navigator.of(ctx).pop(text),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(value), child: const Text('Save')),
        ],
      ),
    );
  }

  Future<void> _create({VybeProfile? copy}) async {
    final name = await _askName(copy == null ? 'Create profile' : 'Duplicate profile',
      initial: copy == null ? '' : '${copy.name.length > 27 ? copy.name.substring(0, 27) : copy.name} Copy');
    if (!mounted || name == null) return;
    await _perform(() => settings.createUserProfile(name, copyFrom: copy?.id), close: true);
  }

  Future<void> _rename(VybeProfile profile) async {
    final name = await _askName('Rename profile', initial: profile.name);
    if (!mounted || name == null) return;
    await _perform(() => settings.renameUserProfile(profile.id, name));
  }

  Future<void> _delete(VybeProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${profile.name}?'),
        content: const Text('Its appearance settings will be removed from this device. Music and artwork are not affected.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _perform(() => settings.deleteUserProfile(profile.id));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        final enabled = !_busy && settings.userProfilesReady;
        final profiles = settings.userProfiles;
        final accent = Theme.of(context).colorScheme.primary;
        return PopScope(
          canPop: !_busy,
          child: Dialog(
            insetPadding: EdgeInsets.symmetric(horizontal: widget.headUnit ? 24 : 14, vertical: 16),
            backgroundColor: const Color(0xFF181B23),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 520, maxHeight: MediaQuery.sizeOf(context).height * .86),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const Icon(Icons.people_alt_outlined, color: Colors.white),
                    const SizedBox(width: 12),
                    const Expanded(child: Text('Profiles', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600))),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: _busy ? null : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, color: Colors.white70),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  const Text('Your themes and visual customizations are saved separately in each profile.',
                    style: TextStyle(color: Colors.white60, fontSize: 13)),
                  const SizedBox(height: 14),
                  if (!enabled) const LinearProgressIndicator(minHeight: 2),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: profiles.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final profile = profiles[index];
                        final active = profile.id == settings.activeUserProfile;
                        return Material(
                          borderRadius: BorderRadius.circular(10),
                          color: active ? accent.withOpacity(.14) : const Color(0xFF242832),
                          child: ListTile(
                            minTileHeight: widget.headUnit ? 64 : 54,
                            enabled: enabled,
                            leading: Icon(active ? Icons.check_circle : Icons.person_outline,
                              color: active ? accent : Colors.white70),
                            title: Text(profile.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
                            subtitle: active ? const Text('Active', style: TextStyle(color: Colors.white60)) : null,
                            onTap: active || !enabled ? null : () => _perform(
                              () => settings.selectUserProfile(profile.id), close: true),
                            trailing: PopupMenuButton<String>(
                              enabled: enabled,
                              icon: const Icon(Icons.more_vert, color: Colors.white70),
                              onSelected: (value) {
                                if (value == 'rename') _rename(profile);
                                if (value == 'duplicate') _create(copy: profile);
                                if (value == 'delete') _delete(profile);
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(value: 'rename', child: Text('Rename')),
                                const PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                                if (!active) const PopupMenuItem(value: 'delete', child: Text('Delete')),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (_error != null) Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: enabled ? () => _create() : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Create profile'),
                    style: FilledButton.styleFrom(minimumSize: Size(0, widget.headUnit ? 52 : 46)),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}
