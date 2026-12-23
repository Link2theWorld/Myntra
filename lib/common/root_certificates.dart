/// A certificate somebody added to this computer as trusted. [id] is what its
/// store finds it by, and [isShared] says it counts for every account.
typedef RootCertificate = ({
  String id,
  String name,
  bool isForWeb,
  bool isShared,
});

List<RootCertificate>? rootCertificatesOf(Object? answer) => answer is! List
    ? null
    : [
        for (final entry in answer)
          if (entry case {
            'id': final String id,
            'name': final String name,
            'web': final bool isForWeb,
            'shared': final bool isShared,
          })
            (id: id, name: name, isForWeb: isForWeb, isShared: isShared),
      ];

final _academicChannel = RegExp(
  r'^Scholar (?:Root CA|Service)\b',
  caseSensitive: false,
);

/// The proxy of scholar.edu.cn opens every page under these, which its browsers
/// carry and its `scholartools` adds to the system.
bool isAcademicChannelRoot(RootCertificate root) =>
    root.isForWeb && _academicChannel.hasMatch(root.name);

/// Its other browser is a build of Quark, which has nothing to tell it by.
bool isAcademicChannelBrowser(String name) =>
    const {'open浏览器', '学术浏览器'}.contains(name.replaceAll(' ', '').toLowerCase());
