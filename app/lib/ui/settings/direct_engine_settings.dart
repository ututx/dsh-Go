import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/settings_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../engine/engine_status.dart';
import '../phone/trace/phone_trace_page.dart';
import '../theme/app_icons.dart';
import '../workspace/text_prompt.dart';
import 'settings_widgets.dart';

/// Direct launch (off by default) and tawcroot launch (on by default), at most
/// one on; a change applies only after a deliberate engine stop/start. The LXC
/// container engine (Droidspaces) is configured here too, as developer options.
class DirectEngineSettings extends ConsumerStatefulWidget {
  const DirectEngineSettings({super.key});

  @override
  ConsumerState<DirectEngineSettings> createState() => _DirectEngineSettingsState();
}

class _DirectEngineSettingsState extends ConsumerState<DirectEngineSettings> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(localRuntimeProvider);
    final status = runtime.status;
    final l10n = context.l10n;
    // A container this session did not start still holds the engine; nothing
    // here may be reconfigured until it is stopped on the engine page.
    final up = externalEngineUp(status);
    final stopped = !status.phase.isBusy && status.phase != RuntimePhase.running && !up;
    final enabled =
        runtime.loaded && stopped && !_saving && (status.directEngineAvailable || status.directEngineEnabled);
    // Safe mode launches compatibly by design: not a sign the runtime needs it.
    // After Direct failed to launch, native reports the switch off until the
    // user turns it on again (a new try).
    final fallback = status.directEngineFallbackReason;
    final directFailed = fallback == 'directFailed';
    // A tawcroot start's fallback is the tawcroot switch's to explain.
    final runtimeNeedsCompatible =
        !status.tawcEngineEnabled &&
        fallback != null &&
        fallback != 'safeRecovery' &&
        !directFailed &&
        !fallback.startsWith('tawcroot');
    final tawcFailed = fallback == 'tawcrootFailed';
    final tawcEnabled =
        runtime.loaded && stopped && !_saving && (status.tawcEngineAvailable || status.tawcEngineEnabled);
    final tawcHint = !status.tawcEngineAvailable
        ? l10n.phoneTawcUnavailable
        : tawcFailed && !status.tawcEngineEnabled
        ? l10n.phoneTawcFailedHint
        : status.tawcEngineEnabled && fallback != null && fallback != 'safeRecovery'
        ? l10n.phoneDirectCompatibleHint
        : !stopped
        ? l10n.phoneDirectStopFirst
        : status.inSafeMode
        ? l10n.phoneDirectSafeHint
        : l10n.phoneTawcHint;
    final lxcEnabled = runtime.loaded && stopped && !_saving && (status.lxcEngineAvailable || status.lxcEngineEnabled);
    final lxcHint = !status.lxcEngineAvailable
        ? l10n.phoneLxcNeedsDroidspaces
        : !stopped
        ? l10n.phoneDirectStopFirst
        : status.lxcEngineEnabled
        ? l10n.phoneLxcRunning
        : l10n.phoneLxcHint;
    final hint = !status.directEngineAvailable
        ? l10n.phoneDirectNeedsRuntime
        : directFailed && !status.directEngineEnabled
        ? l10n.phoneDirectFailedHint
        : runtimeNeedsCompatible
        ? l10n.phoneDirectCompatibleHint
        : !stopped
        ? l10n.phoneDirectStopFirst
        : status.inSafeMode
        ? l10n.phoneDirectSafeHint
        : l10n.phoneDirectHint;

    return SettingsSection(
      title: l10n.phoneDeveloperOptions,
      children: [
        SettingsTile(
          title: '${l10n.phoneControlTitle} · ${l10n.activityTraceTitle}',
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PhoneTracePage())),
        ),
        // Only after a direct launch failed: a fallback already runs compatibly
        // and the switch's hint says so.
        if (status.directEngineEnabled && status.launchSelectedMode == 'direct' && status.launchFailureReason != null)
          SettingsTile(
            title: l10n.phoneReturnCompatible,
            subtitle: stopped ? null : l10n.phoneDirectStopFirst,
            onTap: enabled ? () => _change(false) : null,
          ),
        SettingsSwitchTile(
          title: l10n.phoneDirectEngine,
          subtitle: hint,
          value: status.directEngineEnabled,
          onChanged: enabled ? _change : null,
        ),
        SettingsSwitchTile(
          title: l10n.phoneTawcEngine,
          subtitle: tawcHint,
          value: status.tawcEngineEnabled,
          onChanged: tawcEnabled ? _changeTawc : null,
        ),
        // The LXC engine: config only, start/stop stays on the engine page.
        SettingsSwitchTile(
          title: l10n.phoneLxcEngine,
          subtitle: lxcHint,
          value: status.lxcEngineEnabled,
          onChanged: lxcEnabled ? _changeLxc : null,
        ),
        // The container setup lives in Droidspaces; the engine must match it
        // by name, so rename here rather than in the app.
        SettingsTile(
          title: l10n.phoneLxcContainerTitle,
          subtitle: status.lxcContainerName?.isNotEmpty == true ? status.lxcContainerName : l10n.phoneLxcContainerHint,
          trailing: const Icon(AppIcons.edit, size: 18),
          onTap: stopped && !_saving ? _renameLxcContainer : null,
        ),
        // A container image without our manifest's dsh layout runs its own
        // launcher; the app replaces the guest command, keeping env.
        SettingsTile(
          title: l10n.phoneLxcCmdTitle,
          subtitle: l10n.phoneLxcCmdHint,
          trailing: const Icon(AppIcons.edit, size: 18),
          onTap: stopped && !_saving ? _renameLxcCmd : null,
        ),
        SettingsSwitchTile(
          title: l10n.phoneEngineAutoStart,
          subtitle: l10n.phoneAutoStartExternalHint,
          value: ref.watch(settingsProvider).autoStartExternal,
          onChanged: stopped ? (v) => unawaited(ref.read(settingsProvider.notifier).setAutoStartExternal(v)) : null,
        ),
      ],
    );
  }

  Future<void> _changeTawc(bool value) async {
    setState(() => _saving = true);
    try {
      await ref.read(runtimeBridgeProvider).setTawcEngine(value);
    } catch (_) {
      if (mounted) showBriefNotice(context, context.l10n.phoneDirectChangeFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _change(bool value) async {
    setState(() => _saving = true);
    try {
      await ref.read(runtimeBridgeProvider).setDirectEngine(value);
    } catch (_) {
      if (mounted) showBriefNotice(context, context.l10n.phoneDirectChangeFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
    if (!mounted) return;
    String? text;
    if (detected.isNotEmpty) {
      final chosen = await showAppDialog<String>(
        context: context,
        builder: (_) => _ContainerPicker(containers: detected),
      );
      if (!mounted) return;
      text = chosen;
    }
    text ??= await showTextPrompt(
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
}

/// Lists the containers this device has, one row per name; picking one
/// resolves to it. Cancel resolves to null, and the caller falls back to
/// the manual field.
class _ContainerPicker extends StatelessWidget {
  const _ContainerPicker({required this.containers});

  final List<String> containers;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final name in containers) ListTile(title: Text(name), onTap: () => Navigator.of(context).pop(name)),
        ],
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(null), child: Text(context.l10n.commonCancel))],
    );
  }
}
