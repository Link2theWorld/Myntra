import 'dart:async';
import 'dart:io';

import 'package:async/async.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/file.dart';
import 'package:fl_clash/common/function.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/site_rule_plan.dart' show SitePlan;
import 'package:fl_clash/common/task.dart' show encodeYamlTask, lastMatchTarget;
import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../concord/china_geodata.dart';
import '../concord/inner_groups.dart';
import '../concord/outbound_compat.dart';
import '../concord/picked_servers.dart';
import '../concord/policy_builder.dart';
import '../concord/provider_compat.dart';
import '../concord/udp_carrier.dart';
import '../concord/udp_pair.dart';
import '../event.dart';
import '../interface.dart';
import '../method.dart';
import '../spill.dart';
import 'concord_apply_report.dart';
import 'concord_core_handler.dart';
import 'concord_diagnostics.dart';
import 'concord_guard.dart';
import 'concord_handover.dart';
import 'concord_links.dart';
import 'concord_mappers.dart';
import 'concord_network.dart';
import 'concord_run_guard.dart';
import 'concord_run_profile.dart';
import 'concord_session_rpc.dart';
import 'concord_settings.dart';
import 'concord_transport.dart';
import 'helper_client.dart';
import 'lifecycle.dart';
import 'model.dart';
import 'transport.dart';

/// Concord adds its own `GLOBAL`, which no mode here routes through.
const _hiddenGroups = {'GLOBAL', concordUdpCarrierGroup, concordBlockedGroup};

final class ConcordService extends CoreHandlerInterface {
  final DesktopCoreLifecycleController _lifecycle;
  final DesktopCoreTransport _transport;
  final ConcordRpc _rpc;
  final String? _geodataPath;
  late final StreamSubscription<DesktopCoreFailure> _crashes;
  Future<CoreLifecycleResult>? _closing;
  int? _initialized;
  late String _home;
  bool _configured = false;
  bool _running = false;
  int _mixedPort = 0;
  ConcordRunProfile? _profile;

  /// The live patch the Core took on top of [_profile].
  UpdateParams? _patch;
  late final _handover = ConcordHandover(_rpc);
  final _engineCommands = SerialTaskScheduler();
  ConcordCapabilities? _capabilities;
  ConcordTelemetryBridge? _telemetry;
  ({String? cnDomainPath, String? cnIpPath}) _geodata = (
    cnDomainPath: null,
    cnIpPath: null,
  );
  StreamSubscription<Object?>? _carrierWatch;
  StreamSubscription<Object?>? _routeWatch;
  Completer<ConcordJson>? _routeAnswer;
  ConcordJson _route = const {};
  final _carrierSync = SerialTaskScheduler();
  late final _picked = ConcordPickedServers(call);
  bool _carrierDue = false;
  String? _udpCarrier;
  String? _matchTarget;
  Map<String, ConcordJson> _nodeFacts = {};
  ConcordShortfalls _shortfalls = const ConcordShortfalls();

  /// Server lists the Core has no file of, until it has a server.
  List<String> _missingLists = const [];
  List<String> _waitingLists = const [];
  late final ConcordRunGuard? _guard;
  StreamSubscription<ConcordEngineStatus>? _guardWatch;

  /// The TUN the applied profile opens, null for a local proxy.
  String? _tunDevice;

  factory ConcordService(
    String executable, {
    String? geodataPath,
    HelperClient? helper,
  }) {
    final transport = ConcordTransport();
    late final ConcordService service;
    final lifecycle = DesktopCoreLifecycle(
      transport: transport,
      launcherResolver: ConcordLauncher(
        executable,
        transport,
        helper: helper,
        held: () => service.holdsRun,
      ),
      verifyPeerPid: Platform.isWindows,
    );
    return service = ConcordService._(
      lifecycle,
      transport,
      ConcordRpc(transport),
      geodataPath: geodataPath,
      guard: helper == null ? null : ConcordGuardClient(helper: helper),
    );
  }

  @visibleForTesting
  factory ConcordService.test(
    DesktopCoreLifecycleController lifecycle,
    DesktopCoreTransport transport, {
    ConcordGuardClient? guard,
  }) => ConcordService._(
    lifecycle,
    transport,
    ConcordRpc(transport),
    guard: guard,
  );

  ConcordService._(
    this._lifecycle,
    this._transport,
    this._rpc, {
    String? geodataPath,
    ConcordGuardClient? guard,
  }) : _geodataPath = geodataPath {
    _guard = guard == null
        ? null
        : ConcordRunGuard(guard, publish: _publishGuard);
    _crashes = _lifecycle.crashEvents.listen((failure) {
      coreEventManager.sendEvent(
        CoreEvent(
          type: CoreEventType.crash,
          data: coreSessionLostMessage(failure.cause, currentAppLocalizations),
        ),
      );
      if (_guard case final guard?) unawaited(guard.lost());
    });
  }

  int? get _generation => _transport.connection?.generation;

  String? get _profilePath => _profile?.path;

  bool get guardsTraffic => _guard != null;

  /// A run whose block stands though its engine stopped.
  bool get holdsRun => _guard?.holdsRun ?? false;

  void _publishGuard(GuardStatus status) => coreEventManager.sendEvent(
    CoreEvent(type: CoreEventType.guard, data: status.toJson()),
  );

  Stream<Object?> proxyChanges() => StreamGroup.merge([
    _rpc.watch('proxy.watch'),
    events().where((event) => event['type'] == 'stateChanged'),
  ]);

  Future<Map<String, String>?> profileSelections(String path) =>
      _engineCommands.run(() async {
        final generation = _generation;
        if (!_configured ||
            _initialized != generation ||
            _profilePath != path) {
          return null;
        }
        final general = await call('config.general');
        if (generation != _generation) return null;
        return {
          ...Map<String, String>.from(general['selections'] as Map),
          ..._picked.picks,
        }..removeWhere(
          (group, _) =>
              group == concordUdpCarrierGroup || isConcordInnerGroup(group),
        );
      });

  Future<ChangeProxyResult> selectProfileProxy(
    String path,
    ChangeProxyParams params,
  ) => _engineCommands.run(() async {
    if (!_configured || _initialized != _generation || _profilePath != path) {
      throw const CoreMethodException(
        code: 'core_unavailable',
        message: 'This Concord profile is not active',
      );
    }
    final result = await _carrierSync.run(() async {
      final result = await _picked.pick(params.groupName, params.proxyName);
      final copies = siteGroupPicks(_profile?.config ?? const {}, {
        params.groupName: params.proxyName,
      });
      for (final MapEntry(key: group, value: proxy) in copies.entries) {
        try {
          await _picked.pick(group, proxy);
        } on ConcordRpcError {
          // No copy has a nested node that leaves directly, so it stays put.
        }
      }
      return result;
    });
    await _syncUdpCarrier();
    return ChangeProxyResult.fromJson(result);
  });

  bool get running =>
      _running && _generation != null && _generation == _initialized;

  int? get readyMixedPort => running && _mixedPort > 0 ? _mixedPort : null;

  /// Whether a request sent the ordinary way goes through this run or nowhere.
  bool get tunnelsTraffic => running && (_guard?.protects ?? false);

  Future<void> _engineCommand(Future<void> Function(int generation) command) {
    final generation = _generation;
    return _engineCommands.run(() {
      _requireGeneration(generation);
      return command(generation!);
    });
  }

  ConcordCapabilities? get capabilities =>
      _generation != null && _generation == _initialized ? _capabilities : null;

  @override
  Future<CoreLifecycleResult> start() => _launch(_lifecycle.start);

  @override
  Future<CoreLifecycleResult> restart() => _launch(_lifecycle.restart);

  /// "Run as different user" opens the app for an account that the Core cannot
  /// stand in for.
  Future<CoreLifecycleResult> _launch(
    Future<CoreLifecycleResult> Function() launch,
  ) async {
    try {
      return await launch();
    } on DesktopCoreFailure catch (failure) {
      if (failure.cause is TimeoutException &&
          (await _guard?.coreMissesUser() ?? false)) {
        throw const CoreMethodException(
          code: coreUserSignedOutCode,
          message: 'The user of the Core is not signed in to Windows',
        );
      }
      rethrow;
    }
  }

  @override
  Future<CoreLifecycleResult> stop() => _lifecycle.stop();

  @override
  Future<CoreLifecycleResult> close() => _closing ??= _close();

  Future<CoreLifecycleResult> _close() async {
    try {
      return await _lifecycle.close();
    } finally {
      _handover.cancel();
      await _telemetry?.close();
      await _carrierWatch?.cancel();
      await _guardWatch?.cancel();
      _guard?.forget();
      _dropRouteWatch();
      await _rpc.close();
      await _crashes.cancel();
    }
  }

  Future<ConcordJson> call(String method, [ConcordJson params = const {}]) =>
      _rpc.call(method, params);

  @override
  Future<List<List<Map<String, dynamic>>>> decodeShareLinks(
    List<String> lines,
  ) => decodeConcordShareLinks(_rpc, lines);

  Stream<ConcordEngineStatus> engineStates() => _rpc
      .watch('engine.state')
      .map((data) => ConcordEngineStatus.fromJson(data as ConcordJson));

  Stream<ConcordJson> events() =>
      _rpc.watch('events.watch', {'state': true}).cast<ConcordJson>();

  Future<void> initialize(String home) async {
    final generation = _generation;
    final capabilities = await _rpc.negotiate();
    _requireGeneration(generation);
    await call('core.init', {'home': home});
    _requireGeneration(generation);
    _configured = false;
    _running = false;
    _initialized = generation;
    _profile = null;
    _patch = null;
    _handover.cancel();
    _home = home;
    _capabilities = capabilities;
    _udpCarrier = null;
    _tunDevice = null;
    _guard?.forget();
    await _carrierWatch?.cancel();
    _carrierWatch = null;
    await _guardWatch?.cancel();
    _guardWatch = null;
    _dropRouteWatch();
    _geodata = await stageChinaGeodata(
      homeDir: Directory(home),
      sourceDir: Directory(_geodataPath ?? appPath.concordGeodataPath),
    );
    await _openTelemetry();
  }

  /// The proxy works without it, so a stream that fails to open is only logged.
  Future<void> _openTelemetry() async {
    final previous = _telemetry;
    final telemetry = _telemetry = ConcordTelemetryBridge(_rpc);
    await previous?.close();
    try {
      await telemetry.start();
    } catch (error) {
      commonPrint.log(
        'Concord telemetry did not start: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  ConcordTelemetryBridge get _liveTelemetry {
    final telemetry = _telemetry;
    if (telemetry == null || _generation != _initialized) {
      throw const CoreMethodException(
        code: 'transport_disconnected',
        message: 'Concord is not connected',
      );
    }
    return telemetry;
  }

  @override
  Future<R> getConnectionsWith<R>(
    R Function(List<TrackerInfo>) present,
  ) async => present(_liveTelemetry.getConnections());

  Future<void> apply([String? path]) => _apply(path: path);

  /// A run goes on under a profile the Core can change to live. For any other
  /// it stops once that profile is checked and ready to apply.
  Future<void> _apply({String? path, SetupParams? setup}) =>
      _engineCommand((generation) async {
        final was = _profile;
        final wasUp = _running;
        final patch = _patch;
        final picks = _picked.picks;
        var wasRunning = wasUp;
        var live = false;
        var checked = false;
        ConcordRunProfile? next;
        try {
          if (setup?.base case final base?) {
            next = await _checkProfile(base, setup!);
            _requireGeneration(generation);
            final engine = await engineStates().first;
            _requireGeneration(generation);
            if (_running && was != null && was.hasServer && !next.hasServer) {
              throw const CoreMethodException(
                code: 'no_supported_nodes',
                message: 'This profile lists no servers',
              );
            }
            if (_running && engine.isReady && was != null) {
              if (patch == null && was.isSameAs(next)) {
                _profile = next;
                await _carrierSync.run(() async => _picked.take());
                return;
              }
              live = await _takesLive(was, next);
            }
            wasRunning = engine.phase == ConcordEnginePhase.running || holdsRun;
            await _writeConfig(next);
            _requireGeneration(generation);
          }
          checked = true;
          if (!live) {
            _leaveProfile();
            if (next != null && wasRunning) await call('engine.stop');
          }
          if (next != null) _adopt(next);
          // No lookup may mix one profile's groups with the other's servers.
          final result = await _carrierSync.run(() async {
            final result = await _applyConfig(
              path: path,
              selection: switch (next) {
                null => setup?.selectedMap,
                _ => concordSelectionOf(next.config, next.selection),
              },
              options: setup == null ? null : _options(setup.options),
            );
            if (next != null) _picked.take();
            return result;
          });
          final appliedAt = DateTime.now();
          _requireGeneration(generation);
          final general = await _acceptedGeneral();
          _requireGeneration(generation);
          if (next != null) {
            await _checkApplied(result, general, next);
            await _syncUdpCarrier();
            _followGroups();
            if (live) {
              await _handover.run(was!, next, appliedAt: appliedAt);
            } else if (wasRunning) {
              await call('engine.start');
            }
          }
          if (wasRunning) {
            await _publishRun(generation, general);
            await _guardRun();
          }
          _configured = true;
          _profile = next;
          _patch = null;
        } catch (error, stack) {
          (Object, StackTrace)? failure = (error, stack);
          if (wasUp && was != null && generation == _generation) {
            if (!checked) rethrow;
            failure = await _keepRun(failure, was, patch, picks, generation);
            if (failure == null) rethrow;
          }
          _leaveProfile();
          await _stopAfterFailure(generation, failure.$1);
          Error.throwWithStackTrace(failure.$1, failure.$2);
        }
      });

  Future<void> _writeConfig(ConcordRunProfile profile) =>
      File(p.join(_home, 'config.yaml')).writeAsStringAtomically(profile.yaml);

  Future<ConcordJson> _applyConfig({
    String? path,
    Map<String, String>? selection,
    ConcordJson? options,
  }) => call('config.apply', {
    'source': {
      'whole': {
        'path': path ?? p.join(_home, 'config.yaml'),
        'selection': ?selection,
        'options': ?options,
      },
    },
  });

  Future<ConcordJson> _acceptedGeneral() async {
    final general = await call('config.general');
    if (general['fellBack'] == true) {
      throw const CoreMethodException(
        code: 'config_rejected',
        message: 'The Core installed its refuse-all configuration',
      );
    }
    return general;
  }

  /// Has a run that met [failure] go on as it was. Answers null once it does,
  /// or else what it ends with.
  Future<(Object, StackTrace)?> _keepRun(
    (Object, StackTrace) failure,
    ConcordRunProfile was,
    UpdateParams? patch,
    Map<String, String> picks,
    int generation,
  ) async {
    if (await _wentOn(failure.$1, was)) return null;
    // This Core does not get the TUN back either.
    if (concordNeedsNewCore(failure.$1)) return failure;
    final stuck = await _goBack(was, patch, picks, generation);
    return stuck == null || concordNeedsNewCore(stuck.$1) ? stuck : failure;
  }

  /// The Core takes a config whole or not at all, and a run goes on through one
  /// it turns down. Answers false where the run was stopped for it.
  Future<bool> _wentOn(Object error, ConcordRunProfile was) async {
    if (error is! ConcordRpcError ||
        error.method != 'config.apply' && error.method != 'config.patch') {
      return false;
    }
    try {
      final status = await engineStates().first;
      if (!status.isReady) return false;
      if (error.method == 'config.apply') {
        await _writeConfig(was);
        _adopt(was);
        await _syncUdpCarrier();
      }
      _running = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Puts a run back on the profile it had, with what was picked and patched
  /// since. Answers null once it is up, or else what the Core says to it.
  Future<(Object, StackTrace)?> _goBack(
    ConcordRunProfile was,
    UpdateParams? patch,
    Map<String, String> picks,
    int generation,
  ) async {
    try {
      _leaveProfile();
      await call('engine.stop');
      _requireGeneration(generation);
      await _writeConfig(was);
      _adopt(was);
      final result = await _carrierSync.run(() async {
        final selection = await _picked.prepare(
          _home,
          was.path,
          config: was.config,
          picks: picks,
        );
        final result = await _applyConfig(
          selection: concordSelectionOf(was.config, selection),
          options: was.options,
        );
        _picked.take();
        return result;
      });
      _requireGeneration(generation);
      await _checkApplied(result, await _acceptedGeneral(), was);
      if (patch != null) await _sendPatch(patch, was);
      await _syncUdpCarrier();
      _followGroups();
      await call('engine.start');
      await _publishRun(generation, await call('config.general'));
      await _guardRun();
      _configured = true;
      _profile = was;
      _patch = patch;
      return null;
    } catch (error, stack) {
      commonPrint.log(
        'The Core could not go back: ${compactError(error)}',
        logLevel: LogLevel.error,
      );
      return (error, stack);
    }
  }

  void _leaveProfile() {
    _handover.cancel();
    _running = false;
    _configured = false;
    _profile = null;
    _patch = null;
    _nodeFacts = {};
    _shortfalls = const ConcordShortfalls();
    _missingLists = const [];
    _waitingLists = const [];
  }

  void _adopt(ConcordRunProfile profile) {
    final nodes = (profile.config['proxies'] as List? ?? const [])
        .whereType<Map>();
    _tunDevice = profile.tunDevice;
    _missingLists = profile.missingLists;
    _waitingLists = const [];
    _matchTarget = lastMatchTarget(
      (profile.config['rules'] as List).cast<String>(),
    );
    _nodeFacts = {
      for (final node in nodes)
        if (node['name'] case final String name) name: concordNodeFacts(node),
    };
    _guard?.nodePorts = {
      for (final node in nodes) ?int.tryParse('${node['port']}'),
    };
  }

  /// The Core says what it left out only once a profile is applied, so one that
  /// could send that out directly waits for a stop.
  Future<bool> _takesLive(ConcordRunProfile was, ConcordRunProfile next) async {
    if (!was.hasSameTun(next)) return false;
    if (next.endsAtServers) return true;
    try {
      final checked = await call('validate.proxies', {
        'proxies': [...next.nodes],
      });
      return (checked['issues'] as List).isEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _checkApplied(
    ConcordJson result,
    ConcordJson general,
    ConcordRunProfile profile,
  ) async {
    final report = ConcordApplyReport.read(result, profile.config)
      ..requireServer(profile.config);
    if (report.thinnedGroups.isNotEmpty) {
      report.requireNoDirect(
        await call('proxy.groups'),
        Map.from(general['selections'] as Map? ?? const {}),
        guarded: _tunDevice != null,
      );
    }
    for (final note in report.notes) {
      commonPrint.log('Core: $note');
    }
    _shortfalls = report.shortfalls;
  }

  ConcordShortfalls get shortfalls => _configured
      ? _shortfalls.waitingFor(_waitingLists)
      : const ConcordShortfalls();

  /// Where the applied profile sends what no earlier rule took.
  String? get matchTarget => _configured ? _matchTarget : null;

  /// The node carrying UDP for the server picked on Home, null where UDP is
  /// refused.
  String? get udpCarrier => _udpCarrier;

  void _followGroups() {
    _carrierWatch ??= proxyChanges().listen((_) {
      if (_carrierDue) return;
      _carrierDue = true;
      unawaited(_syncUdpCarrier());
    }, onError: (_) {});
  }

  /// A server that came takes over from the direct way the first list had.
  Future<void> _syncFirstLists() async {
    if (_missingLists.isEmpty) return;
    final hasServer = await syncConcordFirstLists(call);
    _waitingLists = hasServer || _tunDevice == null ? const [] : _missingLists;
    if (hasServer) _missingLists = const [];
  }

  Future<void> _syncUdpCarrier() => _carrierSync.run(() async {
    _carrierDue = false;
    try {
      await _syncFirstLists();
    } catch (error) {
      commonPrint.log(
        'Concord first lists: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    try {
      await _picked.settle();
    } catch (error) {
      commonPrint.log(
        'Concord picked servers: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    try {
      _udpCarrier = await syncConcordUdpCarrier(
        call,
        group: concordLockdownGroup,
      );
    } catch (error) {
      _udpCarrier = null;
      commonPrint.log(
        'Concord UDP carrier: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  });

  /// Provider nodes are not in the applied profile; Concord is asked once each.
  Future<void> _learnNodeFacts(
    ConcordJson node,
    Map<String, ConcordJson> facts,
  ) async {
    final name = node['name'] as String;
    if (facts.containsKey(name) ||
        concordReservedProxyNames.contains(name) ||
        isConcordServerlessType('${node['type'] ?? ''}')) {
      return;
    }
    try {
      final result = await call('proxy.definition', {'name': name});
      facts[name] = switch (result['proxy']) {
        final Map definition => concordNodeFacts(definition),
        _ => const {},
      };
    } on ConcordRpcError catch (error) {
      if (error.code == 'not_found') facts[name] = const {};
    }
  }

  /// The first stamp is the answer; each later one is an event.
  Future<ConcordJson> _watchRoute(bool watch) async {
    _dropRouteWatch();
    if (!watch) return _route;
    final first = _routeAnswer = Completer<ConcordJson>();
    _routeWatch = _rpc
        .watch('route.watch')
        .listen(
          (data) {
            _route = concordRouteSnapshot(data as ConcordJson);
            if (!first.isCompleted) return first.complete(_route);
            coreEventManager.sendEvent(
              CoreEvent(type: CoreEventType.routeChanged, data: _route),
            );
          },
          onError: (Object error) {
            if (!first.isCompleted) first.completeError(error);
          },
          onDone: () {
            if (first.isCompleted) return;
            first.completeError(StateError('route.watch ended'));
          },
        );
    return first.future;
  }

  /// A cancelled stream says nothing more to whoever awaits its first stamp.
  void _dropRouteWatch() {
    unawaited(_routeWatch?.cancel());
    _routeWatch = null;
    if (_routeAnswer case final answer? when !answer.isCompleted) {
      answer.completeError(
        const CoreMethodException(
          code: 'transport_disconnected',
          message: 'The route watch was given up',
        ),
      );
    }
    _routeAnswer = null;
  }

  /// A stopped run has no route to ask by, and asking without one would show a
  /// stranger this machine's own address.
  bool get _canProbe => _running;

  /// The block goes up once the TUN is there for it to let out.
  Future<void> _guardRun() async {
    final guard = _guard;
    if (guard == null) return;
    final device = _tunDevice;
    if (device == null) {
      if (guard.holdsRun) await guard.open();
      return;
    }
    await guard.engage(device);
    _guardWatch ??= engineStates().listen((_) {
      if (guard.engaged) unawaited(guard.status(cached: false));
    }, onError: (_) {});
  }

  Future<String> _newTunDevice() async {
    if (!Platform.isMacOS) return _guard!.freeTunName();
    final interfaces = await NetworkInterface.list(includeLinkLocal: true);
    return freeUtunName(interfaces.map((interface) => interface.name));
  }

  /// Whether the Core would take [params], told by an error. What runs and the
  /// config it runs by are left as they are.
  Future<void> checkSetup(SetupParams params) => _engineCommand((_) async {
    await _checkProfile(params.base!, params);
  });

  Future<ConcordRunProfile> _checkProfile(
    SetupBase base,
    SetupParams setup,
  ) async {
    var yaml = await _buildProfile(base);
    final built = loadPlainYaml(yaml) as Map<String, dynamic>;
    final picks = await _picked.prepare(
      _home,
      base.path,
      config: built,
      picks: setup.selectedMap,
    );
    picks.addAll(siteGroupPicks(built, picks));
    var config = built;
    String? device;
    if (guardsTraffic && hasConcordTun(config)) {
      device = (_running ? _tunDevice : null) ?? await _newTunDevice();
      config = lockConcordNetwork(
        config,
        device: device,
        strictRoute: concordUsesStrictRoute(
          isWindows: Platform.isWindows,
          isLinux: Platform.isLinux,
        ),
        directSites: _sitesOf(base).directSites,
      );
    }
    // What a locked run drops, such as a mesh, dials through no group.
    config = holdMissingPicks(config, picks);
    if (!identical(config, built)) yaml = await encodeYamlTask(config);
    final stage = await Directory(_home).createTemp('profile-apply-');
    try {
      final staged = await File(
        p.join(stage.path, 'config.yaml'),
      ).writeAsString(yaml);
      if (await validate(staged.path) case final issue?) {
        throw CoreMethodException(code: 'invalid_profile', message: issue);
      }
      return ConcordRunProfile(
        path: base.path,
        config: config,
        yaml: yaml,
        tunDevice: device,
        selection: picks,
        options: _options(setup.options),
        missingLists: _missingListsOf(config),
      );
    } finally {
      await stage.delete(recursive: true);
    }
  }

  Future<void> startEngine() => _engineCommand((generation) async {
    if (!_configured || generation != _initialized) {
      throw const CoreMethodException(
        code: 'config_not_applied',
        message: 'Apply a valid Concord configuration before starting',
      );
    }
    try {
      await call('engine.start');
      _requireGeneration(generation);
      await _publishRun(generation, await call('config.general'));
      await _guardRun();
    } catch (error) {
      await _stopAfterFailure(generation, error);
      rethrow;
    }
  });

  Future<void> _publishRun(int generation, ConcordJson general) async {
    _requireGeneration(generation);
    final status = await engineStates()
        .timeout(concordTimeout)
        .firstWhere(
          (status) =>
              status.phase == ConcordEnginePhase.running ||
              status.phase == ConcordEnginePhase.failed ||
              status.faults.isNotEmpty,
        );
    _requireGeneration(generation);
    _requireReady(status);
    if (general['fellBack'] == true) {
      throw const CoreMethodException(
        code: 'config_rejected',
        message: 'The Core installed its refuse-all configuration',
      );
    }
    _mixedPort = general['mixedPort'] as int;
    _running = true;
  }

  /// What another Core goes on with is blocked until it does, even where
  /// nothing was yet.
  Future<void> _stopAfterFailure(int? generation, [Object? error]) async {
    if (generation == null || generation != _generation) return;
    _running = false;
    try {
      await call('engine.stop');
    } catch (_) {
      if (generation == _generation) await stop();
    }
    await (concordNeedsNewCore(error) ? _guard?.block() : _guard?.hold());
  }

  /// Ends a run that lost its profile. A guarded one keeps its block, as only
  /// the user's own stop opens it.
  Future<void> failRun() =>
      _engineCommand((generation) => _stopAfterFailure(generation));

  Future<void> setSshPorts(List<int> ports) async {
    if (guardsTraffic) await _guard!.setSshPorts(ports);
  }

  /// The Helper outlives the Core, so a stop opens the block with or without it.
  @override
  Future<void> stopListener() => _engineCommands.run(() async {
    final generation = _generation;
    _running = false;
    try {
      if (generation != null && generation == _initialized) {
        await call('engine.stop');
      }
    } catch (_) {
      // A run that went with its Core has stopped.
      if (generation != _generation) return;
      await stop();
      rethrow;
    } finally {
      await _guard?.open();
    }
  });

  void _requireGeneration(int? generation) {
    if (generation == null || generation != _generation) {
      throw const CoreMethodException(
        code: 'transport_disconnected',
        message: 'Concord session changed',
      );
    }
  }

  void _requireReady(ConcordEngineStatus status) {
    if (!status.isReady) {
      throw CoreMethodException(
        code: coreServiceFaultCode,
        message: [
          'The Core did not start every service',
          for (final fault in status.faults)
            '${fault.service} ${fault.address ?? ''}: ${fault.message}',
        ].join('\n'),
        details: status,
      );
    }
  }

  Future<String?> validate(String path) async {
    final result = await call('config.validate', {
      'profile': {'path': path},
    });
    final issues = (result['issues'] as List).cast<ConcordJson>();
    return issues.isEmpty
        ? null
        : issues.map((issue) => issue['message'] as String).join('\n');
  }

  SitePlan _sitesOf(SetupBase base) => switch (base.sites) {
    final sites? => SitePlan.fromJson(sites),
    null => const SitePlan(),
  };

  Future<String> _buildProfile(SetupBase base) async {
    final sites = _sitesOf(base);
    if (base.generated == true) {
      final stage = await Directory(_home).createTemp('profile-build-');
      try {
        final source = await File(
          p.join(stage.path, 'profile.yaml'),
        ).writeAsString(base.overlay);
        await call('profile.inspect', {
          'profile': {'path': source.path},
        });
        final config = loadPlainYaml(base.overlay) as Map<String, dynamic>;
        config.remove('rules');
        return await _buildSavedProfile(source.path, config, sites);
      } finally {
        await stage.delete(recursive: true);
      }
    }
    return _buildSavedProfile(
      base.path,
      loadPlainYaml(base.overlay) as Map<String, dynamic>? ?? {},
      sites,
    );
  }

  Future<ConcordJson> _previewProfile(Object source, {bool document = false}) =>
      call('profile.preview', {
        'compose': {'source': source},
        if (document) 'document': true,
      });

  Future<Map<String, dynamic>> _readProfile(Object source) async {
    final preview = await _previewProfile(source, document: true);
    return loadPlainYaml(preview['document']! as String)
        as Map<String, dynamic>;
  }

  Future<String> _buildSavedProfile(
    String path,
    Map<String, dynamic> overlay,
    SitePlan sites,
  ) async {
    final config = mergeConcordOverlay(
      await _readProfile({'path': path}),
      overlay,
    );
    final rules = (config['rules'] as List? ?? const []).cast<String>();
    final guarded = guardsTraffic && hasConcordTun(config);
    final routed = routeConcordProfile(
      {
        ...config,
        'rules': [...rules, if (lastMatchTarget(rules) == null) 'MATCH,REJECT'],
      },
      guarded: guarded,
      sites: sites,
      lanRules: guarded
          ? buildLockdownLanRules(lanAllowList: _guard!.lan)
          : const [],
      geodata: _geodata,
    );
    final settled = settleConcordFiles(routed, home: _home);
    final missing = guarded ? const <String>[] : _missingListsOf(settled);
    return encodeYamlTask(
      missing.isEmpty || await _hasUsableServer(settled)
          ? settled
          : settleConcordFirstLists(settled, missing),
    );
  }

  List<String> _missingListsOf(Map<String, dynamic> config) =>
      missingConcordLists(
        config,
        home: _home,
        isDownloaded: (path) => File(path).existsSync(),
      );

  Future<bool> _hasUsableServer(Map<String, dynamic> config) async {
    final servers = [
      for (final proxy in (config['proxies'] as List? ?? const []))
        if (proxy is Map && !isConcordServerlessType('${proxy['type'] ?? ''}'))
          proxy,
    ];
    if (servers.isEmpty) return false;
    final checked = await call('validate.proxies', {'proxies': servers});
    final refused = {
      for (final issue in checked['issues'] as List) (issue as Map)['index'],
    };
    return refused.length < servers.length;
  }

  @override
  Future<void> setupConfig(SetupParams params) => _apply(setup: params);

  Future<void> _sendPatch(UpdateParams params, ConcordRunProfile? profile) {
    final settings = params.concordSettings(
      savedProfile: profile != null,
      patch: true,
    );
    // The Core would put it in place of the listeners' own logins, so for them
    // it comes with the next profile.
    if (profile?.hasListeners ?? false) settings.remove('authentication');
    return call('config.patch', {
      ...settings,
      'options': _options(params.options),
    });
  }

  @override
  Future<void> updateConfig(UpdateParams params) =>
      _engineCommand((generation) async {
        final was = _profile;
        final patch = _patch;
        final picks = _picked.picks;
        final wasRunning = _running;
        _running = false;
        try {
          await _sendPatch(params, was);
          _requireGeneration(generation);
          final status = await engineStates().first;
          _requireGeneration(generation);
          if (status.faults.isNotEmpty ||
              status.phase == ConcordEnginePhase.failed) {
            _requireReady(status);
          }
          if (wasRunning) {
            await _publishRun(generation, await call('config.general'));
          }
          _patch = params;
        } catch (error, stack) {
          (Object, StackTrace)? failure = (error, stack);
          if (wasRunning && was != null && generation == _generation) {
            failure = await _keepRun(failure, was, patch, picks, generation);
            if (failure == null) rethrow;
          }
          if (generation == _generation) _configured = false;
          await _stopAfterFailure(generation, failure.$1);
          Error.throwWithStackTrace(failure.$1, failure.$2);
        }
      });

  /// A run without the TUN is exposed: only the local port takes its traffic.
  Future<GuardStatus> _guardStatus() async {
    final guard = _guard;
    if (guard == null) return GuardStatus(udp: _udpCarrier ?? '');
    final status = await guard.status();
    if (status.state == GuardState.off && !running) {
      return status;
    }
    return status.copyWith(
      state: status.state == GuardState.off ? GuardState.exposed : status.state,
      udp: _udpCarrier ?? '',
    );
  }

  ConcordJson _options(CoreOptions options) => {
    'testUrl': options.testUrl,
    'skipCertVerify': false,
    'delayTestTimeout': options.delayTestTimeout,
    // The core still names this option.
    'mitmCapture': false,
  };

  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
    CoreResultModel? model,
  }) async {
    switch (method) {
      case CoreMethod.coreInit:
        await initialize(
          InitParams.fromJson(arguments! as ConcordJson).homeDir,
        );
        return null;
      case CoreMethod.coreInitialized:
        return _generation != null && _generation == _initialized;
      case CoreMethod.configSetup:
        await setupConfig(SetupParams.fromJson(arguments! as ConcordJson));
        return null;
      case CoreMethod.configUpdate:
        await updateConfig(UpdateParams.fromJson(arguments! as ConcordJson));
        return null;
      case CoreMethod.configValidate:
        return validate((arguments! as ConcordJson)['path'] as String);
      case CoreMethod.proxyConvert:
        return convertConcordSubscription(
          _rpc,
          (arguments! as ConcordJson)['path'] as String,
        );
      case CoreMethod.proxyValidate:
        return (await call(
          'validate.proxies',
          arguments! as ConcordJson,
        ))['issues'];
      case CoreMethod.proxyDefinition:
        try {
          return (await call(
            'proxy.definition',
            arguments! as ConcordJson,
          ))['proxy'];
        } on ConcordRpcError catch (error) {
          if (error.code == 'not_found') return null;
          rethrow;
        }
      case CoreMethod.ruleSetCompile:
        return call('ruleSet.compile', arguments! as ConcordJson);
      case CoreMethod.providerList:
        if (!_configured) return const [];
        return [
          for (final provider in concordProviderListToExternal(
            await call('provider.list'),
          ))
            concordProviderToCoreJson(provider),
        ];
      case CoreMethod.providerGet:
        try {
          return concordProviderToCoreJson(
            concordProviderInfoToExternal(
              await call('provider.get', arguments! as ConcordJson),
            ),
          );
        } on ConcordRpcError catch (error) {
          if (error.code == 'not_found') return null;
          rethrow;
        }
      case CoreMethod.providerUpdate:
        await call('provider.update', arguments! as ConcordJson);
        return null;
      case CoreMethod.providerSideLoad:
        await call('provider.sideLoad', arguments! as ConcordJson);
        return null;
      case CoreMethod.configDecrypt:
        final params = arguments! as ConcordJson;
        return (await call('config.decrypt', {
          'profile': {'path': params['path']},
          'key': params['age-secret-key'],
        }))['text'];
      case CoreMethod.configRead:
        return _readProfile(arguments!);
      case CoreMethod.profileBase:
        final inspected = await call('profile.inspect', {'profile': arguments});
        return {
          ...inspected,
          'match-rules': inspected['matchRules'],
          'proxy-groups': inspected['proxyGroups'],
        };
      case CoreMethod.profileOutbounds:
        return profileOutboundsOf(await _readProfile(arguments!));
      case CoreMethod.profileBuild:
        return _buildProfile(SetupBase.fromJson(arguments! as ConcordJson));
      case CoreMethod.profileClearEffect:
        await call('profile.clearEffect', {
          'profileId': (arguments! as ConcordJson)['profile-id'],
        });
        return null;
      case CoreMethod.proxyList:
        if (!_configured || _initialized != _generation) {
          return {'all': <String>[], 'proxies': <String, dynamic>{}};
        }
        final snapshot = await call('proxy.groups');
        final nodes = (snapshot['nodes'] as List).cast<ConcordJson>();
        final facts = _nodeFacts;
        bool isHidden(Object? name) =>
            _hiddenGroups.contains(name) || isConcordInnerGroup(name);
        for (final node in nodes) {
          await _learnNodeFacts(node, facts);
        }
        return {
          'all': [
            for (final name in snapshot['order'] as List)
              if (!isHidden(name)) name,
          ],
          'proxies': <String, dynamic>{
            for (final node in nodes)
              node['name'] as String: {
                ...node,
                'provider-name': node['provider'],
                ...?facts[node['name']],
              },
            for (final group
                in (snapshot['groups'] as List).cast<ConcordJson>())
              if (!isHidden(group['name']))
                group['name'] as String: {
                  ...group,
                  if (_picked.refusesIn(group)) 'now': concordBlockedGroup,
                  'type': group['type'] == 'Smart' ? 'URLTest' : group['type'],
                },
          },
        };
      case CoreMethod.listenerStart:
        await startEngine();
        return null;
      case CoreMethod.proxyTestDelay:
        final params = TestDelayParams.fromJson(arguments! as ConcordJson);
        return _rpc.call('delay.test', {
          'proxy': params.proxyName,
          if (params.testUrl.isNotEmpty) 'url': params.testUrl,
          if (params.timeout > 0) 'timeout': params.timeout,
        }, timeout ?? concordTimeout);
      case CoreMethod.listenerStop:
        await stopListener();
        return null;
      case CoreMethod.coreGuard:
        return (await _guardStatus()).toJson();
      case CoreMethod.coreGuardPause when guardsTraffic:
        await _guard!.setPaused(arguments! as bool);
        return null;
      case CoreMethod.coreGuardStrict when guardsTraffic:
        await _guard!.setStrict(arguments! as bool);
        return null;
      case CoreMethod.coreGuardAllowDirect when guardsTraffic:
        await _guard!.allowDirect();
        return null;
      case CoreMethod.coreLanAllowList when guardsTraffic:
        await _guard!.setLan((arguments! as List).cast<String>());
        return null;
      case CoreMethod.routeWatch:
        final watch = (arguments! as Map)['watch'] as bool;
        return _watchRoute(watch);
      case CoreMethod.routeCheck:
        final params = CheckRoutesParams.fromJson(arguments! as ConcordJson);
        return {..._route, 'held': List.filled(params.routes.length, false)};
      case CoreMethod.probeOutboundIp:
        final params = OutboundIpParams.fromJson(arguments! as ConcordJson);
        if (!_canProbe) return {..._route, 'error': 'failed'};
        final answer = await _rpc.call('probe.outboundIp', {
          'proxy': params.proxyName,
          'urls': params.urls,
          'timeout': params.timeout,
        }, timeout ?? concordTimeout);
        return concordProbeAnswer(answer);
      case CoreMethod.networkChanged:
        await call('network.update');
        return null;
      case _ when concordTelemetryMethods.contains(method):
        final result = await _liveTelemetry.invokeMethod(method, arguments);
        return model == null ? result : model(result);
      default:
        throw CoreMethodException(
          code: 'unsupported',
          message: '${method.wireName} is not available on the Concord backend',
        );
    }
  }
}

/// What Concord 0.1.0's `profile.build` made: the overlay, with the profile's
/// outbounds and sub-rules, and the overlay's rules ahead of the profile's.
Map<String, dynamic> mergeConcordOverlay(
  Map<String, dynamic> profile,
  Map<String, dynamic> overlay,
) {
  final merged = {...overlay}..remove('rules');
  for (final key in const ['proxies', 'proxy-groups', 'sub-rules']) {
    if (profile.containsKey(key)) merged[key] = profile[key];
  }
  final added = overlay['rules'] as List? ?? const [];
  final own = profile['rules'] as List?;
  if (own != null || overlay.containsKey('rules')) {
    merged['rules'] = [...added, ...?own];
  }
  return merged;
}
