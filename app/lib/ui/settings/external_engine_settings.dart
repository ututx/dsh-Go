import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/settings_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/page_hero.dart';
import '../engine/engine_screen.dart' show EngineActions, engineDetail;
import '../engine/log_view.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../workspace/text_prompt.dart';
import 'background_guide_page.dart';
import 'diagnostics_page.dart';
import 'settings_widgets.dart';

/// The engine in an external container (Droidspaces): manage it like the
/// internal container, and configure which container it runs in. The engine
/// host choice is the LXC switch; the rest of the page mirrors the engine
/// management the internal container page offers.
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
    final logHeight = (MediaQuery.sizeOf(context).height * 0.42).clamp(260.0, 520.0);

    return AppPage(
      title: l10n.phoneExternalEngineTitle,
      hero: PageHero(
        leading: const Icon(AppIcons.engine, size: 26),
        title: l10n.phoneExternalEngineTitle,
        subtitle: Text(engineDetail(status)),
      ),
      slivers: [
        SliverList.list(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: EngineActions(phase: status.phase),
            ),
            SettingsSection(
              title: l10n.phoneExternalEngineConfig,
              children: [
                SettingsSwitchTile(
                  title: l10n.phoneLxcEngine,
                  subtitle: hint,
                  value: status.lxcEngineEnabled,
                  onChanged: enabled ? _changeLxc : null,
                ),
                // The container setup lives in Droidspaces; the engine must
                // match it by name, so rename here rather than in the app.
                SettingsTile(
                  title: l10n.phoneLxcContainerTitle,
                  subtitle: status.lxcContainerName?.isNotEmpty == true
                      ? status.lxcContainerName
                      : l10n.phoneLxcContainerHint,
                  trailing: const Icon(AppIcons.edit, size: 18),
                  onTap: _renameLxcContainer,
                ),
                // A container image without our manifest's dsh layout runs its
                // own launcher; the app replaces the guest command, keeping env.
                SettingsTile(
                  title: l10n.phoneLxcCmdTitle,
                  subtitle: l10n.phoneLxcCmdHint,
                  trailing: const Icon(AppIcons.edit, size: 18),
                  onTap: _renameLxcCmd,
                ),
              ],
            ),
            const SizedBox(height: 24),
            SettingsSection(
              title: l10n.hubEngineStartup,
              children: [
                SettingsSwitchTile(
                  title: l10n.phoneEngineAutoStart,
                  
                  value: ref.watch(settingsProvider).autoStartLocal,
                  onChanged: stopped
                      ? (v) => unawaited(
                          ref.read(settingsProvider.notifier).setAutoStartLocal(v),
                        )
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: TerminalCard(
                title: l10n.phoneEngineLogs,
                lines: ref.watch(localRuntimeLogsProvider),
                height: logHeight,
              ),
            ),
            SettingsSection(
              title: l10n.commonMore,
              children: [
                SettingsTile(
                  title: l10n.phoneEngineKeepAlive,
                  subtitle: l10n.phoneEngineKeepAliveHint,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const BackgroundGuidePage()),
                  ),
                ),
                SettingsTile(
                  title: l10n.phoneEngineDiagnosticsHint.isNotEmpty
                    ? l10n.diagnosticsForAi
                    : l10n.phoneEngineDiagnosticsHint,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const DiagnosticsPage()),
                  ),
                ),
              ],
            ),
          ],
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
        : await showAppDialog<String>(
            context: context,
            builder: (_) => _ContainerPicker(containers: detected),
          );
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
    );
  }
}
