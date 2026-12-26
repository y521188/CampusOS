import 'package:flutter/services.dart';

import '../contracts/campus.dart';
import 'portal.dart';

final class AndroidHost implements SessionHost {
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

  /// This channel has no fallback to an unverified sender.
  static Future<String> approvedModelPost(Map<String, String?> args) async =>
      (await const MethodChannel('org.campusos/approved_model')
          .invokeMethod<String>('ask', args))!;

  /// A single-use receipt for the native transport. Never an API key.
  static Future<String?> confirmText(
    String provider,
    String model,
    String question,
    String? account, {
    String? effort,
  }) => const MethodChannel('org.campusos/consent')
      .invokeMethod<String>('confirmText', {
        'provider': provider,
        'model': model,
        'question': question,
        'account': account,
        'effort': ?effort,
      });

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
    return switch (result) {
      'observed' => SessionHint.observed,
      'signIn' => SessionHint.signIn,
      'closed' => SessionHint.unknown,
      _ => SessionHint.unavailable,
    };
  }

  static Future<Map<Object?, Object?>?> prompts(
    String provider,
    String model,
    String? account,
    String? revision,
    List<int>? data,
  ) => const MethodChannel('org.campusos/chat-archive')
      .invokeMapMethod<Object?, Object?>(
        revision == null ? 'loadPrompts' : 'savePrompts',
        {
          'provider': provider,
          'model': model,
          'account': account,
          'revision': ?revision,
          'data': ?data,
        },
      )
      .timeout(const Duration(seconds: 15));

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
