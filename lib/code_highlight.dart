// Syntax colouring for the code Scroll shows: Python object source, JSON
// (records, payloads, raw server answers) and SQL. A small tokenizer, not a
// parser: it never changes the text, only colours runs of it, so whatever
// it misreads still shows, uncoloured.

import 'package:flutter/material.dart';

enum CodeLanguage { python, json, sql, plain }

/// The language for a file name or hint ("x.py", "json", "query.sql").
CodeLanguage languageFor(String? nameOrHint) {
  final n = (nameOrHint ?? '').toLowerCase().trim();
  if (n == 'python' || n.endsWith('.py')) return CodeLanguage.python;
  if (n == 'json' || n.endsWith('.json')) return CodeLanguage.json;
  if (n == 'sql' || n.endsWith('.sql')) return CodeLanguage.sql;
  return CodeLanguage.plain;
}

/// What a run of text is.
enum TokenKind {
  plain,
  keyword,
  builtin,
  string,
  number,
  comment,
  key, // a JSON object key
  literal, // true/false/null, True/False/None
  decorator,
  function, // the name after def/class
  punctuation,
}

class CodeToken {
  final int start;
  final int end;
  final TokenKind kind;
  const CodeToken(this.start, this.end, this.kind);

  @override
  String toString() => '$kind[$start,$end)';
}

const _pythonKeywords = {
  'and', 'as', 'assert', 'async', 'await', 'break', 'class', 'continue', //
  'def', 'del', 'elif', 'else', 'except', 'finally', 'for', 'from',
  'global', 'if', 'import', 'in', 'is', 'lambda', 'nonlocal', 'not', 'or',
  'pass', 'raise', 'return', 'try', 'while', 'with', 'yield', 'match',
  'case',
};
const _pythonLiterals = {'True', 'False', 'None'};
const _pythonBuiltins = {
  'abs', 'all', 'any', 'bool', 'dict', 'enumerate', 'filter', 'float', //
  'int', 'isinstance', 'len', 'list', 'map', 'max', 'min', 'print',
  'range', 'round', 'set', 'sorted', 'str', 'sum', 'tuple', 'type', 'zip',
  'self', 'request', '_state_manager', '_logger',
};
const _sqlKeywords = {
  'select', 'from', 'where', 'and', 'or', 'not', 'in', 'is', 'null', //
  'like', 'between', 'order', 'by', 'group', 'having', 'limit', 'offset',
  'as', 'on', 'join', 'left', 'right', 'inner', 'outer', 'full', 'cross',
  'union', 'all', 'distinct', 'insert', 'into', 'values', 'update', 'set',
  'delete', 'create', 'table', 'drop', 'alter', 'index', 'with', 'case',
  'when', 'then', 'else', 'end', 'asc', 'desc', 'exists', 'true', 'false',
  'count', 'sum', 'avg', 'min', 'max', 'cast', 'coalesce',
};

final _number = RegExp(
  r'-?\b(?:0x[0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\b',
);
final _word = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');

/// Tokens covering the coloured parts of [code] (gaps are plain), in order
/// and never overlapping.
List<CodeToken> tokenize(String code, CodeLanguage language) {
  switch (language) {
    case CodeLanguage.python:
      return _python(code);
    case CodeLanguage.json:
      return _json(code);
    case CodeLanguage.sql:
      return _sql(code);
    case CodeLanguage.plain:
      return const [];
  }
}

/// The end of a quoted string starting at [i] (quote [q]), past the closing
/// quote, or at the end of the line when it isn't closed. Backslash escapes.
int _stringEnd(String s, int i, String q, {bool multiline = false}) {
  var j = i + q.length;
  while (j < s.length) {
    final c = s[j];
    if (c == '\\') {
      j += 2;
      continue;
    }
    if (s.startsWith(q, j)) return j + q.length;
    if (c == '\n' && !multiline) return j;
    j++;
  }
  return s.length;
}

List<CodeToken> _python(String s) {
  final out = <CodeToken>[];
  var i = 0;
  var afterDef = false;
  while (i < s.length) {
    final c = s[i];
    if (c == '#') {
      final end = s.indexOf('\n', i);
      final e = end < 0 ? s.length : end;
      out.add(CodeToken(i, e, TokenKind.comment));
      i = e;
      continue;
    }
    // Strings, with an optional prefix (f, r, b, rb, ...).
    final prefix = RegExp(r'[rRbBfFuU]{0,2}').matchAsPrefix(s, i);
    final p = prefix?.end ?? i;
    if (p < s.length &&
        (s[p] == '"' || s[p] == "'") &&
        (p == i || !_isWordChar(i > 0 ? s[i - 1] : ' '))) {
      final q = s.startsWith(s[p] * 3, p) ? s[p] * 3 : s[p];
      final e = _stringEnd(s, p, q, multiline: q.length == 3);
      out.add(CodeToken(i, e, TokenKind.string));
      i = e;
      continue;
    }
    if (c == '@' && (i == 0 || s[i - 1] == '\n' || s[i - 1] == ' ')) {
      final m = RegExp(r'@[\w.]+').matchAsPrefix(s, i);
      if (m != null) {
        out.add(CodeToken(i, m.end, TokenKind.decorator));
        i = m.end;
        continue;
      }
    }
    final w = _word.matchAsPrefix(s, i);
    if (w != null) {
      final text = w.group(0)!;
      if (afterDef) {
        out.add(CodeToken(i, w.end, TokenKind.function));
        afterDef = false;
      } else if (_pythonKeywords.contains(text)) {
        out.add(CodeToken(i, w.end, TokenKind.keyword));
        afterDef = text == 'def' || text == 'class';
      } else if (_pythonLiterals.contains(text)) {
        out.add(CodeToken(i, w.end, TokenKind.literal));
      } else if (_pythonBuiltins.contains(text)) {
        out.add(CodeToken(i, w.end, TokenKind.builtin));
      }
      i = w.end;
      continue;
    }
    final n = _number.matchAsPrefix(s, i);
    if (n != null && (i == 0 || !_isWordChar(s[i - 1]))) {
      out.add(CodeToken(i, n.end, TokenKind.number));
      i = n.end;
      continue;
    }
    i++;
  }
  return out;
}

bool _isWordChar(String c) => RegExp(r'\w').hasMatch(c);

List<CodeToken> _json(String s) {
  final out = <CodeToken>[];
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (c == '"') {
      final e = _stringEnd(s, i, '"');
      // A key is a string followed (after spaces) by a colon.
      var k = e;
      while (k < s.length && (s[k] == ' ' || s[k] == '\t')) {
        k++;
      }
      final isKey = k < s.length && s[k] == ':';
      out.add(CodeToken(i, e, isKey ? TokenKind.key : TokenKind.string));
      i = e;
      continue;
    }
    if ('{}[],:'.contains(c)) {
      out.add(CodeToken(i, i + 1, TokenKind.punctuation));
      i++;
      continue;
    }
    final w = _word.matchAsPrefix(s, i);
    if (w != null) {
      if (const {'true', 'false', 'null'}.contains(w.group(0))) {
        out.add(CodeToken(i, w.end, TokenKind.literal));
      }
      i = w.end;
      continue;
    }
    final n = _number.matchAsPrefix(s, i);
    if (n != null) {
      out.add(CodeToken(i, n.end, TokenKind.number));
      i = n.end;
      continue;
    }
    i++;
  }
  return out;
}

List<CodeToken> _sql(String s) {
  final out = <CodeToken>[];
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (s.startsWith('--', i)) {
      final end = s.indexOf('\n', i);
      final e = end < 0 ? s.length : end;
      out.add(CodeToken(i, e, TokenKind.comment));
      i = e;
      continue;
    }
    if (c == "'") {
      // SQL escapes a quote by doubling it.
      var j = i + 1;
      while (j < s.length) {
        if (s[j] == "'" && j + 1 < s.length && s[j + 1] == "'") {
          j += 2;
          continue;
        }
        if (s[j] == "'") {
          j++;
          break;
        }
        j++;
      }
      out.add(CodeToken(i, j, TokenKind.string));
      i = j;
      continue;
    }
    if (c == '"') {
      final e = _stringEnd(s, i, '"');
      out.add(CodeToken(i, e, TokenKind.key)); // a quoted identifier
      i = e;
      continue;
    }
    final w = _word.matchAsPrefix(s, i);
    if (w != null) {
      if (_sqlKeywords.contains(w.group(0)!.toLowerCase())) {
        out.add(CodeToken(i, w.end, TokenKind.keyword));
      }
      i = w.end;
      continue;
    }
    final n = _number.matchAsPrefix(s, i);
    if (n != null) {
      out.add(CodeToken(i, n.end, TokenKind.number));
      i = n.end;
      continue;
    }
    i++;
  }
  return out;
}

/// Colours for a dark background (Scroll's theme).
const codeColors = <TokenKind, Color>{
  TokenKind.keyword: Color(0xFFC792EA), // purple
  TokenKind.builtin: Color(0xFF82AAFF), // blue
  TokenKind.string: Color(0xFFC3E88D), // green
  TokenKind.number: Color(0xFFF78C6C), // orange
  TokenKind.comment: Color(0xFF6A737D), // grey
  TokenKind.key: Color(0xFF89DDFF), // cyan
  TokenKind.literal: Color(0xFFFF9CAC), // pink
  TokenKind.decorator: Color(0xFFFFCB6B), // yellow
  TokenKind.function: Color(0xFFFFCB6B), // yellow
  TokenKind.punctuation: Color(0xFF8A93A6), // dim
};

/// [code] as coloured spans; [base] is the style of plain text.
TextSpan highlightSpan(String code, CodeLanguage language, {TextStyle? base}) {
  final tokens = tokenize(code, language);
  if (tokens.isEmpty) return TextSpan(text: code, style: base);
  final children = <TextSpan>[];
  var at = 0;
  for (final t in tokens) {
    if (t.start > at) children.add(TextSpan(text: code.substring(at, t.start)));
    children.add(
      TextSpan(
        text: code.substring(t.start, t.end),
        style: TextStyle(
          color: codeColors[t.kind],
          fontStyle: t.kind == TokenKind.comment ? FontStyle.italic : null,
        ),
      ),
    );
    at = t.end;
  }
  if (at < code.length) children.add(TextSpan(text: code.substring(at)));
  return TextSpan(style: base, children: children);
}

/// Like [highlightSpan], with a dim line number before each line (the
/// numbers are part of the text, so a copy includes them).
TextSpan numberedSpan(
  String code,
  CodeLanguage language, {
  TextStyle? base,
  Color numberColor = const Color(0x55FFFFFF),
}) {
  final lineCount = '\n'.allMatches(code).length + 1;
  final width = '$lineCount'.length;
  final numberStyle = TextStyle(color: numberColor);
  final out = <TextSpan>[];
  var line = 1;
  out.add(TextSpan(text: '${'1'.padLeft(width)}  ', style: numberStyle));
  void emit(String text, TextStyle? style) {
    final parts = text.split('\n');
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) {
        line++;
        out.add(const TextSpan(text: '\n'));
        out.add(
          TextSpan(text: '${'$line'.padLeft(width)}  ', style: numberStyle),
        );
      }
      if (parts[i].isNotEmpty) out.add(TextSpan(text: parts[i], style: style));
    }
  }

  var at = 0;
  for (final t in tokenize(code, language)) {
    if (t.start > at) emit(code.substring(at, t.start), null);
    emit(
      code.substring(t.start, t.end),
      TextStyle(
        color: codeColors[t.kind],
        fontStyle: t.kind == TokenKind.comment ? FontStyle.italic : null,
      ),
    );
    at = t.end;
  }
  if (at < code.length) emit(code.substring(at), null);
  return TextSpan(style: base, children: out);
}

/// A line diff as spans: a +/- marker, a tinted background for added and
/// removed lines, and the code itself coloured. [lines] are (type, text)
/// with type 'add', 'remove' or anything else for an unchanged line.
TextSpan diffSpan(
  List<(String, String)> lines,
  CodeLanguage language, {
  TextStyle? base,
}) {
  const addTint = Color(0x2E4CAF50);
  const removeTint = Color(0x2EF44336);
  final out = <InlineSpan>[];
  for (final (type, line) in lines) {
    final tint = switch (type) {
      'add' => addTint,
      'remove' => removeTint,
      _ => null,
    };
    final marker = switch (type) {
      'add' => '+ ',
      'remove' => '- ',
      _ => '  ',
    };
    final code = highlightSpan(line, language);
    out.add(
      TextSpan(
        style: TextStyle(
          backgroundColor: tint,
          color: tint == null ? Colors.white54 : null,
        ),
        children: [
          TextSpan(
            text: marker,
            style: TextStyle(
              color: switch (type) {
                'add' => Colors.green[300],
                'remove' => Colors.red[300],
                _ => Colors.white24,
              },
              fontWeight: FontWeight.bold,
            ),
          ),
          code,
          const TextSpan(text: '\n'),
        ],
      ),
    );
  }
  return TextSpan(style: base, children: out);
}

/// Read-only, selectable, coloured code.
class CodeText extends StatelessWidget {
  final String code;
  final CodeLanguage language;
  final TextStyle? style;
  final int? maxLines;
  final int? minLines;
  final bool lineNumbers;

  const CodeText(
    this.code, {
    super.key,
    this.language = CodeLanguage.json,
    this.style,
    this.maxLines,
    this.minLines,
    this.lineNumbers = false,
  });

  @override
  Widget build(BuildContext context) {
    final base = const TextStyle(
      fontFamily: 'Menlo',
      fontSize: 12,
      height: 1.4,
    ).merge(style);
    return SelectableText.rich(
      lineNumbers
          ? numberedSpan(code, language, base: base)
          : highlightSpan(code, language, base: base),
      maxLines: maxLines,
      minLines: minLines,
    );
  }
}

/// A text controller that colours what is typed (for code editors). Large
/// texts (over [maxLength] characters) stay plain, to keep typing quick.
class CodeEditingController extends TextEditingController {
  CodeLanguage language;
  final int maxLength;

  CodeEditingController({
    super.text,
    this.language = CodeLanguage.python,
    this.maxLength = 200000,
  });

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final composing = value.composing;
    if (text.length > maxLength ||
        language == CodeLanguage.plain ||
        (withComposing && composing.isValid && !composing.isCollapsed)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return highlightSpan(text, language, base: style);
  }
}
