/// What Mynthe tells by its words alone, for want of a code of its own.
library;

/// From the log of the Helper: a Core that leaves this way answers no app.
bool myntheMissesUser(String log) => log
    .split('\n')
    .lastWhere((line) => line.startsWith('Cannot start: '), orElse: () => '')
    .endsWith('用户没有登录');

bool myntheTunIsTaken(String message) => message.contains('另一个正开着的核心');
