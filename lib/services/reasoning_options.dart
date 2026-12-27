/// Explicit model IDs for native tool turns with thinking off.
/// A catalog entry or an OpenAI-compatible endpoint alone is insufficient.
const nativeToolModels = <String, Set<String>>{
  'deepseek': {'deepseek-flash', 'deepseek-v4-flash', 'deepseek-v4-pro'},
  'kimi': {'kimi-k2.6'},
  'openai': {'gpt-5.4', 'gpt-5.4-2026-03-05'},
  'qwen': {
    'qwen-plus',
    'qwen-flash',
    'qwen3.5-plus',
    'qwen3.5-flash',
    'qwen3.6-plus',
    'qwen3.6-flash',
  },
};

/// Explicit choices for text requests. The default omits the field altogether.
/// Only advertise levels that our native request verifier can reproduce.
List<String> reasoningLevels(String provider, String model) => switch ((
  provider,
  model,
)) {
  ('deepseek', 'deepseek-flash' || 'deepseek-v4-flash' || 'deepseek-v4-pro') =>
    const ['none', 'low', 'high', 'max'],
  ('qwen' || 'kimi', _) when nativeToolModels[provider]!.contains(model) =>
    const ['none'],
  ('openai', 'gpt-5.4' || 'gpt-5.4-2026-03-05') => const [
    'none',
    'low',
    'medium',
    'high',
    'xhigh',
  ],
  _ => const [],
};
