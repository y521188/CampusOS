import 'package:flutter/services.dart';

import '../contracts/campus.dart';
import 'portal.dart';

final class AndroidHost implements SessionHost {
  static Future<String> modelPost(Map<String, String?> args) async =>
      (await const MethodChannel('org.campusos/model')
          .invokeMethod<String>('ask', args))!;
  static const _channel = MethodChannel('org.campusos/portal');
  static Future<String> theme([String? choice]) async {
    try {
      return await _channel.invokeMethod<String>('theme', {'choice': choice}) ??
          'system';
    } on PlatformException {
      return 'system';
    } on MissingPluginException {
      return 'system';
    }
  }

  @override
  Future<SessionHint> visit(
    Campus platform,
    Uri entry,
    bool Function(Uri) allow,
  ) async {
    if (!allow(entry)) return SessionHint.unavailable;
    final result = await _channel.invokeMethod<String>('open', {
      'campus': platform.name,
      'title': platform.label,
      'url': entry.toString(),
      'domains': PlatformPortal.domains(platform),
    });
    // A page loading or closing is never proof of authentication.
    return result == 'closed' ? SessionHint.unknown : SessionHint.unavailable;
  }

  static Future<String?> readPage(
    Campus campus,
    String entry,
    List<String> domains,
  ) => _channel.invokeMethod<String>('readPage', {
    'campus': campus.name,
    'title': campus.label,
    'url': entry,
    'domains': domains,
  });

  @override
  Future<bool> eraseOnly(Campus platform) async => false;
}
