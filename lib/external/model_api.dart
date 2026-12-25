import 'dart:convert';

import 'android_host.dart';

enum Provider {
  deepseek,
  qwen,
  bailianPlan,
  kimi,
  zhipu,
  zhipuCoding,
  siliconFlow,
  ark,
  arkCoding,
  arkAgent,
  minimax,
  stepFun,
  hunyuan,
  qianfan,
  openRouter,
  openCodeGo,
  anthropic,
  gemini,
  openai,
  xai,
  mistral,
  groq,
  cloudflare,
}

enum ApiFailure { invalid, denied, unavailable }

/// Only the trusted composition root supplies the per-request approver.
/// No browser state, task context, tools, arbitrary URL or message history.
final class ModelApi {
  ModelApi(this.provider, this.model, this._authorize, {this.account});
  final Provider provider;
  final String model;
  final String? account;
  final Future<String?> Function(Provider, String, String, String?) _authorize;

  Future<String> ask(String question) async => (await prepare(question))();

  /// Acquire one native grant. Only the original UI may call the returned
  /// operation, after rechecking the selected model, route and prompt.
  Future<Future<String> Function()> prepare(String question) async {
    if (question.trim().isEmpty ||
        question.length > 8000 ||
        !RegExp(r'^[a-zA-Z0-9@][a-zA-Z0-9._:/@-]{0,159}$').hasMatch(model) ||
        (provider == Provider.gemini &&
            !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$').hasMatch(model)) ||
        (provider == Provider.cloudflare &&
            !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(account ?? '')) ||
        (provider != Provider.cloudflare && account != null) ||
        RegExp(
          r'https?://|cookie\s*[:=]|bearer\s+|(?:password|token|密码|密钥)\s*[:=：]|[\w.-]+@[\w.-]+\.\w+|1[3-9]\d{9}|sk-[\w-]{10,}',
          caseSensitive: false,
        ).hasMatch(question)) {
      throw ApiFailure.invalid;
    }
    try {
      final receipt = await _authorize(provider, model, question, account);
      if (receipt == null ||
          receipt.length < 8 ||
          model.contains(receipt) ||
          (account?.contains(receipt) ?? false) ||
          question.contains(receipt)) {
        throw ApiFailure.denied;
      }
      final messages = [
        {'role': 'user', 'content': question},
      ];
      final request = switch (provider) {
        Provider.openai => {'model': model, 'input': question, 'store': false},
        Provider.anthropic => {
          'model': model,
          'messages': messages,
          'max_tokens': 2048,
        },
        Provider.gemini => {
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': question},
              ],
            },
          ],
        },
        _ => {'model': model, 'messages': messages},
      };
      final body = jsonEncode(request);
      if (body.contains(receipt)) {
        throw ApiFailure.denied;
      }
      var consumed = false;
      return () {
        if (consumed) throw ApiFailure.denied;
        consumed = true;
        return _dispatch(receipt, body);
      };
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw ApiFailure.unavailable;
    }
  }

  Future<String> _dispatch(String receipt, String body) async {
    try {
      final response = await AndroidHost.approvedModelPost({
        'provider': provider.name,
        'model': model,
        'key': receipt,
        'account': account,
        'body': body,
      }).timeout(const Duration(seconds: 65));
      final data = jsonDecode(response);
      if (data is! Map || data['error'] != null) {
        throw ApiFailure.unavailable;
      }
      final complete = switch (provider) {
        Provider.gemini =>
          data['candidates'][0]['finishReason'] == 'STOP' &&
              data['candidates'][0]['content']['role'] == 'model',
        Provider.anthropic =>
          data['role'] == 'assistant' &&
              const ['end_turn', 'stop_sequence'].contains(data['stop_reason']),
        Provider.openai => data['status'] == 'completed',
        _ =>
          data['choices'][0]['finish_reason'] == 'stop' &&
              data['choices'][0]['message']['role'] == 'assistant',
      };
      if (!complete) {
        throw ApiFailure.unavailable;
      }
      final String answer = switch (provider) {
        Provider.openai => [
          for (final msg in data['output'])
            if (msg['type'] == 'message' &&
                msg['role'] == 'assistant' &&
                msg['status'] == 'completed')
              for (final block in msg['content'])
                if (block['type'] == 'output_text') block['text'] as String,
        ].join(),
        Provider.anthropic => [
          for (final b in data['content'])
            if (b['type'] == 'text') b['text'] as String,
        ].join(),
        Provider.gemini => [
          for (final segment in data['candidates'][0]['content']['parts'])
            if ((segment['thought'] == null || segment['thought'] == false) &&
                segment['text'] is String)
              segment['text'] as String,
        ].join(),
        _ => data['choices'][0]['message']['content'] as String,
      };
      if (answer.trim().isEmpty || answer.contains(receipt)) {
        throw ApiFailure.unavailable;
      }
      return answer;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw ApiFailure.unavailable;
    }
  }
}
