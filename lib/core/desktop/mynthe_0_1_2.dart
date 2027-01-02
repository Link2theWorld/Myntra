/// What Mynthe 0.1.2 tells by its words alone. Delete with the pin past it.
library;

/// From the log of the Helper: a Core that leaves this way answers no app.
bool mynthe012MissesUser(String log) => log
    .split('\n')
    .lastWhere((line) => line.startsWith('Cannot start: '), orElse: () => '')
    .endsWith('用户没有登录');

bool mynthe012TunIsTaken(String message) => message.contains('另一个正开着的核心');
