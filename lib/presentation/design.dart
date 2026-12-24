import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../contracts/campus.dart' show Campus, StudyTask;

bool dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
Color ink(BuildContext c) => dark(c) ? Colors.white : const Color(0xff20212a);
Color muted(BuildContext c) =>
    dark(c) ? const Color(0xffb1b0b9) : const Color(0xff686875);
Color accent(BuildContext c) =>
    dark(c) ? const Color(0xffbfb0ff) : const Color(0xff5744cd);
Color paper(BuildContext c) => dark(c) ? const Color(0xff171719) : Colors.white;
Color line(BuildContext c) => ink(c).withValues(alpha: .09);
String two(int n) => n.toString().padLeft(2, '0');
String deadline(StudyTask t) {
  final d = t.due?.toLocal();
  if (d == null) return '截止时间未知';
  final now = DateTime.now();
  final day = DateUtils.isSameDay(now, d)
      ? '今天'
      : DateUtils.isSameDay(DateTime(now.year, now.month, now.day + 1), d)
      ? '明天'
      : '${d.month}/${d.day}';
  return '${d.isBefore(now) ? "已过期 · " : ""}$day ${two(d.hour)}:${two(d.minute)}';
}

class Glass extends StatelessWidget {
  const Glass(this.child, {this.radius = 0, super.key});
  final Widget child;
  final double radius;
  @override
  Widget build(BuildContext c) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: paper(c).withValues(alpha: dark(c) ? 0.74 : .76),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: line(c)),
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    ),
  );
}

const panelRadius = 20.0;
const pageInset = 16.0;
const rowTitle = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);

class Mark extends StatelessWidget {
  const Mark(this.size, {super.key});
  final double size;
  @override
  Widget build(BuildContext c) =>
      CustomPaint(size: Size.square(size), painter: _Book(accent(c)));
}

class _Book extends CustomPainter {
  _Book(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    final paint = Paint()..color = color;
    final cover = Path()
      ..moveTo(5, 25)
      ..quadraticBezierTo(27, 22, 47, 36)
      ..lineTo(47, 87)
      ..quadraticBezierTo(27, 74, 5, 76)
      ..close();
    canvas.drawPath(cover, paint);
    canvas.drawPath(
      Path()
        ..moveTo(53, 39)
        ..quadraticBezierTo(72, 24, 95, 25)
        ..lineTo(95, 76)
        ..quadraticBezierTo(72, 74, 53, 87)
        ..close(),
      paint..color = color.withValues(alpha: .68),
    );
    canvas.drawPath(
      Path()
        ..moveTo(53, 30)
        ..quadraticBezierTo(67, 11, 83, 8)
        ..lineTo(83, 20)
        ..quadraticBezierTo(66, 22, 53, 33)
        ..close(),
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(_Book old) => old.color != color;
}

class CampusIcon extends StatelessWidget {
  const CampusIcon(this.campus, {super.key});
  final Campus campus;
  @override
  Widget build(BuildContext c) {
    final color = [
      const Color(0xff487cef),
      const Color(0xffdf8233),
      const Color(0xff1fa886),
    ][campus.index];
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(
        [
          Icons.science_outlined,
          Icons.menu_book_rounded,
          Icons.layers_outlined,
        ][campus.index],
        color: color,
      ),
    );
  }
}

class TaskRow extends StatelessWidget {
  const TaskRow(this.task, this.onTap, {super.key});
  final StudyTask task;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext c) {
    final due = task.due?.toLocal();
    final now = DateTime.now();
    final late = due != null && due.isBefore(now);
    final urgent = late || DateUtils.isSameDay(due, now);
    final color = late
        ? Theme.of(c).colorScheme.error
        : due == null
        ? muted(c)
        : accent(c);
    final badge = Container(
      padding: EdgeInsets.symmetric(horizontal: urgent ? 8 : 0, vertical: 4),
      decoration: BoxDecoration(
        color: urgent ? color.withValues(alpha: .11) : null,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        deadline(task),
        style: TextStyle(
          color: color,
          fontSize: 13,
          fontWeight: urgent ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: pageInset,
          vertical: 14,
        ),
        child: Row(
          children: [
            CampusIcon(task.campus),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(task.title, style: rowTitle),
                      badge,
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${task.course} · ${task.campus.label}',
                    style: TextStyle(fontSize: 13, color: muted(c)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
