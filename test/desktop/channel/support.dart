import 'dart:convert';
import 'dart:typed_data';

/// Made up, and about as long for each connection as the real thing.
Uint8List connections(int count) => utf8.encode(
  json.encode({
    'id': 1,
    'result': {
      'connections': [
        for (int at = 0; at < count; at++)
          {
            'id': 'c0ffee-$at',
            'start': '2027-01-01T00:00:00.$at',
            'up': at * 7,
            'down': at * 99,
            'rule': 'DOMAIN-SUFFIX',
            'chains': ['示例$at', '选择', 'GLOBAL'],
            'metadata': {
              'network': 'tcp',
              'type': 'Tun',
              'sourceIP': '198.18.0.1',
              'destinationIP': '192.0.2.${at % 255}',
              'sourcePort': '$at',
              'destinationPort': '443',
              'host': 'www.example$at.com',
              'process': 'Example',
              'processPath': '/Applications/Example.app/Contents/MacOS/Example',
              'dnsMode': 'fake-ip',
            },
          },
      ],
    },
  }),
);
