/// Explicit choices for text requests. The default omits the field altogether.
/// Only advertise levels that our native request verifier can reproduce.
List<String> reasoningLevels(String provider, String model) => switch ((
  provider,
  model,
)) {
  ('deepseek', 'deepseek-flash' || 'deepseek-v4-flash' || 'deepseek-v4-pro') =>
    const ['none', 'low', 'high', 'max'],
  ('openai', 'gpt-5.4' || 'gpt-5.4-2026-03-05') => const [
    'none',
    'low',
    'medium',
    'high',
    'xhigh',
  ],
  _ => const [],
};
