import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/settings_state.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/page_hero.dart';
import '../engine/engine_status.dart';
import '../engine/log_view.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workspace/text_prompt.dart';
import 'background_guide_page.dart';
import 'diagnostics_page.dart';
import 'settings_widgets.dart';

/// The engine in an external container (Droidspaces). Self-contained: own
/// actions and status chrome; no dependency on the internal container's
/// engine screen. Configured by container name and launch command.
class ExternalEngineSettings extends ConsumerStatefulWidget {
  const ExternalEngineSettings({super.key});

  @override
  ConsumerState<ExternalEngineSettings> createState() => _ExternalEngineSettingsState();
}

class _ExternalEngineSettingsState extends ConsumerState<ExternalEngineSettings> {
  bool _saving = false;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(localRuntimeProvider);
    final status = runtime.status;
    final l10n = context.l10n;
    // This page manages the external host only: its own phase, whatever the
    // internal engine is doing; hostPhase narrows the shared phase to it.
    // The container outlives this session: while it holds the engine, this
    // page's own phase reads as running even though this app did not start it.
    final ownPhase = hostPhase(status, external: true);
    final externalPhase = externalEngineUp(status) || ownPhase == RuntimePhase.running
        ? RuntimePhase.running
        : ownPhase;
    final stopped = !externalPhase.isBusy && externalPhase != RuntimePhase.running;
    final running = externalPhase == RuntimePhase.running;
    // The Droidspaces backend must exist; the engine then runs in the container.
    final available = status.lxcEngineAvailable;
    final enabled =
        runtime.loaded && stopped && !_saving && (available || status.lxcEngineEnabled);
    final hostOn = status.lxcEngineEnabled;
    final hostHint = !available
        ? l10n.phoneLxcNeedsDroidspaces
        : !stopped
        ? l10n.phoneDirectStopFirst
        : status.inSafeMode
        ? l10n.phoneDirectSafeHint
        : hostOn
        ? l10n.phoneLxcRunning
        : l10n.phoneLxcHint;
    final logHeight = (MediaQuery.sizeOf(context).height * 0.42).clamp(260.0, 520.0);

    return AppPage(
      title: l10n.phoneExternalEngineTitle,
      hero: PageHero(
        leading: const Icon(AppIcons.engine, size: 26),
        title: l10n.phoneExternalEngineTitle,
        subtitle: Text(
          running && hostOn
              ? l10n.phoneLxcRunning
              : (status.error?.isNotEmpty == true
                  ? status.error!
                  : hostOn
                      ? l10n.phoneLxcHint
                      : l10n.phoneLxcNeedsDroidspaces),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      slivers: [
        SliverList.list(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: _Actions(
                phase: externalPhase,
                busy: _busy,
                onStart: _start,
                onStop: _stop,
                onRestart: _restart,
              ),
            ),
            SettingsSection(
              title: l10n.phoneExternalEngineConfig,
              children: [
                SettingsSwitchTile(
                  title: l10n.phoneLxcEngine,
                  subtitle: hostHint,
                  value: hostOn,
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
                  subtitle: l10n.phoneAutoStartExternalHint,
                  value: ref.watch(settingsProvider).autoStartExternal,
                  onChanged: stopped
                      ? (v) => unawaited(
                          ref.read(settingsProvider.notifier).setAutoStartExternal(v),
                        )
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 24),
            // Logs belong to this page's own engine host: while the internal
            // engine runs, the container one has nothing to log.
            if (externalPhase.isBusy ||
                externalPhase == RuntimePhase.running ||
                externalPhase == RuntimePhase.error)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: TerminalCard(
                  title: l10n.phoneEngineLogs,
                  lines: ref.watch(localRuntimeLogsProvider),
                  height: logHeight,
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Text(
                  l10n.phoneEngineLogsIdle,
                  style: Theme.of(context).textTheme.bodySmall,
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
                  title: l10n.diagnosticsForAi,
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

  Future<void> _start() async {
    setState(() => _busy = true);
    try {
      await ref.read(runtimeBridgeProvider).start();
    } catch (_) {
      if (mounted) showBriefNotice(context, context.l10n.phoneDirectChangeFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(context.l10n.phoneEngineStopTitle),
        content: Text(context.l10n.phoneEngineStopBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.commonStop),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await ref.read(runtimeBridgeProvider).stop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restart() async {
    setState(() => _busy = true);
    try {
      await ref.read(runtimeBridgeProvider).stop();
      await ref.read(runtimeBridgeProvider).start();
    } catch (_) {
      if (mounted) showBriefNotice(context, context.l10n.phoneDirectChangeFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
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
    final chosen = detected.isEmpty
        ? null
        : await showAppDialog<String>(
            context: context,
            builder: (_) => _ContainerPicker(containers: detected),
          );
    if (!mounted) return;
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

/// 启动 · 停止 · 重启: three equal-width capsules, copied from the engine
/// page so the two hosts feel identical (self-contained, no shared widget).
class _Actions extends StatelessWidget {
  const _Actions({
    required this.phase,
    required this.busy,
    required this.onStart,
    required this.onStop,
    required this.onRestart,
  });

  final RuntimePhase phase;
  final bool busy;
  final Future<void> Function() onStart;
  final Future<void> Function() onStop;
  final Future<void> Function() onRestart;

  static const height = 44.0;
  static const gap = 10.0;

  @override
  Widget build(BuildContext context) {
    final down = phase == RuntimePhase.installed || phase == RuntimePhase.error;
    final running = phase == RuntimePhase.running;
    // On this page phase==running with the LXC switch off means the internal
    // host's engine is running; starting a second engine must be refused.
    final otherHost = phase == RuntimePhase.running;
    return Row(
      children: [
        Expanded(
          child: _Capsule(
            icon: AppIcons.play,
            label: phase == RuntimePhase.error ? context.l10n.phoneEngineStartAgain : context.l10n.phoneEngineStart,
            busy: busy,
            primary: down,
            onTap: down && !otherHost ? onStart : null,
          ),
        ),
        const SizedBox(width: gap),
        Expanded(
          child: _Capsule(
            icon: AppIcons.stop,
            label: context.l10n.commonStop,
            busy: busy,
            onTap: running ? onStop : null,
          ),
        ),
        const SizedBox(width: gap),
        Expanded(
          child: _Capsule(
            icon: AppIcons.restart,
            label: context.l10n.phoneEngineRestart,
            busy: busy,
            // Same as the internal page: restart exists to bounce a running engine.
            onTap: running ? onRestart : null,
          ),
        ),
      ],
    );
  }
}

class _Capsule extends StatelessWidget {
  const _Capsule({required this.icon, required this.label, this.onTap, this.primary = false, this.busy = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final enabled = onTap != null;
    final bg = primary && enabled
        ? scheme.primary
        : (dark ? Colors.white.withValues(alpha: 0.08) : scheme.onSurface.withValues(alpha: 0.06));
    final fg = primary && enabled ? scheme.onPrimary : scheme.onSurface;
    final duration = AppMotion.of(context, AppMotion.standard);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: AnimatedOpacity(
        opacity: enabled || busy ? 1 : 0.42,
        duration: duration,
        child: Material(
          color: Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.std,
            constraints: const BoxConstraints(minHeight: _Actions.height),
            decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
            child: InkWell(
              onTap: onTap,
              splashFactory: rowSplash(context),
              highlightColor: fg.withValues(alpha: 0.08),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox.square(
                      dimension: 20,
                      child: busy
                          ? Padding(
                              padding: const EdgeInsets.all(2.5),
                              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                            )
                          : Icon(icon, size: 20, color: fg),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(color: fg),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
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
