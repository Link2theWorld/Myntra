import 'package:fl_clash/core/lib.dart';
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
  GuardState guard = GuardState.off;
  bool running = false;

  @override
  Future<GuardStatus> getGuardStatus() async => GuardStatus(state: guard);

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
