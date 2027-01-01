const concordServerlessTypes = <String>{
  'direct',
  'reject',
  'reject-drop',
  'rejectdrop',
  'dns',
  'pass',
  'passrule',
  'pass-rule',
  'rematch',
  'compatible',
  'myntra-udp',
};

const concordReservedProxyNames = <String>{
  'GLOBAL',
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'PASS',
  'Myntra',
  'Myntra UDP',
  'Myntra Blocked',
  'Safeguard',
  'Myntra-Select',
};

bool isConcordServerlessType(String type) {
  return concordServerlessTypes.contains(type.toLowerCase());
}
