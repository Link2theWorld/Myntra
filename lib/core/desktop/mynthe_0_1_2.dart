/// What Mynthe 0.1.2 tells wrongly or by its words alone. Delete with the pin
/// past it.
library;

const _unnamedProxyTypes = {'http', 'socks5'};
const _misnamedProxyTypes = {'reject'};

/// It runs the first two without naming them, and names the last but takes no
/// node of it.
List<Object?> mynthe012ProxyTypes(Object? named) => [
  for (final type in {...named as List? ?? const [], ..._unnamedProxyTypes})
    if (!_misnamedProxyTypes.contains(type)) type,
];

/// From the log of the Helper: a Core that leaves this way answers no app.
bool mynthe012MissesUser(String log) => log
    .split('\n')
    .lastWhere((line) => line.startsWith('Cannot start: '), orElse: () => '')
    .endsWith('用户没有登录');

bool mynthe012TunIsTaken(String message) => message.contains('另一个正开着的核心');
