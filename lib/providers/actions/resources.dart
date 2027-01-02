part of '../action.dart';

@Riverpod(keepAlive: true)
class ResourcesAction extends _$ResourcesAction {
  var _autoUpdating = false;

  @override
  void build() {}

  bool get _hasNoRoute => FlClashHttpOverrides.noRouteFor(ref.read) != null;

  Future<void> autoUpdate() async {
    if (_autoUpdating || _hasNoRoute) {
      return;
    }
    _autoUpdating = true;
    try {
      final providers = ref.read(clashProvidersActionProvider.notifier);
      for (final provider in await database.clashProvidersDao.query().get()) {
        if (!provider.isRemote ||
            !await _isDue(provider) ||
            (await providers.profilesReferencing(
              ProviderKind.rule,
              provider.label,
            )).isEmpty) {
          continue;
        }
        if (_hasNoRoute ||
            ref.read(coreStatusProvider) != CoreStatus.connected) {
          return;
        }
        try {
          await providers.refresh(provider);
        } catch (e) {
          commonPrint.log(
            'auto update ${provider.label}: ${compactError(e)}',
            logLevel: LogLevel.warning,
          );
        }
      }
    } finally {
      _autoUpdating = false;
    }
  }

  Future<bool> _isDue(ClashProvider provider) async =>
      (await provider.fileInfo)?.lastModified
          ?.add(defaultUpdateDuration)
          .isBeforeNow ??
      true;
}
