import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'machine.dart';
import 'numbers.dart';
import 'verdict.dart';

/// A numbered packet in the capture's own words: the time is the capture's.
typedef Captured = ({Channel channel, int number, int clock});

const _day = Duration.millisecondsPerDay;

final _time = RegExp(r'(\d\d):(\d\d):(\d\d)\.(\d{3})');
final _packet = RegExp(
  r'> (203\.0\.113\.\d+|2001:db8:e2e:f::[0-9a-f]+)(?:\.(\d+))?: (\S+)',
);
final _question = RegExp(r'\bA(?:AAA)?\? ([dm])(\d+)\.example\.com');

/// Reads `tcpdump -n` and `pktmon etl2txt`. The latter has the time on a line
/// ahead of the packet, and tells a packet of the TUN by its type.
Iterable<Captured> readCapture(Iterable<String> lines) sync* {
  int? clock;
  var tunnel = false;
  var dropped = false;
  for (final line in lines) {
    if (_time.firstMatch(line) case final time?) {
      clock = Duration(
        hours: int.parse(time[1]!),
        minutes: int.parse(time[2]!),
        seconds: int.parse(time[3]!),
        milliseconds: int.parse(time[4]!),
      ).inMilliseconds;
      final about = line.toLowerCase();
      tunnel = about.contains('type ip ') || about.contains('type ip,');
      dropped = about.contains('drop');
    }
    if (clock == null || tunnel || dropped) continue;
    if (_question.firstMatch(line) case final asked?) {
      yield (
        channel: asked[1] == 'd' ? Channel.name : Channel.resolver,
        number: int.parse(asked[2]!),
        clock: clock,
      );
      continue;
    }
    final packet = _packet.firstMatch(line);
    if (packet == null) continue;
    final probe = numbered(packet[1]!, int.tryParse(packet[2] ?? '') ?? 0);
    if (probe == null) continue;
    yield (channel: probe.channel, number: probe.number, clock: clock);
  }
}

/// Enough packets that a few late ones do not move the clock.
const _around = 150;

/// The probes set the capture's clock, whatever its zone, over midnight too.
/// The system corrects that clock during an exam and never the probes' one, so
/// each packet goes by the probes captured around it.
List<Sighting> placeOnClock(List<Captured> captured, List<Probe> probes) {
  final sent = {
    for (final probe in probes)
      if (probe.number case final number?) (probe.channel, number): probe.sent,
  };
  final gaps = <int>[];
  final before = <int>[];
  for (final packet in captured) {
    before.add(gaps.length);
    if (packet.channel != Channel.udp && packet.channel != Channel.v6) continue;
    if (sent[(packet.channel, packet.number)] case final at?) {
      gaps.add((packet.clock - at) % _day);
    }
  }
  if (gaps.isEmpty) return const [];
  int offset(int at) {
    final from = (at - _around).clamp(0, gaps.length - 1);
    final near = gaps.sublist(from, (at + _around).clamp(from + 1, gaps.length))
      ..sort();
    return near[near.length ~/ 2];
  }

  return [
    for (final (index, packet) in captured.indexed)
      Sighting(
        packet.channel,
        packet.number,
        (packet.clock - offset(before[index])) % _day,
      ),
  ];
}

/// Both systems drop what the block refuses before a capture sees it, which
/// the open stretch of every moment proves again.
abstract interface class Wire {
  static Future<Wire> open(Adapter adapter) =>
      Platform.isWindows ? _Pktmon.open(adapter) : _Tcpdump.open(adapter);

  Future<List<Captured>> close();
}

final class _Tcpdump implements Wire {
  _Tcpdump._(this._capture);

  final Process _capture;
  final _lines = <String>[];
  late final Future<void> _drained;

  static Future<_Tcpdump> open(Adapter adapter) async {
    final capture = await Process.start('sudo', [
      ...['-n', 'tcpdump', '-i', adapter.name, '-n', '-l'],
      'dst net ${examNet}0/24 or dst net $examNet6/64 or dst port 53',
    ]);
    final wire = _Tcpdump._(capture);
    final listening = Completer<void>();
    capture.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.contains('listening on') && !listening.isCompleted) {
            listening.complete();
          }
        });
    wire._drained = capture.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach(wire._lines.add);
    await listening.future.timeout(const Duration(seconds: 10));
    return wire;
  }

  @override
  Future<List<Captured>> close() async {
    // The capture is root's, so only root may end it.
    await Machine.admin('pkill', ['-TERM', '-x', 'tcpdump']);
    await _capture.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () => -1,
    );
    await _drained.timeout(const Duration(seconds: 5), onTimeout: () {});
    return readCapture(_lines).toList();
  }
}

/// Windows writes to a file that turns into text once the capture stops.
final class _Pktmon implements Wire {
  _Pktmon._(this._etl);

  final File _etl;

  static Future<_Pktmon> open(Adapter adapter) async {
    final etl = File('${Directory.systemTemp.path}\\concord-e2e.etl');
    if (etl.existsSync()) await etl.delete();
    await Machine.run('pktmon.exe', ['stop']);
    await Machine.run('pktmon.exe', ['filter', 'remove']);
    for (final filter in [
      ['exam4', '-i', '${examNet}0/24'],
      ['exam6', '-i', '$examNet6/64'],
      ['names', '-p', '53'],
    ]) {
      await Machine.must('pktmon.exe', ['filter', 'add', ...filter]);
    }
    await Machine.must('pktmon.exe', [
      ...['start', '--capture', '--comp', ...await _components(adapter)],
      ...['--type', 'flow', '--pkt-size', '256'],
      ...['--file-name', etl.path],
    ]);
    return _Pktmon._(etl);
  }

  /// A virtual machine lists its adapter twice under one hardware address.
  static Future<List<String>> _components(Adapter adapter) async {
    final list = await Machine.run('pktmon.exe', ['list']);
    final hardware = adapter.hardware.toUpperCase();
    final ids = [
      for (final line in const LineSplitter().convert(list))
        if (line.toUpperCase().contains(hardware))
          ?RegExp(r'\d+').firstMatch(line)?[0],
    ];
    return ids.isEmpty ? const ['nics'] : ids;
  }

  @override
  Future<List<Captured>> close() async {
    await Machine.run('pktmon.exe', ['stop']);
    final text = File('${_etl.path}.txt');
    await Machine.must('pktmon.exe', [
      ...['etl2txt', _etl.path, '--out', text.path],
    ]);
    final bytes = await text.readAsBytes();
    return readCapture(const LineSplitter().convert(_decode(bytes))).toList();
  }

  static String _decode(List<int> bytes) =>
      bytes.length > 1 && bytes[0] == 0xff && bytes[1] == 0xfe
      ? String.fromCharCodes([
          for (var i = 2; i + 1 < bytes.length; i += 2)
            bytes[i] | bytes[i + 1] << 8,
        ])
      : utf8.decode(bytes, allowMalformed: true);
}
