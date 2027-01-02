import 'package:fl_clash/core/lib.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/spill.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/service.dart';

class _NoService implements Service {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The Core of a phone, whose VPN service holds the tunnel.
class FakePhoneCore extends CoreLib {
  FakePhoneCore([Service? service]) : super.scoped(service ?? _NoService());

  final compiled = <({String name, String url})>[];
  final watches = <bool>[];
  final listens = <bool>[];
  final configs = <SetupParams>[];
  CoreMethodException? refusal;
  GuardState guard = GuardState.off;
  bool running = false;

  @override
  Future<GuardStatus> getGuardStatus() async => GuardStatus(state: guard);

  /// Nothing waits for an answer that never comes.
  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
    CoreResultModel? model,
  }) async => method == CoreMethod.providerList
      ? const <Object?>[]
      : throw CoreMethodException(
          code: 'core_unavailable',
          message: method.wireName,
        );

  @override
  Future<void> startListener() async => listens.add(true);

  @override
  Future<void> stopListener() async => listens.add(false);

  @override
  Future<void> setupConfig(SetupParams params) async {
    configs.add(params);
    if (refusal case final refusal?) throw refusal;
  }

  @override
  Future<String?> validateConfig(String path) async => null;

  @override
  Future<RuleSetInfo> compileRuleSet(String name, {String url = ''}) async {
    compiled.add((name: name, url: url));
    return (
      behavior: RuleProviderBehavior.classical,
      format: RuleProviderFormat.text,
    );
  }

  @override
  Future<RouteSnapshot> watchRoute(bool watch) async {
    watches.add(watch);
    return RouteSnapshot(coreEpoch: 1, routeVersion: 1, running: running);
  }
}
