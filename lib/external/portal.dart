import '../contracts/campus.dart';

/// Host is supplied by the native composition root, never by a model.
/// Each platform requires a separate cookie/storage profile.
abstract interface class SessionHost {
  Future<SessionHint> visit(
    Campus platform,
    Uri entry,
    bool Function(Uri) allow,
  );
  Future<bool> eraseOnly(Campus platform);
}

final class PlatformPortal implements Portal {
  const PlatformPortal(this.host);
  final SessionHost host;
  static const _entry = {
    Campus.chaoxing: 'https://passport2.chaoxing.com/login?refer=https%3A%2F%2Fi.chaoxing.com%2F',
    Campus.unipus: 'https://u.unipus.cn/index',
    Campus.mooc: 'https://www.icourse163.org/',
  };

  static const _hosts = {
    Campus.chaoxing: {
      'passport2.chaoxing.com',
      'i.chaoxing.com',
      'i.mooc.chaoxing.com',
      'mooc1-1.chaoxing.com',
      'mooc2-ans.chaoxing.com',
      'mooc1.chaoxing.com',
    },
    Campus.unipus: {'u.unipus.cn', 'uai.unipus.cn', 'sso.unipus.cn'},
    Campus.mooc: {'www.icourse163.org'},
  };

  /// Only top-level navigation. Check every redirect in the future host.
  static bool allows(Campus platform, Uri url) =>
      url.scheme == 'https' &&
      url.port == 443 &&
      url.userInfo.isEmpty &&
      _hosts[platform]!.contains(url.host);

  static List<String> domains(Campus campus) =>
      List.unmodifiable(_hosts[campus]!);

  @override
  Future<SessionHint> open(Campus campus) async {
    final hint = await host.visit(
      campus,
      Uri.parse(_entry[campus]!),
      (uri) => allows(campus, uri),
    );
    return hint == SessionHint.cleared ? SessionHint.unknown : hint;
  }

  @override
  Future<SessionHint> clear(Campus campus) async => await host.eraseOnly(campus)
      ? SessionHint.cleared
      : SessionHint.unavailable;
}
