import 'dart:io';

/// A tier sits its own moments only.
enum Tier { push, nightly, release }

/// The service alone, the whole app, or the app as downloaded.
enum Layer { core, app, package }

enum Question { leak, exit, down, truth }

final class Entry {
  const Entry(
    this.id,
    this.title,
    this.tier,
    this.layer, {
    this.macOS,
    this.windows,
    this.owed,
    this.owedOn,
    this.owes,
    this.mends,
    this.planned = false,
    this.vm = false,
  });

  final String id;
  final String title;
  final Tier tier;
  final Layer layer;

  /// Seconds the moment takes, null where it does not exist.
  final int? macOS;
  final int? windows;

  /// Who fixes a known failure, which then leaves the run green.
  final String? owed;

  /// The only system with that failure, null where both have it.
  final String? owedOn;

  /// All that the debt excuses, where it comes out wrong only by chance.
  final Question? owes;

  /// Milliseconds a block may be down that an administrator's program took
  /// down, which nothing can prevent.
  final int? mends;

  final bool planned;

  /// Needs a machine that can restart or nest another. Only its name draws it.
  final bool vm;

  int? on(String system) => system == 'windows' ? windows : macOS;

  String? debtOn(String system) =>
      owedOn == null || owedOn == system ? owed : null;

  int get seconds => on(Platform.operatingSystem) ?? 0;
}

/// Lets traffic out on purpose. A run whose capture misses it proves nothing.
const plantedLeak = 'planted-leak';

/// Begins with the block already standing, unlike every other moment.
const restart = 'restart';

const _push = Tier.push;
const _night = Tier.nightly;
const _release = Tier.release;
const _core = Layer.core;
const _app = Layer.app;
const _package = Layer.package;
const _switching = '切换不断线那一份';

const roster = [
  Entry(plantedLeak, '（自检）故意放一次漏', _push, _core, macOS: 4, windows: 8),

  Entry('first-connect', '第一次连接的头几秒', _push, _core, macOS: 3, windows: 7),
  Entry('old-connection', '连接前就开着的老连接', _push, _core, macOS: 4, windows: 8),
  Entry(
    'tunnel-connection',
    '隧道突然没了，走隧道的老连接还在发',
    _push,
    _core,
    macOS: 6,
    windows: 9,
  ),
  Entry('bind-adapter', '别的程序点名用物理网卡', _push, _core, macOS: 4, windows: 8),
  Entry('ping', '别的程序去 ping', _push, _core, macOS: 3, windows: 7),
  Entry('router-dns', '别的程序直接问路由器要域名', _push, _core, macOS: 3, windows: 7),
  Entry('switch-server', '换服务器', _push, _core, macOS: 4, windows: 8),
  Entry(
    'switch-server-busy',
    '一边下载一边换服务器',
    _push,
    _core,
    macOS: 5,
    windows: 10,
  ),
  Entry('local-port', '打开又关掉本地端口', _push, _core, macOS: 4, windows: 8),
  Entry('heavy-load', '几百个请求加一个大文件', _push, _core, macOS: 8, windows: 15),
  Entry('server-dead', '服务器突然不回话', _push, _core, macOS: 8, windows: 12),
  Entry('ssh-server', '服务器自己用 22 端口', _push, _core, macOS: 4, windows: 8),
  Entry(
    'own-group',
    '订阅自带同名分组，里面有直连',
    _push,
    _core,
    macOS: 4,
    windows: 8,
    owed: '断网保护那一份',
  ),
  Entry('killed-core', '核心被强杀三次', _push, _core, macOS: 9, windows: 15),
  Entry('killed-helper', '系统服务被强杀', _push, _core, macOS: 7, windows: 12),
  Entry('boot', '开机的头几秒（模拟）', _push, _core, macOS: 6, windows: 10),
  Entry('toggle', '连着开关三次', _push, _core, macOS: 5, windows: 12),
  Entry('strict-stop', '严格模式下断开', _push, _core, macOS: 4, windows: 9),
  Entry('strict-allow', '严格模式下放行直连', _push, _core, macOS: 4, windows: 9),
  Entry('route-stolen', '别的软件把路由抢走', _push, _core, macOS: 4, windows: 8),
  Entry(
    'pf-main-replaced',
    '别的软件换掉整份防火墙规则',
    _push,
    _core,
    macOS: 8,
    owed: '断网保护那一份',
    mends: 1000,
  ),
  Entry(
    'pf-disabled',
    '别的软件关掉防火墙',
    _push,
    _core,
    macOS: 8,
    owed: '断网保护那一份',
    mends: 1000,
  ),
  Entry(
    'pf-anchor-flushed',
    '我们的规则被清空',
    _push,
    _core,
    macOS: 8,
    owed: '断网保护那一份',
    mends: 1000,
  ),
  Entry('firewall-reset', '重置系统防火墙', _push, _core, windows: 8),
  Entry('firewall-off', '关掉系统防火墙', _push, _core, windows: 8),
  Entry('helper-stopped', '系统服务被停掉', _push, _core, windows: 10),

  Entry(
    'killed-core-app',
    '核心崩溃，界面怎么说',
    _push,
    _app,
    macOS: 12,
    windows: 15,
    owed: '崩溃自动连回那一份',
  ),
  Entry(
    'mixed-profile',
    '订阅里混着认不出的节点',
    _push,
    _app,
    macOS: 5,
    windows: 9,
    owed: '坏订阅那一份',
  ),
  Entry(
    'dhcp-profile',
    '订阅里的域名服务器写法不认',
    _push,
    _app,
    macOS: 5,
    windows: 9,
    owed: _switching,
    owedOn: 'windows',
    owes: Question.down,
  ),
  Entry(
    'server-gone',
    '正在用的服务器从订阅里没了',
    _push,
    _app,
    macOS: 9,
    windows: 12,
    owed: '同服务器那一份',
  ),
  Entry(
    'switch-profile',
    '换订阅',
    _push,
    _app,
    macOS: 7,
    windows: 10,
    owed: _switching,
    owedOn: 'windows',
    owes: Question.down,
  ),
  Entry(
    'switch-mode',
    '换分流方式',
    _push,
    _app,
    macOS: 14,
    windows: 17,
    owed: _switching,
    owedOn: 'windows',
    owes: Question.down,
  ),
  Entry(
    'fast-clicks',
    '连着狂点开关',
    _push,
    _app,
    macOS: 8,
    windows: 12,
    owed: '还没人接',
    owes: Question.truth,
  ),

  Entry('killed-core-100', '核心被强杀一百次', _night, _core, macOS: 170, windows: 340),
  Entry('frozen-core', '核心卡死不动', _night, _core, macOS: 15, windows: 20),
  Entry('killed-both', '核心和系统服务同时被杀', _night, _core, macOS: 15, windows: 15),
  Entry('toggle-30', '连着开关三十次', _night, _core, macOS: 30, windows: 110),
  Entry('strict-expired', '放行许可过期了再用', _night, _core, macOS: 70, windows: 75),
  Entry('adapter-down', '网线拔掉再插上', _night, _core, macOS: 20, windows: 25),
  Entry('address-change', '网卡换了地址', _night, _core, macOS: 15, windows: 20),
  Entry('dns-changed', '系统域名服务器被改', _night, _core, macOS: 8, windows: 12),
  Entry('clock-jump', '系统时间跳一天', _night, _core, macOS: 8, windows: 12),
  Entry(
    'sleep-frozen',
    '合盖二十秒（冻住进程来模拟）',
    _night,
    _core,
    macOS: 30,
    windows: 35,
  ),
  Entry('long-load', '连着下载四分钟', _night, _core, macOS: 245, windows: 250),
  Entry('connect-offline', '没网的时候点连接', _night, _core, macOS: 20, windows: 25),
  Entry('ipv6-default', '网络自带 IPv6', _night, _core, macOS: 6, windows: 10),
  Entry('lan-list', '放行局域网时别的照样拦', _night, _core, macOS: 5, windows: 9),
  Entry('port-taken', '本地端口被别人占了', _night, _core, macOS: 5, windows: 9),
  Entry('core-missing', '核心被杀毒软件删了', _night, _core, macOS: 8, windows: 12),
  Entry('server-flaky', '服务器时好时坏', _night, _core, macOS: 25, windows: 30),
  Entry('pf-reload', '系统重新读防火墙配置', _night, _core, macOS: 8),
  Entry('helper-booted-out', '系统服务被卸下来', _night, _core, macOS: 12),
  Entry('other-account', '另一个账号的程序', _night, _core, macOS: 5),
  Entry('system-bind-adapter', '系统账号的程序点名用物理网卡', _night, _core, windows: 15),
  Entry('tunnel-disabled', '虚拟网卡被停用', _night, _core, windows: 15),

  Entry(
    'random-clicks',
    '乱点两分钟',
    _night,
    _app,
    macOS: 125,
    windows: 125,
    owed: '还没人接',
    owes: Question.truth,
  ),
  Entry(
    'switch-during-connect',
    '还没连上就换服务器',
    _night,
    _app,
    macOS: 10,
    windows: 15,
  ),
  Entry(
    'profile-update-busy',
    '下载时订阅加了一台服务器',
    _night,
    _app,
    macOS: 10,
    windows: 15,
    owed: _switching,
  ),
  Entry(
    'server-renamed',
    '更新后服务器改了名',
    _night,
    _app,
    macOS: 9,
    windows: 12,
    owed: '同服务器那一份',
  ),
  Entry(
    'refresh-offline',
    '服务器全换了地址，没连接时刷新订阅',
    _night,
    _app,
    macOS: 6,
    windows: 10,
    owed: '还没人接',
  ),
  Entry('empty-profile', '空订阅', _night, _app, macOS: 10, windows: 15),
  Entry('garbage-profile', '订阅其实是一个网页', _night, _app, macOS: 10, windows: 15),
  Entry(
    'all-unknown-profile',
    '订阅里全是认不出的节点',
    _night,
    _app,
    macOS: 10,
    windows: 15,
  ),
  Entry(
    'edit-rules',
    '连着的时候改规则',
    _night,
    _app,
    macOS: 6,
    windows: 10,
    owed: _switching,
    owedOn: 'windows',
    owes: Question.down,
  ),

  Entry(
    'helper-mismatch',
    '系统服务是旧版本',
    _night,
    _core,
    macOS: 20,
    windows: 20,
    planned: true,
  ),
  Entry('logout', '注销再登录', _night, _core, macOS: 60, planned: true),
  Entry('utun-taken', '虚拟网卡的号被别人占了', _night, _core, macOS: 5, planned: true),

  // By hand, on a cloud machine that is deleted afterwards.
  Entry(restart, '真的重启一次', _night, _core, windows: 30, vm: true),
  Entry('wsl', 'WSL 里的程序', _night, _core, windows: 60, vm: true),

  Entry('consent', '没点同意之前不许动网络', _release, _package, macOS: 20, windows: 30),
  Entry('autorun', '打开就自动连上', _release, _package, macOS: 20, windows: 30),
  Entry('killed-app', '软件自己被强杀', _release, _package, macOS: 15, windows: 20),
  Entry(
    'killed-app-reopen',
    '被强杀后重新打开（没开自动连接）',
    _release,
    _package,
    macOS: 20,
    windows: 25,
    owed: '崩溃自动连回那一份',
  ),
  Entry('quit', '正常退出', _release, _package, macOS: 15, windows: 20),
  Entry(
    'second-instance',
    '又打开了一个',
    _release,
    _package,
    macOS: 10,
    windows: 15,
  ),
  Entry('update', '连着的时候装新版', _release, _package, macOS: 40, windows: 60),
  // On macOS there is no uninstaller, and the repair tool is what cleans up.
  Entry('uninstall', '连着的时候卸载', _release, _package, windows: 45),
  Entry(
    'deleted',
    '直接把软件删了，再用修复工具',
    _release,
    _package,
    macOS: 45,
    windows: 75,
    planned: true,
  ),
  Entry(
    'strict-uninstall',
    '严格模式下卸载',
    _release,
    _package,
    windows: 45,
    planned: true,
  ),
];

/// Said on every card, so nobody takes a gap for a pass.
const outOfReach = {
  '苹果电脑真的重启、真的合盖': '免费机器重启就没了，合盖要真电脑。用「开机的头几秒」和「冻住进程」代替',
  '换一个真的无线网': '免费机器没有无线网卡',
  '苹果系统更新后防火墙失灵': '免费机器不能做系统更新。别家公开报告过，重启才好',
  'Windows 快速启动后的头几秒': '要真电脑关机再开',
  '酒店和机场的登录页': '要真的那种网络',
  '杀毒软件拦系统服务': '免费机器没装别家的杀毒软件',
  '安装包下载后第一次打开的系统提示': '要人点',
  'Windows 的过滤服务重启': '系统不让管理员停它，强杀它的进程又会让考试机断线',
};

Entry entryOf(String id) => roster.firstWhere((entry) => entry.id == id);

/// The planted leak comes first on each machine, for which alone it vouches.
List<Entry> draw({
  required String system,
  Set<Tier> tiers = const {Tier.push},
  Set<String> only = const {},
  int shard = 1,
  int shards = 1,
}) {
  final unknown = only.difference({for (final entry in roster) entry.id});
  if (unknown.isNotEmpty) throw ArgumentError('no such moment: $unknown');
  final chosen = [
    for (final entry in roster)
      if (entry.on(system) != null && !entry.planned)
        if (entry.layer != Layer.package && entry.id != plantedLeak)
          if (only.isEmpty
              ? tiers.contains(entry.tier) && !entry.vm
              : only.contains(entry.id))
            entry,
  ];
  int cost(List<Entry> entries) =>
      entries.fold(0, (sum, entry) => sum + entry.on(system)!);
  final app = [
    for (final entry in chosen)
      if (entry.layer == Layer.app) entry,
  ];
  // The app is started once, so its moments stay on one machine.
  final bundles = [
    if (app.isNotEmpty) app,
    for (final entry in chosen)
      if (entry.layer == Layer.core) [entry],
  ]..sort((a, b) => cost(b).compareTo(cost(a)));
  final machines = List.generate(shards, (_) => <Entry>[]);
  for (final bundle in bundles) {
    machines.reduce((a, b) => cost(b) < cost(a) ? b : a).addAll(bundle);
  }
  final mine = machines[shard - 1].toSet();
  return [
    entryOf(plantedLeak),
    for (final entry in roster)
      if (mine.contains(entry)) entry,
  ];
}
