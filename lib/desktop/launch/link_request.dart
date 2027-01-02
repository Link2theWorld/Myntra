/// What a link asks for. Any page can open one, so each only leads to a question.
sealed class LinkRequest {
  const LinkRequest();
}

final class AddSubscription extends LinkRequest {
  final Uri address;

  const AddSubscription(this.address);
}

/// What the link says about the panel is not read, because anybody can have written it.
final class LookForPairing extends LinkRequest {
  const LookForPairing();
}

final class OpenPanel extends LinkRequest {
  final Uri link;

  const OpenPanel(this.link);
}

/// Null when it asks for nothing Myntra knows. Which schemes are ours has been checked
/// by then; only the standard edition [hasPanel].
LinkRequest? readLinkRequest(Uri link, {required bool hasPanel}) =>
    switch (link.host) {
      'install-config' => switch (_addressIn(link)) {
        final address? => AddSubscription(address),
        null => null,
      },
      'pair' => const LookForPairing(),
      'panel' when hasPanel && link.isScheme('myntra') => OpenPanel(link),
      _ => null,
    };

Uri? _addressIn(Uri link) {
  try {
    final address = Uri.parse(link.queryParameters['url'] ?? '');
    final isPage = address.isScheme('https') || address.isScheme('http');
    return isPage && address.host.isNotEmpty ? address : null;
  } on FormatException {
    return null;
    // What `%zz` in the query comes to.
    // ignore: avoid_catching_errors
  } on ArgumentError {
    return null;
  }
}
