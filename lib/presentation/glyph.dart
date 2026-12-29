import 'package:flutter/material.dart';

// Lucide 1.96.0, 72 px per square, stroke 1.85. Keep in atlas order.
const _actions = <IconData>[
  Icons.menu_rounded, // panel-left
  Icons.add_comment_outlined, // square-pen
  Icons.assignment_outlined, // clipboard-list
  Icons.calendar_month_outlined, // calendar-days
  Icons.hub_outlined, // blocks
  Icons.chat_bubble_outline, // message-square
  Icons.settings_outlined, // settings
  Icons.science_outlined, // flask-conical
  Icons.menu_book_rounded, // book-open
  Icons.layers_outlined, // layers
  Icons.tune, // sliders-horizontal
  Icons.school_outlined, // graduation-cap
  Icons.history_rounded, // history
  Icons.phonelink_ring_outlined, // smartphone
  Icons.search_rounded, // search
  Icons.view_list_outlined, // list-filter
  Icons.unfold_more_rounded, // chevrons-up-down
  Icons.check_rounded, // check
  Icons.forum_outlined, // messages-square
  Icons.chevron_right_rounded, // chevron-right
  Icons.add_rounded, // plus
  Icons.link, // link
  Icons.schedule, // clock-3
  Icons.edit_note_rounded, // notebook-pen
  Icons.info_outline, // info
  Icons.auto_awesome_outlined, // sparkles
  Icons.close_rounded, // x
  Icons.lock_outline, // lock-keyhole
  Icons.list_alt, // list-checks
  Icons.refresh, // refresh-cw
  Icons.build_outlined, // wrench
  Icons.palette_outlined, // palette
  Icons.dark_mode_outlined, // moon
  Icons.light_mode_outlined, // sun
  Icons.more_horiz, // ellipsis
  Icons.arrow_forward, // arrow-right
  Icons.copy_rounded, // copy
  Icons.format_quote_rounded, // quote
  Icons.edit_outlined, // pen-line
  Icons.call_split_rounded, // git-branch
  Icons.fact_check_outlined, // clipboard-check
  Icons.bookmarks_outlined, // book-marked
  Icons.travel_explore, // globe
  Icons.description_outlined, // file-text
  Icons.account_tree_outlined, // workflow
  Icons.psychology_outlined, // brain-circuit
  Icons.playlist_play, // list-check
  Icons.swap_horiz_rounded, // split
];

// Lobe Icons 1.107.0, 96 px per square, color variant when available.
const _brands = {
  'deepseek': 0, // deepseek
  'qwen': 1, // qwen
  'bailianPlan': 2, // bailian
  'kimi': 3, // kimi
  'zhipu': 4, // zhipu
  'zhipuCoding': 4, // zhipu
  'siliconFlow': 5, // siliconcloud
  'ark': 6, // volcengine
  'arkCoding': 6, // volcengine
  'arkAgent': 6, // volcengine
  'minimax': 7, // minimax
  'stepFun': 8, // stepfun
  'hunyuan': 9, // hunyuan
  'qianfan': 10, // baiducloud
  'openRouter': 11, // openrouter
  'openCodeGo': 12, // opencode
  'anthropic': 13, // anthropic
  'gemini': 14, // gemini
  'openai': 15, // openai
  'xai': 16, // xai
  'mistral': 17, // mistral
  'groq': 18, // groq
  'cloudflare': 19, // cloudflare
};

class Glyph extends StatelessWidget {
  const Glyph(this.icon, {this.size, this.color, super.key});
  final IconData icon;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final tint = color ?? theme.color;
    final opacity = theme.opacity ?? 1;
    final fallback = Icon(icon, color: color, size: size);
    final index = _actions.indexOf(icon);
    if (index < 0) return fallback;
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: _tile(
        'lucide',
        index,
        _actions.length,
        size ?? theme.size ?? 22,
        fallback,
        tint?.withValues(alpha: tint.a * opacity),
      ),
    );
  }
}

Widget brandLogo(String provider, Widget fallback) {
  final index = _brands[provider];
  if (index == null) return fallback;
  return _tile('providers', index, 20, 26, fallback);
}

// BoxFit.cover chooses one square source rectangle from the horizontal strip.
Widget _tile(
  String name,
  int index,
  int count,
  double size,
  Widget fallback, [
  Color? color,
]) => Image.asset(
  'assets/$name.png',
  width: size,
  height: size,
  fit: BoxFit.cover,
  alignment: Alignment(2 * index / (count - 1) - 1, 0),
  color: color,
  excludeFromSemantics: true,
  errorBuilder: (_, _, _) => fallback,
);
