// ignore_for_file: constant_identifier_names

import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:prism_ui/prism_ui.dart';

/// What the server desktop's menu-bar clock shows.
enum PanelClockMode { local, server, both }

enum GroupName { GLOBAL }

/// Why a dial failed, spelled as the Core sends it. `handshake`: the path to the
/// target opened but the exchange over it failed.
enum ConnectionFailureKind {
  timeout,
  refused,
  unreachable,
  dns,
  handshake,
  other,
}

enum GroupType {
  @JsonValue('select')
  Selector('select'),
  @JsonValue('url-test')
  URLTest('url-test'),
  @JsonValue('fallback')
  Fallback('fallback'),
  @JsonValue('load-balance')
  LoadBalance('load-balance'),
  @JsonValue('relay')
  Relay('relay');

  final String value;

  const GroupType(this.value);

  static GroupType parse(String type) {
    return switch (type.toLowerCase()) {
      'url-test' || 'urltest' => URLTest,
      'select' || 'selector' => Selector,
      'fallback' => Fallback,
      'load-balance' || 'loadbalance' => LoadBalance,
      'relay' => Relay,
      String() => throw UnimplementedError(),
    };
  }
}

enum LoadBalanceStrategy {
  @JsonValue('consistent-hashing')
  consistentHashing('consistent-hashing'),
  @JsonValue('round-robin')
  roundRobin('round-robin'),
  @JsonValue('sticky-sessions')
  stickySessions('sticky-sessions');

  final String value;

  const LoadBalanceStrategy(this.value);
}

enum IpVersion {
  dual('dual'),
  ipv4('ipv4'),
  ipv6('ipv6'),
  @JsonValue('ipv4-prefer')
  ipv4Prefer('ipv4-prefer'),
  @JsonValue('ipv6-prefer')
  ipv6Prefer('ipv6-prefer');

  final String value;

  const IpVersion(this.value);
}

extension GroupTypeExtension on GroupType {
  static List<String> get valueList =>
      GroupType.values.map((e) => e.toString().split('.').last).toList();

  bool get isComputedSelected {
    return [GroupType.URLTest, GroupType.Fallback].contains(this);
  }
}

enum DelayTestPhase { queued, running }

enum Mode { rule, global, direct }

/// Whether traffic can leave outside the TUN, as the Core's kill switch reports it.
enum GuardState { off, protected, blocked, exposed }

/// Where a run whose Core died stands.
enum RecoveryPhase { none, reconnecting, gaveUp }

enum StrictChoice { keepBlocked, allowDirect }

enum ViewMode { mobile, laptop, desktop }

enum LogLevel { debug, info, warning, error, silent }

enum RecordTone { neutral, success, warning, error }

enum RecordFacetKind {
  network,
  rule,
  app,
  proxy,
  level,
  type,
  initiator,
  cache,
  rcode,
}

extension RecordToneExt on RecordTone {
  Color? accentColor(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return switch (this) {
      RecordTone.success => colorScheme.success,
      RecordTone.warning => colorScheme.warning,
      RecordTone.error => colorScheme.error,
      RecordTone.neutral => null,
    };
  }

  Color labelColor(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return switch (this) {
      RecordTone.neutral => colorScheme.onSurfaceVariant,
      RecordTone.success => colorScheme.onSuccessContainer,
      RecordTone.warning => colorScheme.onWarningContainer,
      RecordTone.error => colorScheme.onErrorContainer,
    };
  }

  Color labelContainerColor(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return switch (this) {
      RecordTone.neutral => context.raisedSurfaceLevel.colorOf(colorScheme),
      RecordTone.success => colorScheme.successContainer,
      RecordTone.warning => colorScheme.warningContainer,
      RecordTone.error => colorScheme.errorContainer,
    };
  }
}

enum TrafficUnit { B, KB, MB, GB, TB }

enum ServerProtocol { naive, reality, hysteria }

enum NavigationItemMode { mobile, desktop, more, moreFull }

enum ProxiesSortType { none, delay, name }

enum TunStack { gvisor, system, mixed, mips }

enum AccessControlMode { acceptSelected, rejectSelected }

enum AccessSortType { none, name, time }

enum ProfileType { file, url, custom }

enum CoreEventType {
  log,
  delay,
  request,
  requestTraffic,
  dns,
  loaded,
  crash,
  geoUpdate,
  routeChanged,
  dialerLoop,
  guard,
  usage,
}

enum UsagePeriod { day, week, month, year }

enum FindProcessMode { always, strict }

enum InterfaceNameMode { clear, follow, custom }

enum RestoreOption { all, onlyProfiles, onlyServers }

enum DnsMode {
  normal,
  @JsonValue('fake-ip')
  fakeIp,
  @JsonValue('redir-host')
  redirHost,
  hosts,
}

enum DnsCacheAlgorithm { lru, arc }

enum FakeIpFilterMode { blacklist, whitelist, rule }

mixin OverrideKey on Enum {
  String get path;

  String? get parent {
    final dot = path.indexOf('.');
    return dot < 0 ? null : path.substring(0, dot);
  }

  String get field => path.substring(path.indexOf('.') + 1);
}

@JsonEnum(valueField: 'path')
enum DnsOverrideKey with OverrideKey {
  enable('enable'),
  listen('listen'),
  listenRoutingMark('listen-routing-mark'),
  useHosts('use-hosts'),
  useSystemHosts('use-system-hosts'),
  ipv6('ipv6'),
  ipv6Timeout('ipv6-timeout'),
  respectRules('respect-rules'),
  preferH3('prefer-h3'),
  cacheAlgorithm('cache-algorithm'),
  cacheMaxSize('cache-max-size'),
  enhancedMode('enhanced-mode'),
  fakeIpRange('fake-ip-range'),
  fakeIpRange6('fake-ip-range6'),
  fakeIpFilter('fake-ip-filter'),
  fakeIpFilterMode('fake-ip-filter-mode'),
  fakeIpTtl('fake-ip-ttl'),
  defaultNameserver('default-nameserver'),
  nameserverPolicy('nameserver-policy'),
  nameserver('nameserver'),
  fallback('fallback'),
  fallbackLazyQuery('fallback-lazy-query'),
  proxyServerNameserver('proxy-server-nameserver'),
  proxyServerNameserverPolicy('proxy-server-nameserver-policy'),
  directNameserver('direct-nameserver'),
  directNameserverFollowPolicy('direct-nameserver-follow-policy'),
  fallbackFilterGeoip('fallback-filter.geoip'),
  fallbackFilterGeoipCode('fallback-filter.geoip-code'),
  fallbackFilterGeosite('fallback-filter.geosite'),
  fallbackFilterIpcidr('fallback-filter.ipcidr'),
  fallbackFilterDomain('fallback-filter.domain');

  const DnsOverrideKey(this.path);

  @override
  final String path;

  static const fallbackFilterSection = 'fallback-filter';

  /// What a subscription or file profile may override: nothing that names its
  /// groups or rule sets, which change with every update.
  static const normalProfileKeys = {
    listen,
    useHosts,
    useSystemHosts,
    ipv6,
    respectRules,
    preferH3,
    cacheAlgorithm,
    enhancedMode,
    fakeIpFilter,
    fakeIpFilterMode,
    defaultNameserver,
    nameserver,
    fallback,
    proxyServerNameserver,
    directNameserver,
  };
}

@JsonEnum(valueField: 'path')
enum NtpOverrideKey with OverrideKey {
  enable('enable'),
  server('server'),
  port('port'),
  interval('interval'),
  dialerProxy('dialer-proxy'),
  writeToSystem('write-to-system');

  const NtpOverrideKey(this.path);

  @override
  final String path;
}

@JsonEnum(valueField: 'path')
enum SnifferOverrideKey with OverrideKey {
  enable('enable'),
  overrideDest('override-destination'),
  forceDnsMapping('force-dns-mapping'),
  parsePureIp('parse-pure-ip'),
  forceDomain('force-domain'),
  skipDomain('skip-domain'),
  skipSrcAddress('skip-src-address'),
  skipDstAddress('skip-dst-address'),
  sniffHttp('sniff.HTTP'),
  sniffTls('sniff.TLS'),
  sniffQuic('sniff.QUIC');

  const SnifferOverrideKey(this.path);

  @override
  final String path;

  static const sniffSection = 'sniff';
}

/// Written over the profile's `tun` section, which Android's VPN never reads,
/// so these apply on desktop only, beside the keys of `Tun.coreJson`.
@JsonEnum(valueField: 'path')
enum TunOverrideKey with OverrideKey {
  mtu('mtu'),
  congestionController('congestion-controller'),
  strictRoute('strict-route'),
  routeAddress('route-address'),
  routeExcludeAddress('route-exclude-address'),
  dnsHijack('dns-hijack'),
  udpTimeout('udp-timeout'),
  disableIcmpForwarding('disable-icmp-forwarding'),
  gso('gso'),
  includeInterface('include-interface'),
  excludeInterface('exclude-interface'),
  includeUid('include-uid'),
  excludeUid('exclude-uid'),
  excludeSrcPort('exclude-src-port'),
  excludeDstPort('exclude-dst-port');

  const TunOverrideKey(this.path);

  @override
  final String path;
}

/// Top-level profile keys, except `test-url`: the Core takes that one apart
/// as the URL of every group and provider that names none.
@JsonEnum(valueField: 'path')
enum GeneralOverrideKey with OverrideKey {
  testUrl('test-url'),
  unifiedDelay('unified-delay'),
  tcpConcurrent('tcp-concurrent'),
  ipv6('ipv6'),
  geodataLoader('geodata-loader');

  const GeneralOverrideKey(this.path);

  @override
  final String path;
}

enum ExternalControllerStatus {
  @JsonValue('')
  close(''),
  @JsonValue('127.0.0.1:9090')
  open('127.0.0.1:9090');

  final String value;

  const ExternalControllerStatus(this.value);
}

enum KeyboardModifier {
  alt([PhysicalKeyboardKey.altLeft, PhysicalKeyboardKey.altRight]),
  capsLock([PhysicalKeyboardKey.capsLock]),
  control([PhysicalKeyboardKey.controlLeft, PhysicalKeyboardKey.controlRight]),
  fn([PhysicalKeyboardKey.fn]),
  meta([PhysicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaRight]),
  shift([PhysicalKeyboardKey.shiftLeft, PhysicalKeyboardKey.shiftRight]);

  final List<PhysicalKeyboardKey> physicalKeys;

  const KeyboardModifier(this.physicalKeys);
}

enum HotAction {
  start,
  view,
  mode,
  proxy,
  tun,
  ruleMode,
  globalMode,
  directMode,
  delayTest,
  updateProfiles,
  copyEnv,
  exit,
}

enum EditorFontSize {
  standard(16),
  large(18),
  extraLarge(20);

  final double value;

  const EditorFontSize(this.value);
}

enum AuthorizeCode {
  none,
  success,
  error,
  notAdmin,
  notInApplications,
  unavailable,
}

enum TunAuthorizationState {
  none,
  authorized,
  unauthorized,
  notAdmin,
  notInApplications,
  unavailable,
}

extension TunAuthorizationStateExt on TunAuthorizationState {
  bool get canAskAgain => switch (this) {
    TunAuthorizationState.none ||
    TunAuthorizationState.authorized ||
    TunAuthorizationState.unauthorized => true,
    TunAuthorizationState.notAdmin ||
    TunAuthorizationState.notInApplications ||
    TunAuthorizationState.unavailable => false,
  };

  /// What no password can fix and the user has to change first.
  String? blocker(AppLocalizations appLocalizations) => switch (this) {
    TunAuthorizationState.notAdmin => appLocalizations.coreNeedsAdminAccount,
    TunAuthorizationState.notInApplications =>
      appLocalizations.coreNeedsApplicationsFolder,
    TunAuthorizationState.unavailable when system.hasHelperService =>
      appLocalizations.helperCorruptTip,
    _ => null,
  };
}

enum FunctionTag {
  updateConfig,
  updateGroups,
  applyProfile,
  savePreferences,
  changeProxy,
  updateDelay,
  autoLaunch,
  logs,
  requests,
  loadedProvider,
  saveSharedFile,
  suspend,
  coreErrorNotifier,
  dialerLoopNotifier,
  reloadPackages,
  networkChange,
}

enum DnsQueryInitiator { app, rule, direct, proxy, other }

enum ConnectionEndReason {
  local,
  remote,
  finished,
  timeout,
  reset,
  core,
  error,
  failed,
}

enum IpType { residential, mobile, business, hosting }

enum IpQualitySource {
  identMe('ident.me'),
  ipApiCom('ip-api.com'),
  ipQuery('ipquery.io'),
  ipLocate('iplocate.io'),
  proxyCheck('proxycheck.io'),
  ipApiIs('ipapi.is');

  const IpQualitySource(this.label);

  final String label;
}

enum IpQualitySourceStatus { noType, timeout, rateLimited, failed, ipMismatch }

enum GeodataLoader { standard, memconservative }

enum PageLabel { dashboard, profiles, usage, fingerprint, tools, logs }

enum RuleAction {
  DOMAIN('DOMAIN'),
  DOMAIN_SUFFIX('DOMAIN-SUFFIX'),
  DOMAIN_KEYWORD('DOMAIN-KEYWORD'),
  DOMAIN_REGEX('DOMAIN-REGEX'),
  DOMAIN_WILDCARD('DOMAIN-WILDCARD'),
  GEOSITE('GEOSITE'),
  IP_CIDR('IP-CIDR'),
  IP_CIDR6('IP-CIDR6'),
  IP_SUFFIX('IP-SUFFIX'),
  IP_ASN('IP-ASN'),
  GEOIP('GEOIP'),
  SRC_GEOIP('SRC-GEOIP'),
  SRC_IP_ASN('SRC-IP-ASN'),
  SRC_IP_CIDR('SRC-IP-CIDR'),
  SRC_IP_SUFFIX('SRC-IP-SUFFIX'),
  DST_PORT('DST-PORT'),
  SRC_PORT('SRC-PORT'),
  IN_PORT('IN-PORT'),
  IN_TYPE('IN-TYPE'),
  IN_USER('IN-USER'),
  IN_NAME('IN-NAME'),
  REMATCH_NAME('REMATCH-NAME'),
  PROCESS_PATH('PROCESS-PATH'),
  PROCESS_PATH_REGEX('PROCESS-PATH-REGEX'),
  PROCESS_PATH_WILDCARD('PROCESS-PATH-WILDCARD'),
  PROCESS_NAME('PROCESS-NAME'),
  PROCESS_NAME_REGEX('PROCESS-NAME-REGEX'),
  PROCESS_NAME_WILDCARD('PROCESS-NAME-WILDCARD'),
  UID('UID'),
  NETWORK('NETWORK'),
  DSCP('DSCP'),
  RULE_SET('RULE-SET'),
  AND('AND'),
  OR('OR'),
  NOT('NOT'),
  SUB_RULE('SUB-RULE'),
  MATCH('MATCH');

  final String value;

  const RuleAction(this.value);

  /// The core ships no Geo databases, so a rule of these types never matches.
  static const geoRuleActions = {
    RuleAction.GEOSITE,
    RuleAction.GEOIP,
    RuleAction.SRC_GEOIP,
    RuleAction.IP_ASN,
    RuleAction.SRC_IP_ASN,
  };

  static List<RuleAction> get addedRuleActions {
    return RuleAction.values
        .where(
          (item) =>
              ![
                RuleAction.MATCH,
                RuleAction.RULE_SET,
                RuleAction.SUB_RULE,
              ].contains(item) &&
              !geoRuleActions.contains(item),
        )
        .toList();
  }
}

extension RuleActionExt on RuleAction {
  bool get hasParams => [
    RuleAction.GEOIP,
    RuleAction.IP_ASN,
    RuleAction.IP_CIDR,
    RuleAction.IP_CIDR6,
    RuleAction.IP_SUFFIX,
    RuleAction.RULE_SET,
  ].contains(this);

  bool get nestsRules => [
    RuleAction.AND,
    RuleAction.OR,
    RuleAction.NOT,
    RuleAction.SUB_RULE,
  ].contains(this);

  bool get hasCommaPayload => [
    RuleAction.AND,
    RuleAction.OR,
    RuleAction.NOT,
    RuleAction.SUB_RULE,
    RuleAction.DOMAIN_REGEX,
    RuleAction.PROCESS_NAME_REGEX,
    RuleAction.PROCESS_PATH_REGEX,
  ].contains(this);
}

/// The options a server filled in by hand may list without a value, by the
/// names they are stored under.
enum ProxyField {
  username,
  password,
  uuid,
  psk,
  key,
  privateKey,
  publicKey,
  privateKeyPassphrase,
  preSharedKey,
  authStr,
  cipher,
  alterId,
  protocol,
  obfs,
  transport,
  up,
  down,
  network,
  flow,
  wsPath,
  wsHost,
  wsHeaders,
  wsMaxEarlyData,
  wsEarlyDataHeaderName,
  wsHttpUpgrade,
  wsHttpUpgradeFastOpen,
  httpMethod,
  httpPath,
  httpHost,
  httpHeaders,
  h2Host,
  h2Path,
  grpcServiceName,
  xhttpPath,
  xhttpHost,
  mkcpSeed,
  mkcpHeader,
  mekyaUrl,
  headers,
  tls,
  sni,
  servername,
  alpn,
  skipCertVerify,
  clientFingerprint,
  realityPublicKey,
  realityShortId,
  plugin,
  pluginMode,
  pluginHost,
  pluginPath,
  pluginUsername,
  pluginPassword,
  pluginVersion,
  pluginVersionHint,
  pluginRestlsScript,
  pluginKey,
  pluginCrypt,
  pluginTls,
  pluginMux,
  pluginSkipCertVerify,
  udpOverTcp,
  protocolParam,
  obfsParam,
  obfsPassword,
  obfsSecret,
  obfsMode,
  obfsHost,
  version,
  ports,
  hopInterval,
  congestionController,
  udpRelayMode,
  reduceRtt,
  ip,
  ipv6,
  allowedIps,
  dns,
  remoteDnsResolve,
  mtu,
  tfo,
  mptcp,
  interfaceName,
  routingMark,
  ipVersion,
}

enum RuleTarget {
  DIRECT('DIRECT'),
  REJECT('REJECT'),
  REJECT_DROP('REJECT-DROP'),
  PASS('PASS'),
  PASS_RULE('PASS-RULE'),
  COMPATIBLE('COMPATIBLE');

  final String value;

  const RuleTarget(this.value);

  static final List<String> baseTargetNames = List.unmodifiable(
    RuleTarget.values.map((item) => item.value),
  );

  static final Set<String> baseTargets = Set.unmodifiable(baseTargetNames);

  /// The core adds GLOBAL only after it parses the groups, so a rule, a dialer
  /// or a DNS server may name it while a group may not.
  static final List<String> ruleTargetNames = List.unmodifiable([
    ...baseTargetNames,
    GroupName.GLOBAL.name,
  ]);

  static final Set<String> ruleTargets = Set.unmodifiable(ruleTargetNames);
}

enum ProviderKind { proxy, rule }

enum RuleProviderBehavior { domain, ipcidr, classical }

enum RuleProviderFormat { yaml, text, mrs }

enum RestoreStrategy { compatible, override }

enum TabAnimation { slide, fade }

enum UpdateChannel { stable, pre }

/// Someone this computer can be set up to look like: where they are, and what
/// they read.
enum FingerprintPersona {
  usEast('US', 'America/New_York', 'en-US'),
  usWest('US', 'America/Los_Angeles', 'en-US'),
  usDesigner('US', 'America/Los_Angeles', 'en-US'),
  tokyo('JP', 'Asia/Tokyo', 'ja-JP'),
  seoul('KR', 'Asia/Seoul', 'ko-KR'),
  singapore('SG', 'Asia/Singapore', 'en-SG'),
  beijing('CN', 'Asia/Shanghai', 'zh-Hans-CN', isHidden: true);

  const FingerprintPersona(
    this.countryCode,
    this.timeZone,
    this.language, {
    this.isHidden = false,
  });

  final String countryCode;
  final String timeZone;
  final String language;

  /// Joins the others only once it is found.
  final bool isHidden;
}

enum LiquidGlassMode { none, standard, ultra }

enum Language { yaml, json, ini, xml, text }

enum LoadingTag {
  profiles,
  scripts,
  ruleProviders,
  iconSets,
  backup_restore,
  access,
  proxies,
  checkUpdate,
}

enum CoreStatus { connecting, connected, disconnected }

enum UpdatingScope { core, local }

/// Why the Android service gave up a start, by the code `ServiceStateMachine`
/// sends with its stopped report.
enum ServiceStartFailure {
  vpnPermission('vpn_permission'),
  service('service');

  final String code;

  const ServiceStartFailure(this.code);

  static ServiceStartFailure? fromCode(Object? code) =>
      values.where((it) => it.code == code).firstOrNull;
}
