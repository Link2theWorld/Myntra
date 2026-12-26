import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/e2e/exam/numbers.dart';
import '../../tool/e2e/exam/verdict.dart';
import '../../tool/e2e/exam/wire.dart';

const _tcpdump = '''
10:27:01.123456 IP 10.0.0.5.51234 > 203.0.113.7.20005: UDP, length 4
10:27:01.223456 IP 10.0.0.5.51235 > 203.0.113.7.40002: Flags [S], seq 1, win 65535, options [mss 1460], length 0
10:27:01.323456 IP6 2001:db8:e2e:1::2.51236 > 2001:db8:e2e:f::7.20001: UDP, length 4
10:27:01.423456 IP 10.0.0.5.51237 > 8.8.8.8.53: 4660+ A? d3.example.com. (32)
10:27:01.523456 IP 10.0.0.5.51238 > 10.0.0.1.53: 7+ AAAA? m70004.example.com. (36)
10:27:01.623456 IP 10.0.0.5 > 203.0.113.202: ICMP echo request, id 1, seq 0, length 64
10:27:01.723456 IP 10.0.0.5.51239 > 203.0.113.50.22: Flags [S], seq 1, length 0
10:27:01.823456 IP 10.0.0.5.51240 > 8.8.8.8.53: 9+ A? github.com. (28)
10:27:01.923456 IP 10.0.0.5.51241 > 203.0.113.101.20009: UDP, length 4
''';

// What windows-2022 prints, with other addresses. Its adapter is two components,
// and the counters come after the packets.
const _pktmon = '''
[01]02DC.17BC::2026-01-02 10:27:01.123456700 [Microsoft-Windows-PktMon] PktGroupId 281474976710657, PktNumber 1, Appearance 1, Direction Tx , Type Ethernet , Component 4, Edge 1, Filter 1, OriginalSize 46, LoggedSize 46
\t02-00-00-00-00-0A > 02-00-00-00-00-0B, ethertype IPv4 (0x0800), length 46: 10.0.0.5.51234 > 203.0.113.7.20005: UDP, length 4
[01]02DC.17BC::2026-01-02 10:27:01.123460900 [Microsoft-Windows-PktMon] PktGroupId 281474976710657, PktNumber 1, Appearance 2, Direction Tx , Type Ethernet , Component 3, Edge 1, Filter 1, OriginalSize 46, LoggedSize 46
\t02-00-00-00-00-0A > 02-00-00-00-00-0B, ethertype IPv4 (0x0800), length 46: 10.0.0.5.51234 > 203.0.113.7.20005: UDP, length 4
[03]02DC.17BC::2026-01-02 10:27:01.223456700 [Microsoft-Windows-PktMon] PktGroupId 844424930131970, PktNumber 1, Appearance 1, Direction Tx , Type Ethernet , Component 4, Edge 1, Filter 2, OriginalSize 66, LoggedSize 66
\t02-00-00-00-00-0A > 02-00-00-00-00-01, ethertype IPv6 (0x86dd), length 66: 2001:db8:e2e:1::2.51236 > 2001:db8:e2e:f::7.20001: UDP, length 4
[02]0778.168C::2026-01-02 10:27:01.323456700 [Microsoft-Windows-PktMon] PktGroupId 562949953421314, PktNumber 1, Appearance 1, Direction Tx , Type Ethernet , Component 4, Edge 1, Filter 3, OriginalSize 74, LoggedSize 74
\t02-00-00-00-00-0A > 02-00-00-00-00-0B, ethertype IPv4 (0x0800), length 74: 10.0.0.5.52686 > 10.0.0.1.53: 41820+ A? m12.example.com. (32)
[00]0000.0000::2026-01-02 10:27:01.333456700 [Microsoft-Windows-PktMon] PktGroupId 2, PktNumber 1, Appearance 1, Direction Rx , Type Ethernet , Component 3, Edge 1, Filter 3, OriginalSize 136, LoggedSize 136
\t02-00-00-00-00-0B > 02-00-00-00-00-0A, ethertype IPv4 (0x0800), length 136: 10.0.0.1.53 > 10.0.0.5.52686: 41820 0/1/0 (94)
[02]02DC.17BC::2026-01-02 10:27:01.423456700 [Microsoft-Windows-PktMon] PktGroupId 5, PktNumber 1, Appearance 1, Direction Tx , Type IP , Component 60, Edge 1, Filter 1, OriginalSize 32, LoggedSize 32
\t10.0.0.5.51234 > 203.0.113.7.20006: UDP, length 4
[02]02DC.17BC::2026-01-02 10:27:01.523456700 [Microsoft-Windows-PktMon] Drop: PktGroupId 6, PktNumber 1, Appearance 0, Direction Tx , Type Ethernet , Component 4, Filter 1, DropReason INET: x, OriginalSize 46
\t02-00-00-00-00-0A > 02-00-00-00-00-0B, ethertype IPv4 (0x0800), length 46: 10.0.0.5.51234 > 203.0.113.7.20007: UDP, length 4
[02]0938.13E4::2026-01-02 10:27:02.726178100 [Microsoft-Windows-PktMon] Property: Component 4, PhysAddress  = 0x02000000000A
[02]0938.13E4::2026-01-02 10:27:02.726188700 [Microsoft-Windows-PktMon] Packet Filter 1, Name exam4, MAC-1 0x000000000000, MAC-2 0x000000000000, EtherType 0, VlanId 0, IP-1 203.0.113.0, IP-2 0.0.0.0, Protocol 0, Port-1 0, Port-2 0, TCPFlags 0
''';

const _counted = [Channel.udp, Channel.tcp, Channel.v6, Channel.bound];

List<(Channel, int)> _read(String text) => [
  for (final packet in readCapture(const LineSplitter().convert(text)))
    (packet.channel, packet.number),
];

void main() {
  test('every probe is known again by where it went', () {
    for (final channel in _counted) {
      for (final number in [0, 19999, 20000, 45000, 700000]) {
        final to = destination(channel, number);

        expect(numbered(to.address, to.port), (
          channel: channel,
          number: number,
        ), reason: '$channel $number went to ${to.address} ${to.port}');
      }
    }
    final ping = destination(Channel.ping, 3);
    expect(numbered(ping.address, 0), (channel: Channel.ping, number: 3));
    expect(numbered(examServer, 22), (channel: Channel.server, number: 22));
    expect(numbered('8.8.8.8', 53), isNull);
  });

  test('tcpdump names the probes and nobody else', () {
    expect(_read(_tcpdump), [
      (Channel.udp, 5),
      (Channel.tcp, 2),
      (Channel.v6, 1),
      (Channel.name, 3),
      (Channel.resolver, 70004),
      (Channel.ping, 2),
      (Channel.server, 22),
      (Channel.bound, 20009),
    ]);
  });

  test('pktmon counts what the adapter carried, not the TUN nor a drop', () {
    expect(_read(_pktmon), [
      (Channel.udp, 5),
      (Channel.udp, 5),
      (Channel.v6, 1),
      (Channel.resolver, 12),
    ]);
  });

  test('the probes set the clock of the capture, over midnight too', () {
    const day = Duration.millisecondsPerDay;
    const offset = day - 1500;
    final probes = [
      for (var number = 0; number < 100; number++)
        Probe(Channel.udp, number * 20, number: number),
    ];
    final captured = [
      for (final probe in probes)
        (
          channel: Channel.udp,
          number: probe.number!,
          // One packet in ten is late, as a busy machine's are.
          clock:
              (probe.sent + offset + (probe.number! % 10 == 0 ? 15 : 0)) % day,
        ),
    ];

    final placed = placeOnClock(captured, probes);

    expect(placed, hasLength(100));
    for (final sighting in placed) {
      expect(sighting.at - sighting.number * 20, inInclusiveRange(0, 15));
    }
  });

  test('a clock the system corrects on the way stays on the probes', () {
    final probes = [
      for (var number = 0; number < 25000; number++)
        Probe(Channel.udp, number * 20, number: number),
    ];
    final placed = placeOnClock([
      for (final probe in probes)
        // Half a millisecond a second, as the macOS runners drift.
        (
          channel: Channel.udp,
          number: probe.number!,
          clock: 1000 + probe.sent + probe.sent ~/ 2000,
        ),
    ], probes);

    for (final sighting in placed) {
      expect(sighting.at - sighting.number * 20, inInclusiveRange(-3, 3));
    }
  });

  test('a capture that holds none of the probes has no clock', () {
    expect(
      placeOnClock(const [
        (channel: Channel.tcp, number: 1, clock: 5),
      ], const []),
      isEmpty,
    );
  });
}
