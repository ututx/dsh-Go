import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../theme/app_icons.dart';
import '../workspace/text_prompt.dart';
import 'settings_widgets.dart';

/// The engine in an external container (Droidspaces): pick the container, give
/// its dsh launcher, switch the engine host on. Independent of the internal
/// container's launch methods; applying needs the engine stopped.
class ExternalEngineSettings extends ConsumerStatefulWidget {
  const ExternalEngineSettings({super.key});

  @override
  ConsumerState<ExternalEngineSettings> createState() => _ExternalEngineSettingsState();
}

class _ExternalEngineSettingsState extends ConsumerState<ExternalEngineSettings> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(localRuntimeProvider);
    final status = runtime.status;
    final l10n = context.l10n;
    final stopped = !status.phase.isBusy && status.phase != RuntimePhase.running;
    // The Droidspaces backend must exist; the engine then runs in the container.
    final available = status.lxcEngineAvailable;
    final enabled =
        runtime.loaded && stopped && !_saving && (available || status.lxcEngineEnabled);
    final hint = !available
        ? l10n.phoneLxcNeedsDroidspaces
        : !stopped
        ? l10n.phoneDirectStopFirst
        : status.inSafeMode
        ? l10n.phoneDirectSafeHint
        : status.lxcEngineEnabled
        ? l10n.phoneLxcRunning
        : l10n.phoneLxcHint;

    return SettingsSection(
      title: l10n.phoneExternalEngineTitle,
      children: [
        SettingsSwitchTile(
          title: l10n.phoneLxcEngine,
          subtitle: hint,
          value: status.lxcEngineEnabled,
          onChanged: enabled ? _changeLxc : null,
        ),
        // The container setup lives in Droidspaces; the engine must match it
        // by name, so rename here rather than in the container app.
        SettingsTile(
          title: l10n.phoneLxcContainerTitle,
          subtitle: status.lxcContainerName?.isNotEmpty == true
              ? status.lxcContainerName
              : l10n.phoneLxcContainerHint,
          trailing: const Icon(AppIcons.edit, size: 18),
          onTap: _renameLxcContainer,
        ),
        // A container image without our manifest's dsh layout runs its own
        // launcher; the app replaces the guest command, keeping its env.
        SettingsTile(
          title: l10n.phoneLxcCmdTitle,
          subtitle: l10n.phoneLxcCmdHint,
          trailing: const Icon(AppIcons.edit, size: 18),
          onTap: _renameLxcCmd,
        ),
      ],
    );
  }

  Future<void> _changeLxc(bool value) async {
    setState(() => _saving = true);
    try {
      await ref.read(runtimeBridgeProvider).setLxcEngine(value);
    } catch (_) {
      if (mounted) showBriefNotice(context, context.l10n.phoneDirectChangeFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _renameLxcContainer() async {
    final bridge = ref.read(runtimeBridgeProvider);
    final detected = await bridge.listLxcContainers();
    final chosen = detected.isEmpty
        ? null
        : await _pickContainer(detected);
    final text = chosen ??
        await showTextPrompt(
      context,
      title: context.l10n.phoneLxcContainerTitle,
      initial: ref.read(localRuntimeProvider).status.lxcContainerName ?? '',
      hint: 'dsh',
      validate: (name) {
        if (name.isEmpty) return context.l10n.phoneLxcContainerNameRequired;
        if (!RegExp(r'^[A-Za-z0-9._\- ]+$').hasMatch(name)) {
          return context.l10n.phoneLxcContainerNameInvalid;
        }
        return null;
      },
    );
    if (text == null || text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      await bridge.setLxcContainerName(text.trim());
    } catch (_) {
      if (mounted) showBriefNotice(context, context.l10n.phoneDirectChangeFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _renameLxcCmd() async {
    final text = await showTextPrompt(
      context,
      title: context.l10n.phoneLxcCmdTitle,
      initial: ref.read(localRuntimeProvider).status.lxcLaunchCmd ?? '',
      caption: context.l10n.phoneLxcCmdHint,
      confirm: context.l10n.phoneLxcCmdSave,
      validate: (name) {
        if (name.isEmpty) return context.l10n.phoneLxcCmdRequired;
        return null;
      },
    );
    if (text == null) return;
    setState(() => _saving = true);
    try {
      await ref.read(runtimeBridgeProvider).setLxcLaunchCmd(text.trim());
    } catch (_) {
      if (mounted) showBriefNotice(context, context.l10n.phoneDirectChangeFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// A chooser over [containers]; null when cancelled, or the user takes the
  /// manual field instead.
  Future<String?> _pickContainer(List<String> containers) async {
    return showAppDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final name in containers)
              ListTile(
                title: Text(name),
                onTap: () => Navigator.of(context).pop(name),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: Text(context.l10n.commonCancel),
          ),
        ],
      ),
    );
  }
}
