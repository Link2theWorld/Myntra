part of '../action.dart';

@Riverpod(keepAlive: true)
class CommonAction extends _$CommonAction {
  CoreController get _core => ref.read(coreHandlerProvider);
  bool _isUpdatingTraffic = false;
  CancelToken? _updateCancelToken;

  @override
  void build() {}

  void toggleRunning() {
    final running = !ref.read(isStartProvider);
    if (running && ref.read(coreStatusProvider) == CoreStatus.disconnected) {
      ref.read(setupActionProvider.notifier).resumeOnRestart();
      unawaited(
        globalState.safeRun(ref.read(coreActionProvider.notifier).restartCore),
      );
      return;
    }
    unawaited(
      globalState.safeRun(
        () => ref
            .read(setupActionProvider.notifier)
            .setRunning(
              running,
              initialize: running && !ref.read(initProvider),
            ),
      ),
    );
  }

  void updateSpeedStatistics() {
    ref
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(showTrayTitle: !state.showTrayTitle));
  }

  void updateMonochromeTrayIcon() {
    ref
        .read(appSettingProvider.notifier)
        .update(
          (state) =>
              state.copyWith(monochromeTrayIcon: !state.monochromeTrayIcon),
        );
  }

  void updateMode() {
    ref.read(patchClashConfigProvider.notifier).update((state) {
      final index = Mode.values.indexWhere((item) => item == state.mode);
      if (index == -1) return state;
      final nextIndex = index + 1 > Mode.values.length - 1 ? 0 : index + 1;
      return state.copyWith(mode: Mode.values[nextIndex]);
    });
  }

  Future<void> updateTraffic() async {
    if (_isUpdatingTraffic) {
      return;
    }
    _isUpdatingTraffic = true;
    try {
      final onlyStatisticsProxy = ref.read(
        appSettingProvider.select((state) => state.onlyStatisticsProxy),
      );
      final (traffic, totalTraffic, _) = await (
        _readTraffic(() => _core.getTraffic(onlyStatisticsProxy)),
        _readTraffic(() => _core.getTotalTraffic(onlyStatisticsProxy)),
        _updateNodeTraffic(),
      ).wait;
      if (traffic != null) {
        ref.read(trafficsProvider.notifier).addTraffic(traffic);
      }
      if (totalTraffic != null) {
        ref.read(totalTrafficProvider.notifier).value = totalTraffic;
      }
    } finally {
      _isUpdatingTraffic = false;
    }
  }

  Future<void> _updateNodeTraffic() async {
    final Map<String, NodeTraffic> nodes;
    try {
      nodes = await _core.getNodeTraffic();
    } catch (error) {
      commonPrint.log(
        'updateNodeTraffic error: $error',
        logLevel: coreFailureLogLevel(error),
      );
      return;
    }
    if (!ref.mounted) return;
    ref.read(nodeSpeedsProvider.notifier).value = {
      for (final MapEntry(:key, :value) in nodes.entries)
        if (value.up > 0 || value.down > 0)
          key: Traffic(up: value.up, down: value.down),
    };
    ref.read(nodeUsageProvider.notifier).add({
      for (final MapEntry(:key, :value) in nodes.entries)
        if (value.upload > 0 || value.download > 0)
          key: Traffic(up: value.upload, down: value.download),
    });
    if (ref.read(serverQuotasProvider).isEmpty) return;
    final servers = ref.read(nodeServersProvider);
    final now = DateTime.now();
    final bytesByHost = <String, Map<DateTime, int>>{};
    for (final MapEntry(:key, :value) in nodes.entries) {
      final host = servers[key];
      if (host == null) continue;
      final bytesAt = bytesByHost[host] ??= {};
      final moved = value.quarterHours.isEmpty
          ? {now: value.upload + value.download}
          : {
              for (final MapEntry(:key, :value) in value.quarterHours.entries)
                DateTime.fromMillisecondsSinceEpoch(key * 1000): value,
            };
      for (final MapEntry(key: at, value: bytes) in moved.entries) {
        if (bytes > 0) {
          bytesAt.update(at, (sum) => sum + bytes, ifAbsent: () => bytes);
        }
      }
    }
    ref.read(serverQuotasProvider.notifier).add(bytesByHost);
  }

  Future<Traffic?> _readTraffic(Future<Traffic> Function() request) async {
    try {
      return await request();
    } catch (error) {
      commonPrint.log(
        'updateTraffic error: $error',
        logLevel: coreFailureLogLevel(error),
      );
      return null;
    }
  }

  Future<void> setProtectionPaused(bool paused) async {
    if (!paused) {
      await ref.read(setupActionProvider.notifier).resumeProtection();
      if (!ref.read(isStartProvider)) toggleRunning();
      return;
    }
    if (ref.read(appSettingProvider).protectionPaused) return;
    await windowPort?.show();
    final confirmed = await dialogs.showMessage(
      title: currentAppLocalizations.pauseProtectionTitle,
      message: TextSpan(text: currentAppLocalizations.pauseProtectionConfirm),
      confirmText: currentAppLocalizations.pauseProtection,
    );
    if (confirmed != true) return;
    if (!await _releaseAsAdministrator()) {
      await _engageAgain();
      dialogs.showBanner(
        currentAppLocalizations.pauseProtectionNeedsAdmin,
        level: BannerLevel.error,
      );
      return;
    }
    if (!await _pauseProtection()) {
      dialogs.showBanner(
        currentAppLocalizations.pauseProtectionFailed,
        level: BannerLevel.error,
      );
    }
  }

  Future<bool> _pauseProtection() async {
    final connected = ref.read(coreStatusProvider) == CoreStatus.connected;
    if (connected &&
        !await _pauseGuard() &&
        !(await _releaseAsAdministrator() && await _pauseGuard())) {
      await _engageAgain();
      return false;
    }
    ref
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(protectionPaused: true));
    try {
      if (ref.read(isStartProvider)) {
        await ref.read(setupActionProvider.notifier).setRunning(false);
      }
      if (!connected ||
          (await _core.getGuardStatus()).state == GuardState.off) {
        return true;
      }
    } catch (error) {
      commonPrint.log(
        'Pausing protection failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    return _releaseAsAdministrator();
  }

  Future<bool> _pauseGuard() async {
    try {
      await _core.pauseGuard(true);
      return true;
    } catch (error) {
      commonPrint.log(
        'pauseGuard failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return false;
    }
  }

  Future<bool> _releaseAsAdministrator() {
    return system.releaseKillSwitchAsAdministrator(
      currentAppLocalizations.pauseProtectionAdminPrompt,
    );
  }

  /// A failed release may have lifted the block under a running Core.
  Future<void> _engageAgain() =>
      ref.read(coreActionProvider.notifier).syncLanAllowList();

  Future<bool> exportDiagnostics() async {
    final logs = ref
        .read(logsProvider)
        .list
        .map((log) => '${log.dateTime} [${log.logLevel.name}] ${log.payload}')
        .join('\n');
    final archive = await compute(diagnosticsArchive, (
      summary: await _diagnosticsSummary(),
      logs: logs,
      home: Platform.environment[system.isWindows ? 'USERPROFILE' : 'HOME'],
    ));
    final name = '${appName}_diagnostics_${DateTime.now().show}.zip';
    return await picker.saveFile(name, archive) != null;
  }

  Future<String> _diagnosticsSummary() async {
    final coreStatus = ref.read(coreStatusProvider);
    final config = ref.read(patchClashConfigProvider);
    GuardStatus? guard;
    if (coreStatus == CoreStatus.connected) {
      try {
        guard = await _core.getGuardStatus();
      } catch (error) {
        commonPrint.log(
          'getGuardStatus error: $error',
          logLevel: coreFailureLogLevel(error),
        );
      }
    }
    return [
      '$appName ${installedVersionLabel(globalState.packageInfo.version)}',
      'os: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'abi: ${Abi.current()}',
      'core: ${coreStatus.name}',
      'running: ${ref.read(isStartProvider)}',
      'guard: ${guard?.state.name ?? ref.read(coreGuardStateProvider).name}',
      if (guard != null && guard.message.isNotEmpty)
        'guard message: ${guard.message}',
      if (guard != null && guard.udp.isNotEmpty) 'guard udp: ${guard.udp}',
      'mode: ${config.mode.name}',
      'tun: ${config.tun.enable}',
      'safe mode: ${ref.read(safeModeProvider)}',
      'stop reason: ${ref.read(coreStopReasonProvider) ?? '-'}',
      'exported: ${DateTime.now().toUtc().toIso8601String()}',
    ].join('\n');
  }

  Future<bool> autoCheckUpdate() async {
    final setting = ref.read(appSettingProvider);
    if (!setting.autoCheckUpdate) return false;
    final Map<String, dynamic>? res;
    try {
      res = await request.checkForUpdate(setting.updateChannel);
    } catch (error) {
      commonPrint.log(
        'checkForUpdate failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return false;
    }
    await checkUpdateResultHandle(data: res);
    return res != null;
  }

  TextSpan _releaseSpan(BuildContext context, String tagName, String? body) {
    final version = parseReleaseChangelog(body);
    return TextSpan(
      text: '$tagName \n',
      style: AppTextStyle.title2.of(context),
      children: version == null
          ? [
              TextSpan(text: '\n', style: AppTextStyle.subheadline.of(context)),
              for (final submit in parseReleaseBody(body))
                TextSpan(
                  text: '- $submit \n',
                  style: AppTextStyle.subheadline.of(context),
                ),
            ]
          : _changelogSpans(context, version),
    );
  }

  List<TextSpan> _changelogSpans(
    BuildContext context,
    ChangelogVersion version,
  ) {
    return [
      for (final group in version.visibleGroups) ...[
        TextSpan(
          text:
              '\n${changelogGroupTitle(currentAppLocalizations, group.type)}\n',
          style: AppTextStyle.subheadline
              .of(context, emphasized: true)
              .copyWith(
                color: group.type == ChangelogType.breaking
                    ? context.colorScheme.error
                    : context.colorScheme.primary,
              ),
        ),
        for (final entry in group.entries)
          TextSpan(
            text: '• ${entry.text}\n',
            style: AppTextStyle.subheadline.of(context),
          ),
      ],
    ];
  }

  Future<void> checkUpdateResultHandle({
    Map<String, dynamic>? data,
    bool isUser = false,
  }) async {
    if (data != null) {
      final context = globalState.navigatorKey.currentContext!;
      final tag = data['tag_name'] as String;
      final asset = selfUpdateAsset;
      final res = await dialogs.showMessage(
        title: currentAppLocalizations.discoverNewVersion,
        message: _releaseSpan(context, tag, data['body'] as String?),
        confirmText: asset == null
            ? currentAppLocalizations.goDownload
            : currentAppLocalizations.update,
        cancelText: isUser ? null : currentAppLocalizations.noLongerRemind,
      );
      if (res == true) {
        if (asset == null) {
          _openReleasePage(tag);
        } else {
          unawaited(_downloadUpdate(tag, updateAssetName(tag, asset)));
        }
      } else if (!isUser && res == false) {
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(autoCheckUpdate: false));
      }
    } else if (isUser) {
      unawaited(
        dialogs.showAlert(
          title: currentAppLocalizations.checkUpdate,
          message: TextSpan(text: currentAppLocalizations.checkUpdateError),
        ),
      );
    }
  }

  void _openReleasePage(String tag) {
    unawaited(openReleasePage(tag));
  }

  /// Downloads the latest release for this build even when it is not newer.
  Future<void> testUpdateDownload() async {
    final asset = selfUpdateAsset;
    if (asset == null || ref.read(updateDownloadStateProvider) != null) {
      return;
    }
    final channel = ref.read(appSettingProvider).updateChannel;
    final release = await globalState.loadingRun(
      () => request.newestRelease(channel),
      title: currentAppLocalizations.updateDownloadTest,
      tag: LoadingTag.checkUpdate,
    );
    if (release == null) return;
    final tag = release['tag_name'] as String;
    await _downloadUpdate(tag, updateAssetName(tag, asset));
  }

  Future<void> _downloadUpdate(String tag, String name) async {
    final download = ref.read(updateDownloadStateProvider.notifier);
    if (download.value != null) return;
    final cancelToken = CancelToken();
    _updateCancelToken = cancelToken;
    download.value = UpdateDownloading(tag);
    dialogs.showBanner(currentAppLocalizations.updateDownloadStarted);
    try {
      final directory = await appPath.updateDirPath;
      await clearUpdateDownloads();
      await Directory(directory).create(recursive: true);
      var shown = 0;
      final path = await request.downloadVerifiedRelease(
        tag: tag,
        name: name,
        directory: directory,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          // Every chunk would otherwise rebuild the status on its own frame.
          final step = total > 0 ? total / 100 : 1 << 20;
          if (received - shown < step && received != total) return;
          shown = received;
          download.value = UpdateDownloading(
            tag,
            received: received,
            total: total,
          );
        },
      );
      final ready = switch (macosAppUpdate) {
        final macos? => await macos.stage(path, directory),
        null => path,
      };
      if (cancelToken.cancelError case final cancelled?) throw cancelled;
      download.value = UpdateReady(tag, ready);
      dialogs.showBanner(
        currentAppLocalizations.updateReadyTip,
        level: BannerLevel.success,
        onTap: () => unawaited(installUpdate()),
      );
    } catch (error) {
      download.value = null;
      await clearUpdateDownloads();
      if (error is DioException && CancelToken.isCancel(error)) {
        return;
      }
      if (error is ReleaseFileMissingException) {
        _openReleasePage(tag);
        dialogs.showBanner(currentAppLocalizations.updateFileMissing);
        return;
      }
      commonPrint.log(
        'Update download failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
        tag,
        userFacingErrorMessage(error, currentAppLocalizations),
      );
    } finally {
      if (identical(_updateCancelToken, cancelToken)) {
        _updateCancelToken = null;
      }
    }
  }

  void cancelUpdateDownload() {
    _updateCancelToken?.cancel();
  }

  Future<void> discardUpdate() async {
    if (ref.read(updateDownloadStateProvider) is! UpdateReady) return;
    ref.read(updateDownloadStateProvider.notifier).value = null;
    await clearUpdateDownloads();
  }

  Future<void> installUpdate() async {
    final download = ref.read(updateDownloadStateProvider);
    if (download is! UpdateReady) return;
    if (system.isAndroid) {
      ref.read(updateDownloadStateProvider.notifier).value = null;
      final status = await app?.installPackage(download.path);
      await clearUpdateDownloads();
      if (status != null && packageInstallFailed(status)) {
        await _showUpdateFailure(
          download.tag,
          currentAppLocalizations.updateInstallFailed,
        );
      }
      return;
    }
    if (macosAppUpdate case final macos?) {
      await _installMacosUpdate(macos, download);
      return;
    }
    final started = windows?.runas(
      download.path,
      windowsUpdateArguments(pid, user: Platform.environment['USERNAME'] ?? ''),
    );
    if (started == true) {
      await ref.read(systemActionProvider.notifier).exitForUpdate();
    } else if (started == false) {
      await _showUpdateFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
      );
    }
  }

  Future<void> _installMacosUpdate(
    MacosAppUpdate macos,
    UpdateReady download,
  ) async {
    try {
      final started = await macos.install(
        staged: download.path,
        tag: download.tag,
        marker: await macosInstallFailurePath,
      );
      if (!started) return;
    } catch (error) {
      commonPrint.log(
        'Update install failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
      );
      return;
    }
    await ref.read(systemActionProvider.notifier).exitForUpdate();
  }

  /// Clears what an earlier update left behind and reports a macOS install
  /// that could not finish after the app quit.
  Future<void> settleUpdateDownloads() async {
    final failure = system.isMacOS
        ? await takeMacosInstallFailure(await macosInstallFailurePath)
        : null;
    await clearUpdateDownloads();
    if (failure == null) return;
    commonPrint.log(
      'Update install failed: ${failure.reason}',
      logLevel: LogLevel.warning,
    );
    await _showUpdateFailure(
      failure.tag,
      currentAppLocalizations.updateInstallFailed,
    );
  }

  Future<void> _showUpdateFailure(String tag, String message) async {
    final res = await dialogs.showMessage(
      title: currentAppLocalizations.updateFailed,
      message: TextSpan(text: message),
      confirmText: currentAppLocalizations.goDownload,
    );
    if (res == true) {
      _openReleasePage(tag);
    }
  }
}
