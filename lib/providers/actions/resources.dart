part of '../action.dart';

@Riverpod(keepAlive: true)
class ResourcesAction extends _$ResourcesAction {
  var _autoUpdating = false;

  @override
  void build() {}

  Future<void> autoUpdate() async {
    if (_autoUpdating) {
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
        if (ref.read(coreStatusProvider) != CoreStatus.connected ||
            FlClashHttpOverrides.noRouteFor(ref.read) != null) {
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
