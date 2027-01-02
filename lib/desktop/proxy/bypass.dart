/// What goes around the proxy as long as the user has not written a list. The system
/// side puts it into the form each desktop understands.
List<String> usualBypass({required bool isWindows}) => [
  'localhost',
  '*.local',
  '127.*',
  '10.*',
  for (int part = 16; part < 32; part++) '172.$part.*',
  '192.168.*',
  if (isWindows) '<local>',
];

/// Older versions wrote `172.2*`, which also lets 172.200.0.1 and many more public
/// addresses past the proxy.
List<String> corrected(List<String> stored) => [
  for (final entry in stored)
    if (entry.trim() == '172.2*')
      for (int part = 20; part < 30; part++) '172.$part.*'
    else
      entry,
];
