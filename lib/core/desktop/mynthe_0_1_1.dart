/// Mynthe 0.1.1 tells these by its words alone. Delete with the pin past it.
library;

const checkedNodeCode = 'node_certificate_checked';
const directRuleSetCode = 'rule_set_fetched_directly';

String? mynthe011WarningCode(Map<String, Object?> warning) {
  if (warning['code'] != 'config_changed') return null;
  final message = '${warning['message']}';
  return switch (warning) {
    {'subject': {'kind': 'node'}} when message.contains('不核对证书') =>
      checkedNodeCode,
    {'path': final String path}
        when path.startsWith('rule-providers.') && message.contains('直连下载') =>
      directRuleSetCode,
    _ => null,
  };
}

bool mynthe011LacksFilterService(String message) => message.contains('BFE');
