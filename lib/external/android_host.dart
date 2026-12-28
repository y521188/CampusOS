import 'dart:async';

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
    bool stream = false,
  }) => const MethodChannel('org.campusos/consent')
      .invokeMethod<String>('confirmText', {
        'provider': provider,
        'model': model,
        'question': question,
        'account': account,
        'effort': ?effort,
        if (stream) 'stream': true,
      });

  static Future<String?> confirmAgent(Map<String, String> fields) =>
      const MethodChannel('org.campusos/consent')
          .invokeMethod<String>('confirmAgent', fields);

  static Future<String?> confirmWorker(Map<String, String?> fields) =>
      const MethodChannel('org.campusos/consent')
          .invokeMethod<String>('confirmWorker', fields);

  static Future<String?> askWorker(Map<String, String?> fields) =>
      const MethodChannel('org.campusos/approved_model')
          .invokeMethod<String>('askWorker', fields)
          .timeout(const Duration(seconds: 65));

  static Future<void> stopWorker(String receipt) async {
    try {
      await const MethodChannel('org.campusos/approved_model')
          .invokeMethod<void>('stopWorker', receipt);
    } catch (_) {
      // The caller has already retired this operation locally.
    }
  }

  static Future<Map<String, String>?> approvedAgentPost(
    Map<String, String> fields,
  ) =>
      const MethodChannel('org.campusos/approved_model')
          .invokeMapMethod<String, String>('ask', fields)
          .timeout(const Duration(seconds: 65));

  static Future<void> stopAgent(String receipt) async {
    try {
      await const MethodChannel('org.campusos/approved_model')
          .invokeMethod<void>('stopAgent', receipt);
    } catch (_) {
      // Never retry or surface transport details. The run is already retired.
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

  static Future<Map<Object?, Object?>?> pendingTasks(
    String provider,
    String model,
    String? account,
    String? revision,
    List<int>? data,
  ) => const MethodChannel('org.campusos/chat-archive')
      .invokeMapMethod<Object?, Object?>(
        revision == null ? 'loadTasks' : 'saveTasks',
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

/// The native channel has one active text stream. A delayed cancellation or
/// event may never affect another receipt, even after a timeout.
/// Android ModelConsent binds ask/stop on approved_model and emits delta
/// with id/text from ModelTransport.cancellable. A missing host fails closed.
final class AndroidModelStream {
  static const _channel = MethodChannel('org.campusos/approved_model');
  static AndroidModelStream? _owner;
  final _interrupted = Completer<void>();
  String? _id;
  bool _finished = false;
  bool _stopped = false;
  bool get stopped => _stopped;
  late final void Function(String) onText;

  void bind(String receipt) {
    if (_id != null ||
        _finished ||
        _interrupted.isCompleted ||
        !RegExp(r'^[a-zA-Z0-9_-]{8,128}$').hasMatch(receipt)) {
      throw StateError('consumed');
    }
    _id = receipt;
  }

  void stop() => _interrupt(true);

  void _interrupt(bool user) {
    if (_finished || _interrupted.isCompleted) return;
    _stopped = user;
    _interrupted.complete();
    if (_id != null) unawaited(_cancelNative());
  }

  Future<void> _cancelNative() async {
    try {
      await _channel.invokeMethod<void>('stop', _id);
    } catch (_) {
      // The listener is already invalidated. Native also stops on pause.
    }
  }

  Future<String> post(Map<String, String?> request) async {
    final id = _id;
    if (_owner != null ||
        _finished ||
        _interrupted.isCompleted ||
        id == null ||
        request['key'] != id) {
      throw StateError('unavailable');
    }
    _owner = this;
    var accumulated = '';
    var shown = 0;
    try {
      _channel.setMethodCallHandler((call) async {
        if (_owner != this ||
            _interrupted.isCompleted ||
            call.method != 'delta') {
          return;
        }
        final args = call.arguments;
        if (args is! Map || args['id'] != id) return;
        final chunk = args['text'];
        if (args.length != 2 ||
            chunk is! String ||
            chunk.isEmpty ||
            chunk.length + accumulated.length > 262144) {
          _interrupt(false);
          return;
        }
        final next = '$accumulated$chunk';
        if (next.contains(id)) {
          _interrupt(false);
          return;
        }
        accumulated = next;
        // Hold any suffix that could still be a split receipt. An interrupted
        // or malformed stream must never publish that suffix to its observer.
        var end = next.length;
        final min = next.length - id.length + 1;
        for (var i = min < 0 ? 0 : min; i < next.length; i++) {
          if (next.codeUnitAt(i) == id.codeUnitAt(0) &&
              id.startsWith(next.substring(i))) {
            end = i;
            break;
          }
        }
        if (end <= shown) return;
        shown = end;
        try {
          onText(next.substring(0, end));
        } catch (_) {
          _interrupt(false);
        }
      });
      final answer = await Future.any([
        _channel.invokeMethod<String>('ask', {...request, 'stream': true}),
        _interrupted.future.then<String?>((_) => null),
      ]).timeout(const Duration(seconds: 185));
      if (_interrupted.isCompleted ||
          answer == null ||
          answer.length > 262144 ||
          answer.contains(id) ||
          !answer.startsWith(accumulated)) {
        throw StateError('incomplete');
      }
      return answer;
    } on TimeoutException {
      _interrupt(false);
      rethrow;
    } on PlatformException catch (error) {
      if (error.code == 'stopped') _stopped = true;
      rethrow;
    } finally {
      _finished = true;
      _owner = null;
      _channel.setMethodCallHandler(null);
    }
  }
}
