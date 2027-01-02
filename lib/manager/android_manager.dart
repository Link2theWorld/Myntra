import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/banner.dart';

class AndroidManager extends ConsumerStatefulWidget {
  final Widget child;

  const AndroidManager({super.key, required this.child});

  @override
  ConsumerState<AndroidManager> createState() => _AndroidContainerState();
}

class _AndroidContainerState extends ConsumerState<AndroidManager>
    with ServiceListener {
  /// Lets a run settle before the updates that waited for it go out.
  static const _updateDelay = Duration(seconds: 3);

  @override
  void initState() {
    super.initState();
    ref.listenManual(appSettingProvider.select((state) => state.hidden), (
      prev,
      next,
    ) {
      app?.updateExcludeFromRecents(next);
    }, fireImmediately: true);
    ref.listenManual(loadedLocaleProvider, (prev, next) {
      if (prev != null && prev != next && !safeModeBuild) {
        app?.initShortcuts();
      }
    });
    ref.listenManual(sharedStateProvider, (prev, next) {
      if (prev != next) {
        debouncer.call(FunctionTag.saveSharedFile, () async {
          await preferences.saveShareState(next);
          // The tunnel cannot read these preferences, only the App Group.
          if (system.isIOS) {
            await service?.syncState(next);
          }
        }, duration: const Duration(seconds: 1));
        if (prev?.needSyncSharedState != next.needSyncSharedState) {
          service?.syncState(next.needSyncSharedState);
        }
      }
    });
    ref.listenManual(
      phoneTunnelUpProvider,
      (_, up) => _onTunnel(up),
      fireImmediately: true,
    );
    service?.addListener(this);
    app?.onPackagesChanged = _reloadPackages;
  }

  /// Android's download manager would finish an update directly.
  void _onTunnel(bool up) {
    if (up) {
      debouncer.call(
        FunctionTag.phoneUpdates,
        _updateDue,
        duration: _updateDelay,
      );
    } else {
      debouncer.cancel(FunctionTag.phoneUpdates);
      ref.read(commonActionProvider.notifier).cancelUpdateDownload();
    }
  }

  Future<void> _updateDue() async {
    for (final update in [
      () => ref.read(profilesActionProvider.notifier).autoUpdateProfiles(),
      () => ref.read(resourcesActionProvider.notifier).autoUpdate(),
      () => ref.read(commonActionProvider.notifier).autoUpdate(),
    ]) {
      if (!mounted || !ref.read(phoneTunnelUpProvider)) return;
      await globalState.safeRun<Object?>(update);
    }
  }

  /// A reload reads every installed app's label, and a round of store updates
  /// reports each app on its own.
  void _reloadPackages() {
    if (ref.read(packagesProvider).isEmpty) {
      return;
    }
    debouncer.call(FunctionTag.reloadPackages, () async {
      if (mounted) {
        await ref.read(systemActionProvider.notifier).getPackages();
      }
    }, duration: const Duration(seconds: 2));
  }

  @override
  void dispose() {
    debouncer.cancel(FunctionTag.reloadPackages);
    debouncer.cancel(FunctionTag.phoneUpdates);
    if (app?.onPackagesChanged == _reloadPackages) {
      app?.onPackagesChanged = null;
    }
    service?.removeListener(this);
    super.dispose();
  }

  @override
  void onServiceEvent(CoreEvent event) {
    coreEventManager.sendEvent(event);
    super.onServiceEvent(event);
  }

  @override
  void onServiceStarted() {
    ref.read(phoneRunActionProvider.notifier).onStarted();
    super.onServiceStarted();
  }

  @override
  void onServiceKept() {
    ref.read(phoneRunActionProvider.notifier).onKept();
    super.onServiceKept();
  }

  @override
  void onServiceHeld({required bool retrying}) {
    ref.read(phoneRunActionProvider.notifier).onHeld(retrying: retrying);
    super.onServiceHeld(retrying: retrying);
  }

  @override
  void onServiceStopped([ServiceStartFailure? failure]) {
    unawaited(ref.read(setupActionProvider.notifier).setRunning(false));
    if (failure != null) {
      dialogs.showBanner(failure.label, level: BannerLevel.error);
    }
    super.onServiceStopped(failure);
  }

  @override
  void onCoreChanged({required bool tunnel}) {
    if (tunnel) onServiceStarted();
    unawaited(ref.read(setupActionProvider.notifier).adoptCore(tunnel: tunnel));
    super.onCoreChanged(tunnel: tunnel);
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
