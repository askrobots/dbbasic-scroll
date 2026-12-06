import 'package:dbbasic_scroll/code_highlight.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The text of each token of [kind].
List<String> runs(String code, CodeLanguage lang, TokenKind kind) => [
  for (final t in tokenize(code, lang))
    if (t.kind == kind) code.substring(t.start, t.end),
];

void main() {
  const py = '''
"""Doc string."""
@cached
def POST(request):  # count up
    step = int(request.get("step", 1))
    if step > 0 and not False:
        return {'n': step, "x": None}
''';

  test('python: keywords, names, strings, numbers, comments', () {
    const l = CodeLanguage.python;
    expect(runs(py, l, TokenKind.keyword), [
      'def',
      'if',
      'and',
      'not',
      'return',
    ]);
    expect(runs(py, l, TokenKind.function), ['POST']);
    expect(runs(py, l, TokenKind.decorator), ['@cached']);
    expect(runs(py, l, TokenKind.comment), ['# count up']);
    expect(runs(py, l, TokenKind.string), [
      '"""Doc string."""',
      '"step"',
      "'n'",
      '"x"',
    ]);
    expect(runs(py, l, TokenKind.number), ['1', '0']);
    expect(runs(py, l, TokenKind.literal), ['False', 'None']);
    expect(runs(py, l, TokenKind.builtin), ['request', 'int', 'request']);
  });

  test('python: a # inside a string is not a comment; f-strings', () {
    const src = 'x = f"a #{b}" # real';
    expect(runs(src, CodeLanguage.python, TokenKind.string), ['f"a #{b}"']);
    expect(runs(src, CodeLanguage.python, TokenKind.comment), ['# real']);
  });

  test('json: keys apart from string values', () {
    const j =
        '{\n  "name": "a \\"b\\"",\n  "n": -1.5,\n  "ok": true,\n  "x": null\n}';
    const l = CodeLanguage.json;
    expect(runs(j, l, TokenKind.key), ['"name"', '"n"', '"ok"', '"x"']);
    expect(runs(j, l, TokenKind.string), ['"a \\"b\\""']);
    expect(runs(j, l, TokenKind.number), ['-1.5']);
    expect(runs(j, l, TokenKind.literal), ['true', 'null']);
  });

  test('sql: keywords any case, strings with doubled quotes, comments', () {
    const q = "SELECT name FROM notes where title = 'it''s' -- mine\nLIMIT 5";
    const l = CodeLanguage.sql;
    expect(runs(q, l, TokenKind.keyword), ['SELECT', 'FROM', 'where', 'LIMIT']);
    expect(runs(q, l, TokenKind.string), ["'it''s'"]);
    expect(runs(q, l, TokenKind.comment), ['-- mine']);
    expect(runs(q, l, TokenKind.number), ['5']);
  });

  test('colouring never changes the text', () {
    for (final (code, lang) in [
      (py, CodeLanguage.python),
      ('{"a": [1, 2, {"b": "c"}]}', CodeLanguage.json),
      ("select 'unclosed", CodeLanguage.sql),
      ('"unclosed', CodeLanguage.json),
    ]) {
      expect(highlightSpan(code, lang).toPlainText(), code);
    }
  });

  test('language from a file name or hint', () {
    expect(languageFor('objects/x.py'), CodeLanguage.python);
    expect(languageFor('schema.JSON'), CodeLanguage.json);
    expect(languageFor('sql'), CodeLanguage.sql);
    expect(languageFor('notes.txt'), CodeLanguage.plain);
  });

  testWidgets('the editor controller colours what is typed', (tester) async {
    final c = CodeEditingController(text: 'def f(): return 1');
    await tester.pumpWidget(
      MaterialApp(
        home: Material(child: TextField(controller: c)),
      ),
    );
    final span = c.buildTextSpan(
      context: tester.element(find.byType(TextField)),
      withComposing: false,
    );
    expect(span.toPlainText(), 'def f(): return 1');
    expect(span.children, isNotEmpty);
  });

  test('line numbers are added, dim, and the code is kept', () {
    final span = numberedSpan(
      'def f():\n    """a\nb"""\n',
      CodeLanguage.python,
    );
    expect(span.toPlainText(), '1  def f():\n2      """a\n3  b"""\n4  ');
  });

  test('a diff keeps markers and text, tints changed lines', () {
    final span = diffSpan([
      ('same', 'def f():'),
      ('remove', '    return 1'),
      ('add', '    return 2'),
    ], CodeLanguage.python);
    expect(span.toPlainText(), '  def f():\n-     return 1\n+     return 2\n');
    final lines = span.children!.cast<TextSpan>();
    expect(lines[0].style!.backgroundColor, isNull);
    expect(lines[1].style!.backgroundColor, isNotNull);
    expect(lines[2].style!.backgroundColor, isNotNull);
  });
}
