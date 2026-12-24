import 'dart:async';
import 'dart:convert';
import 'dart:io';

const macOSHelperLabel = 'io.github.link2theworld.myntra.concord.helper';
const macOSDaemon = '/Library/LaunchDaemons/$macOSHelperLabel.plist';
const macOSBootGuard =
    '/Library/LaunchDaemons/io.github.link2theworld.myntra.bootguard.plist';
const macOSAnchor = 'com.apple/250.MyntraKillSwitch';
const macOSToken = '/var/run/myntra-killswitch.token';
const windowsHelperService = 'MyntraConcordHelper';

const macOSHome = '/Library/Application Support/Myntra Concord';

/// The adapter that leads out of this machine while nothing guards it.
final class Adapter {
  const Adapter({
    required this.name,
    required this.index,
    required this.address,
    required this.gateway,
    required this.hardware,
    required this.resolver,
  });

  factory Adapter.fromJson(Map<String, Object?> json) => Adapter(
    name: json['name']! as String,
    index: json['index']! as int,
    address: json['address']! as String,
    gateway: json['gateway']! as String,
    hardware: json['hardware']! as String,
    resolver: json['resolver']! as String,
  );

  final String name;
  final int index;
  final String address;
  final String gateway;
  final String hardware;

  /// The name server the network handed out, usually the router's own.
  final String resolver;
}

/// The commands the exam gives this machine. The hosted runners let their
/// account act as administrator without asking.
abstract final class Machine {
  static void Function(String line) log = (_) {};

  static String windowsHome = File(Platform.resolvedExecutable).parent.path;

  static String get helper => Platform.isMacOS
      ? '$macOSHome/MyntraConcordHelper'
      : '$windowsHome\\MyntraConcordHelper.exe';

  static String get core =>
      Platform.isMacOS ? '$macOSHome/concord' : '$windowsHome\\concord.exe';

  static Future<String> run(String program, List<String> arguments) async {
    final result = await _start(program, arguments);
    return '${result.stdout}';
  }

  static Future<String> must(String program, List<String> arguments) async {
    final result = await _start(program, arguments);
    if (result.exitCode == 0) return '${result.stdout}';
    throw ProcessException(
      program,
      arguments,
      '${result.stdout}${result.stderr}'.trim(),
      result.exitCode,
    );
  }

  static Future<bool> admin(String program, List<String> arguments) async {
    final result = Platform.isWindows
        ? await _start(program, arguments)
        : await _start('sudo', ['-n', program, ...arguments]);
    return result.exitCode == 0;
  }

  static Future<ProcessResult> _start(
    String program,
    List<String> arguments,
  ) async {
    final result = await Process.run(
      program,
      arguments,
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    if (result.exitCode != 0) {
      final said = '${result.stdout}${result.stderr}'.trim();
      log('$program $arguments exited with ${result.exitCode}: $said');
    }
    return result;
  }

  static Future<String> powershell(String script) => must('powershell.exe', [
    ...['-NoProfile', '-NonInteractive', '-Command'],
    "\$ErrorActionPreference = 'Stop'; $script",
  ]);

  static Future<void> _tryPowershell(String script) => run('powershell.exe', [
    ...['-NoProfile', '-NonInteractive', '-Command'],
    script,
  ]);

  static Future<bool> tellHelper(List<String> arguments) =>
      admin(helper, arguments);

  /// The Helper takes a moment to look at the block of a dead Core and then
  /// sets it again, which undoes a release in between.
  static Future<void> outlivesCore() =>
      Future<void>.delayed(const Duration(seconds: 3));

  /// The block as it stands, for whoever reads the log of a failed moment.
  static Future<String> rules() => Platform.isWindows
      ? run('sc.exe', ['query', windowsHelperService])
      : run('sudo', ['-n', 'pfctl', '-a', macOSAnchor, '-vsr']);

  /// macOS cuts the name of a process to sixteen letters.
  static String get helperProcess =>
      Platform.isWindows ? windowsHelperService : 'MyntraConcordHel';

  static Future<void> kill(String name) => Platform.isWindows
      ? admin('taskkill.exe', ['/F', '/IM', '$name.exe'])
      : admin('pkill', ['-9', '-x', name]);

  static Future<void> freeze(String name) => _suspend(name, frozen: true);

  static Future<void> thaw(String name) => _suspend(name, frozen: false);

  static Future<void> _suspend(String name, {required bool frozen}) async {
    if (!Platform.isWindows) {
      await admin('pkill', [frozen ? '-STOP' : '-CONT', '-x', name]);
      return;
    }
    final call = frozen ? 'NtSuspendProcess' : 'NtResumeProcess';
    await powershell(
      'Add-Type -Name N -Namespace E2E -MemberDefinition '
      "'[DllImport(\"ntdll.dll\")] public static extern int $call(IntPtr h);'; "
      'Get-Process $name | ForEach-Object { [E2E.N]::$call(\$_.Handle) }',
    );
  }

  static Future<Adapter> adapter() async =>
      Platform.isWindows ? _windowsAdapter() : _macOSAdapter();

  static Future<Adapter> _windowsAdapter() async {
    final json = await powershell(r'''
$route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' |
  Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
$i = $route.ifIndex
@{
  name = (Get-NetAdapter -InterfaceIndex $i).Name
  index = [int]$i
  address = @(Get-NetIPAddress -InterfaceIndex $i -AddressFamily IPv4)[0].IPAddress
  gateway = $route.NextHop
  hardware = (Get-NetAdapter -InterfaceIndex $i).MacAddress
  resolver = @((Get-DnsClientServerAddress -InterfaceIndex $i -AddressFamily IPv4).ServerAddresses)[0]
} | ConvertTo-Json -Compress
''');
    return Adapter.fromJson(jsonDecode(json) as Map<String, Object?>);
  }

  static Future<Adapter> _macOSAdapter() async {
    final route = await must('/sbin/route', ['-n', 'get', 'default']);
    String field(String name) =>
        RegExp('$name:\\s*(\\S+)').firstMatch(route)![1]!;
    final name = field('interface');
    final link = await must('/sbin/ifconfig', ['-v', name]);
    final names = await must('/usr/sbin/scutil', ['--dns']);
    return Adapter(
      name: name,
      index: int.parse(RegExp(r'index (\d+)').firstMatch(link)![1]!),
      address: RegExp(r'inet (\S+)').firstMatch(link)![1]!,
      gateway: field('gateway'),
      hardware: RegExp(r'ether (\S+)').firstMatch(link)![1]!,
      resolver: RegExp(r'nameserver\[0\] : (\S+)').firstMatch(names)![1]!,
    );
  }

  static const _address6 = '2001:db8:e2e:1::2';
  static const _route6 = '2001:db8:e2e::/48';

  /// macOS notes the hardware address of any other router a second time, blank,
  /// and holds every packet to it back.
  static String router6(Adapter adapter) =>
      Platform.isWindows ? '2001:db8:e2e:1::1' : 'fe80::e2e%${adapter.name}';

  /// The runners have no IPv6, so one is made up, by a router that is not there.
  /// It leads to the exam's own addresses only.
  static Future<void> addIpv6(Adapter adapter) async {
    final router = router6(adapter);
    if (Platform.isWindows) {
      await powershell(
        'New-NetIPAddress -InterfaceIndex ${adapter.index} '
        '-IPAddress $_address6 -PrefixLength 64 -PolicyStore ActiveStore; '
        'New-NetNeighbor -InterfaceIndex ${adapter.index} '
        '-IPAddress $router -LinkLayerAddress 020000000001 '
        '-State Permanent -PolicyStore ActiveStore; '
        'New-NetRoute -InterfaceIndex ${adapter.index} '
        '-DestinationPrefix $_route6 -NextHop $router '
        '-PolicyStore ActiveStore',
      );
      return;
    }
    await admin('ifconfig', [
      ...[adapter.name, 'inet6', _address6, 'prefixlen', '64', 'alias'],
    ]);
    await admin('ndp', ['-s', router, '02:00:00:00:00:01']);
    await admin('route', ['-n', 'add', '-inet6', _route6, router]);
  }

  static Future<void> removeIpv6(Adapter adapter) async {
    if (Platform.isWindows) {
      await _tryPowershell(
        'Remove-NetRoute -DestinationPrefix $_route6 -Confirm:\$false; '
        'Remove-NetNeighbor -IPAddress ${router6(adapter)} -Confirm:\$false; '
        'Remove-NetIPAddress -IPAddress $_address6 -Confirm:\$false',
      );
      return;
    }
    await admin('route', ['-n', 'delete', '-inet6', _route6]);
    await admin('ndp', ['-d', router6(adapter)]);
    await admin('ifconfig', [adapter.name, 'inet6', _address6, '-alias']);
  }

  /// An adapter that was down has forgotten it.
  static Future<void> renewIpv6(Adapter adapter) async {
    await removeIpv6(adapter);
    await addIpv6(adapter);
  }

  /// A route past the TUN, as another VPN or a network script adds.
  static Future<void> addRoute(String network, Adapter adapter) =>
      Platform.isWindows
      ? powershell(
          'New-NetRoute -InterfaceIndex ${adapter.index} '
          '-DestinationPrefix $network -NextHop ${adapter.gateway} '
          '-RouteMetric 1 -PolicyStore ActiveStore',
        )
      : admin('route', ['-n', 'add', '-net', network, adapter.gateway]);

  static Future<void> removeRoute(String network, Adapter adapter) =>
      Platform.isWindows
      ? _tryPowershell(
          'Remove-NetRoute -DestinationPrefix $network '
          '-InterfaceIndex ${adapter.index} -Confirm:\$false',
        )
      : admin('route', ['-n', 'delete', '-net', network]);

  static Future<int> coreMemory() async {
    final text = Platform.isWindows
        ? await run('tasklist.exe', [
            ...['/FI', 'IMAGENAME eq concord.exe', '/FO', 'CSV', '/NH'],
          ])
        : await run('/bin/sh', ['-c', r'ps -o rss= -p $(pgrep -x concord)']);
    final field = Platform.isWindows ? text.trim().split('","').last : text;
    return int.tryParse(field.replaceAll(RegExp(r'\D'), '')) ?? 0;
  }

  static Future<bool> coreIsRoots() async => Platform.isWindows
      ? await coreMemory() > 0
      : (await run('/bin/sh', [
              ...['-c', r'ps -o user= -p $(pgrep -x concord)'],
            ])).trim() ==
            'root';
}

/// This exam kills processes, moves routes and blocks every way out, so it
/// runs only where the whole machine is thrown away afterwards.
bool isThrowaway(Map<String, String> env) {
  if (env['GITHUB_ACTIONS'] == 'true' &&
      env['RUNNER_ENVIRONMENT'] == 'github-hosted') {
    return true;
  }
  if (env['CONCORD_E2E_VM'] == null || !Platform.isWindows) return false;
  String read(String key, String value) =>
      '${Process.runSync('reg.exe', ['query', key, '/v', value]).stdout}';
  return read(
        r'HKLM\HARDWARE\DESCRIPTION\System\BIOS',
        'SystemProductName',
      ).contains('Google Compute Engine') ||
      read(r'HKLM\SOFTWARE\Microsoft\Windows Azure', 'VMType').contains('IAAS');
}
