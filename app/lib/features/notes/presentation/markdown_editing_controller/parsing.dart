part of '../markdown_editing_controller.dart';

List<_Segment> _parse(String text) {
  final out = <_Segment>[];
  final lines = text.split('\n');
  var inCode = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trimLeft().startsWith('```')) {
      out.add(_Segment(line, 0, marker: true));
      if (i < lines.length - 1) out.add(const _Segment('\n', 0));
      inCode = !inCode;
      continue;
    }
    if (inCode) {
      out.add(_Segment(line, _kCode));
      if (i < lines.length - 1) out.add(const _Segment('\n', 0));
      continue;
    }

    // Heading
    final headingMatch = RegExp(r'^(#{1,6})(.*)$').firstMatch(line);
    if (headingMatch != null) {
      final hashes = headingMatch.group(1)!;
      final rest = headingMatch.group(2)!;
      if (rest.isEmpty || rest.startsWith(' ')) {
        out.add(_Segment(hashes, 0, marker: true));
        if (rest.startsWith(' ')) {
          out.add(const _Segment(' ', 0));
          out.addAll(
            _parseInline(
              rest.substring(1),
              baseFlags: _kHeading,
              headingLevel: hashes.length,
            ),
          );
        } else {
          out.addAll(
            _parseInline(
              rest,
              baseFlags: _kHeading,
              headingLevel: hashes.length,
            ),
          );
        }
        if (i < lines.length - 1) out.add(const _Segment('\n', 0));
        continue;
      }
    }

    // Blockquote
    if (line.startsWith('>')) {
      out.add(_Segment('>', 0, marker: true));
      out.addAll(_parseInline(line.substring(1), baseFlags: _kBlockquote));
      if (i < lines.length - 1) out.add(const _Segment('\n', 0));
      continue;
    }

    // Task checkbox
    final taskMatch = RegExp(r'^(\s*)([-*+])(\s+)(\[[ xX]\])(.*)$')
        .firstMatch(line);
    if (taskMatch != null) {
      out.add(_Segment(taskMatch.group(1)!, 0));
      out.add(_Segment(taskMatch.group(2)!, 0, marker: true));
      out.add(_Segment(taskMatch.group(3)!, 0));
      out.add(_Segment(taskMatch.group(4)!, 0, marker: true));
      out.addAll(_parseInline(taskMatch.group(5)!));
      if (i < lines.length - 1) out.add(const _Segment('\n', 0));
      continue;
    }

    // Bullet list
    final bulletMatch = RegExp(r'^(\s*)([-*+])(\s+)(.*)$').firstMatch(line);
    if (bulletMatch != null) {
      out.add(_Segment(bulletMatch.group(1)!, 0));
      out.add(_Segment(bulletMatch.group(2)!, 0, marker: true));
      out.add(_Segment(bulletMatch.group(3)!, 0));
      out.addAll(_parseInline(bulletMatch.group(4)!));
      if (i < lines.length - 1) out.add(const _Segment('\n', 0));
      continue;
    }

    // Numbered list
    final numMatch = RegExp(r'^(\s*)(\d+\.)(\s+)(.*)$').firstMatch(line);
    if (numMatch != null) {
      out.add(_Segment(numMatch.group(1)!, 0));
      out.add(_Segment(numMatch.group(2)!, 0, marker: true));
      out.add(_Segment(numMatch.group(3)!, 0));
      out.addAll(_parseInline(numMatch.group(4)!));
      if (i < lines.length - 1) out.add(const _Segment('\n', 0));
      continue;
    }

    out.addAll(_parseInline(line));
    if (i < lines.length - 1) out.add(const _Segment('\n', 0));
  }
  return out;
}

List<_Segment> _parseInline(
  String input, {
  int baseFlags = 0,
  int headingLevel = 0,
}) {
  final out = <_Segment>[];
  var i = 0;
  final n = input.length;
  while (i < n) {
    // Inline code
    if (input[i] == '`') {
      final close = input.indexOf('`', i + 1);
      if (close > i) {
        out.add(_Segment('`', 0, marker: true));
        out.add(_Segment(input.substring(i + 1, close), _kCode | baseFlags));
        out.add(_Segment('`', 0, marker: true));
        i = close + 1;
        continue;
      }
    }
    // Link
    if (input[i] == '[') {
      final closeBracket = input.indexOf(']', i + 1);
      if (closeBracket > i) {
        final openParen = closeBracket + 1 < n ? input[closeBracket + 1] : '';
        if (openParen == '(') {
          final closeParen = input.indexOf(')', closeBracket + 2);
          if (closeParen > closeBracket) {
            out.add(_Segment('[', 0, marker: true));
            out.addAll(
              _parseInline(
                input.substring(i + 1, closeBracket),
                baseFlags: _kLink | baseFlags,
              ),
            );
            out.add(_Segment(']', 0, marker: true));
            out.add(_Segment('(', 0, marker: true));
            out.add(
              _Segment(
                input.substring(closeBracket + 2, closeParen),
                0,
                marker: true,
              ),
            );
            out.add(_Segment(')', 0, marker: true));
            i = closeParen + 1;
            continue;
          }
        }
      }
    }
    // Bold-italic *** or ___
    if ((i + 2 < n || i + 2 == n - 1) &&
        (input.startsWith('***', i) || input.startsWith('___', i))) {
      final delim = input.substring(i, i + 3);
      final close = input.indexOf(delim, i + 3);
      if (close > i) {
        out.add(_Segment(delim, 0, marker: true));
        out.addAll(
          _parseInline(
            input.substring(i + 3, close),
            baseFlags: baseFlags | _kBold | _kItalic,
          ),
        );
        out.add(_Segment(delim, 0, marker: true));
        i = close + 3;
        continue;
      }
    }
    // Bold ** or __
    if (i + 1 < n && (input.startsWith('**', i) || input.startsWith('__', i))) {
      final delim = input.substring(i, i + 2);
      final close = input.indexOf(delim, i + 2);
      if (close > i) {
        out.add(_Segment(delim, 0, marker: true));
        out.addAll(
          _parseInline(
            input.substring(i + 2, close),
            baseFlags: baseFlags | _kBold,
          ),
        );
        out.add(_Segment(delim, 0, marker: true));
        i = close + 2;
        continue;
      }
    }
    // Strikethrough ~ (single) or ~~
    // Single-~ strike is checked before the ~~ branch.
    if (input[i] == '~') {
      final close = input.indexOf('~', i + 1);
      if (close > i + 1) {
        out.add(_Segment('~', 0, marker: true));
        out.addAll(
          _parseInline(
            input.substring(i + 1, close),
            baseFlags: baseFlags | _kStrike,
          ),
        );
        out.add(_Segment('~', 0, marker: true));
        i = close + 1;
        continue;
      }
    }
    // Strikethrough ~~
    if (i + 1 < n && input.startsWith('~~', i)) {
      final close = input.indexOf('~~', i + 2);
      if (close > i) {
        out.add(_Segment('~~', 0, marker: true));
        out.addAll(
          _parseInline(
            input.substring(i + 2, close),
            baseFlags: baseFlags | _kStrike,
          ),
        );
        out.add(_Segment('~~', 0, marker: true));
        i = close + 2;
        continue;
      }
    }
    // Bold * (single)
    if (input[i] == '*') {
      final close = input.indexOf('*', i + 1);
      if (close > i + 1) {
        out.add(_Segment('*', 0, marker: true));
        out.addAll(
          _parseInline(
            input.substring(i + 1, close),
            baseFlags: baseFlags | _kBold,
          ),
        );
        out.add(_Segment('*', 0, marker: true));
        i = close + 1;
        continue;
      }
    }
    // Italic _ (single)
    if (input[i] == '_') {
      final close = input.indexOf('_', i + 1);
      if (close > i + 1) {
        out.add(_Segment('_', 0, marker: true));
        out.addAll(
          _parseInline(
            input.substring(i + 1, close),
            baseFlags: baseFlags | _kItalic,
          ),
        );
        out.add(_Segment('_', 0, marker: true));
        i = close + 1;
        continue;
      }
    }
    // default char
    // accumulate plain text run until special char
    final start = i;
    while (i < n && !_isSpecial(input[i])) {
      i++;
    }
    if (i == start) i++; // progress
    final chunk = input.substring(start, i);
    if (chunk.isNotEmpty) {
      out.add(_Segment(chunk, baseFlags));
    }
  }
  // apply heading level to segments if needed
  if (headingLevel > 0) {
    for (var j = 0; j < out.length; j++) {
      final s = out[j];
      out[j] = _Segment(
        s.text,
        s.flags | _kHeading,
        marker: s.marker,
        headingLevel: headingLevel,
      );
    }
  }
  // baseFlags heading? already passed baseFlags includes _kHeading? In heading line we pass baseFlags _kHeading separately? We set baseFlags: _kHeading. But _parseInline doesn't add heading level except via headingLevel param default 0. We passed headingLevel. Good. But baseFlags includes _kHeading; segments get _kHeading flag. headingLevel set in this call only if headingLevel param >0. Good.
  return out;
}

bool _isSpecial(String c) {
  return c == '`' || c == '*' || c == '_' || c == '[' || c == '~';
}
