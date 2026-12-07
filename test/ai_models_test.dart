import 'package:dbbasic_scroll/ai_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('model choices are current and well formed', () {
    final ids = [for (final c in aiModelChoices) c.id];
    expect(ids.first, aiServerDefault);
    expect(ids, contains('anthropic:claude-haiku-5-5'));
    expect(ids, contains('anthropic:claude-opus-5-5'));
    for (final id in ids.skip(1)) {
      expect(aiModelProblem(id), isNull, reason: id);
      expect(id, isNot(matches(RegExp(r'-\d{8}$'))), reason: 'no date suffix');
    }
    expect(ids, isNot(contains('anthropic:claude-haiku-4-5')));
  });

  test('typed model ids are checked like the server checks them', () {
    expect(aiModelProblem('claude-opus-5-5'), isNotNull);
    expect(aiModelProblem('google:gemini'), isNotNull);
    expect(aiModelProblem('anthropic:'), isNotNull);
    expect(aiModelProblem('openai:gpt-5-mini'), isNull);
    expect(aiModelLabel('anthropic:claude-x'), 'anthropic:claude-x');
  });

  test('effort goes to Anthropic models only', () {
    expect(aiEffortApplies(''), isTrue);
    expect(aiEffortApplies('anthropic:claude-sonnet-5-5'), isTrue);
    expect(aiEffortApplies('openai:gpt-5-mini'), isFalse);
    expect(aiEffortLevels, ['', 'low', 'medium', 'high', 'xhigh', 'max']);
  });

  test('the JSON object is found in a fenced or chatty reply', () {
    expect(jsonObjectInReply('{"a": 1}'), {'a': 1});
    expect(jsonObjectInReply('```json\n{"name": "x", "code": "y"}\n```'), {
      'name': 'x',
      'code': 'y',
    });
    expect(jsonObjectInReply('Here it is: {"a": {"b": 2}} done'), {
      'a': {'b': 2},
    });
    expect(jsonObjectInReply('no json'), isNull);
    expect(jsonObjectInReply('{broken'), isNull);
    expect(jsonObjectInReply(null), isNull);
  });

  test('failures carry the server text', () {
    expect(
      aiFailure({
        'status': 400,
        'body': {'error': 'No anthropic key stored. Set one with ...'},
      }),
      'No anthropic key stored. Set one with ... (HTTP 400) '
      'Add the key in Scroll under Settings › Server AI Keys.',
    );
    expect(aiFailure({'error': 'timeout'}), 'timeout');
  });
}
