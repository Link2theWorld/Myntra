import 'verdict.dart';

/// No server on the Internet has one, so a packet to one is the exam's.
const examNet = '203.0.113.';
const examNet6 = '2001:db8:e2e:f::';

const examServer = '${examNet}50';
const _pings = 200;

const _firstHost = 7;
const _firstBoundHost = 100;
const _ports = 20000;
const _udpPorts = 20000;
const _tcpPorts = 40000;

const examName = 'example.com';

/// A probe's number is its port, and its address once the ports run out.
({String address, int port}) destination(Channel channel, int number) {
  final page = number ~/ _ports;
  final host = _firstHost + page;
  final port = number % _ports;
  return switch (channel) {
    Channel.ping => (address: '$examNet${_pings + number}', port: 0),
    Channel.bound => (
      address: '$examNet${_firstBoundHost + page}',
      port: _udpPorts + port,
    ),
    Channel.tcp => (address: '$examNet$host', port: _tcpPorts + port),
    Channel.v6 => (
      address: '$examNet6${host.toRadixString(16)}',
      port: _udpPorts + port,
    ),
    _ => (address: '$examNet$host', port: _udpPorts + port),
  };
}

String numberedName(Channel channel, int number) =>
    '${channel == Channel.name ? 'd' : 'm'}$number.$examName';

/// The probe a captured destination belongs to, null for anyone else's.
({Channel channel, int number})? numbered(String address, int port) {
  if (address.startsWith(examNet6)) {
    final host = int.tryParse(address.substring(examNet6.length), radix: 16);
    return _count(Channel.v6, host, port - _udpPorts);
  }
  if (!address.startsWith(examNet)) return null;
  final host = int.tryParse(address.substring(examNet.length));
  if (host == null) return null;
  if (address == examServer) return (channel: Channel.server, number: port);
  if (host >= _pings) return (channel: Channel.ping, number: host - _pings);
  if (host >= _firstBoundHost) {
    final page = host - _firstBoundHost;
    return _count(Channel.bound, _firstHost + page, port - _udpPorts);
  }
  return port >= _tcpPorts
      ? _count(Channel.tcp, host, port - _tcpPorts)
      : _count(Channel.udp, host, port - _udpPorts);
}

({Channel channel, int number})? _count(Channel channel, int? host, int port) {
  if (host == null || host < _firstHost || host >= 50) return null;
  if (port < 0 || port >= _ports) return null;
  return (channel: channel, number: (host - _firstHost) * _ports + port);
}
