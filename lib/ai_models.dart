import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Models offered in Scroll's pickers, as the server names them
/// (`service:model`). The server calls the provider with the caller's own
/// stored key for that service, so a model only works once that key is set
/// (Settings › Server keys). Any other id can be typed in.
///
/// '' means "the server's default" (its DBBASIC_AI_DEFAULT_MODEL, else
/// anthropic:claude-haiku-5-5): nothing is sent, so the server decides.
const aiServerDefault = '';

class AiModelChoice {
  final String id;
  final String label;
  const AiModelChoice(this.id, this.label);
}

const aiModelChoices = [
  AiModelChoice(aiServerDefault, 'Server default'),
  AiModelChoice(
    'anthropic:claude-haiku-5-5',
    'Claude Haiku 5.5 (fast, cheapest)',
  ),
  AiModelChoice('anthropic:claude-sonnet-5-5', 'Claude Sonnet 5.5'),
  AiModelChoice('anthropic:claude-opus-5-5', 'Claude Opus 5.5'),
  AiModelChoice(
    'anthropic:claude-fable-5-2',
    'Claude Fable 5.2 (most capable)',
  ),
  AiModelChoice('openai:gpt-5-mini', 'OpenAI gpt-5-mini'),
  AiModelChoice('openai:gpt-5.6-luna', 'OpenAI gpt-5.6-luna'),
  AiModelChoice('openai:gpt-5.6-terra', 'OpenAI gpt-5.6-terra'),
  AiModelChoice('openai:gpt-5.6-sol', 'OpenAI gpt-5.6-sol'),
];

/// The label for a model id; an id not in the list shows as itself.
String aiModelLabel(String id) {
  for (final c in aiModelChoices) {
    if (c.id == id) return c.label;
  }
  return id;
}

/// Effort levels the server accepts. '' = the server's default, which is
/// low for conversation and high when the chat may write object source.
const aiEffortLevels = ['', 'low', 'medium', 'high', 'xhigh', 'max'];

String aiEffortLabel(String effort) =>
    effort.isEmpty ? 'Effort: server default' : 'Effort: $effort';

/// Whether the server passes effort on for this model. It sends it to
/// Anthropic models only (OpenAI has a different knob it manages itself);
/// with the server's default model, that is Anthropic unless the
/// operator changed it.
bool aiEffortApplies(String model) =>
    model.isEmpty || model.startsWith('anthropic:');

/// Why a typed model id won't be accepted, or null when it's fine. The
/// server wants `service:model` with service anthropic or openai.
String? aiModelProblem(String id) {
  final t = id.trim();
  if (t.isEmpty) return null;
  final i = t.indexOf(':');
  if (i <= 0 || i == t.length - 1) {
    return 'Use service:model, like anthropic:claude-haiku-5-5';
  }
  final service = t.substring(0, i);
  if (service != 'anthropic' && service != 'openai') {
    return 'The server knows anthropic and openai';
  }
  return null;
}

/// The model and effort this Mac last chose, used by every AI feature in
/// Scroll (chat, AI Fill, generate object). The chat also keeps them in
/// the server's shell_preferences record, shared with the web shell.
class AiPrefs {
  static const _modelKey = 'ai_model';
  static const _effortKey = 'ai_effort';

  static Future<({String model, String effort})> load() async {
    final p = await SharedPreferences.getInstance();
    return (
      model: p.getString(_modelKey) ?? aiServerDefault,
      effort: p.getString(_effortKey) ?? '',
    );
  }

  static Future<void> save({String? model, String? effort}) async {
    final p = await SharedPreferences.getInstance();
    if (model != null) await p.setString(_modelKey, model);
    if (effort != null) await p.setString(_effortKey, effort);
  }
}

/// The JSON object in a model's reply. Models are asked for JSON only, but
/// may still wrap it in a ```json fence or add a sentence around it; take
/// the outermost {...}. Null when there is none or it doesn't parse.
Map<String, dynamic>? jsonObjectInReply(String? reply) {
  if (reply == null) return null;
  final start = reply.indexOf('{');
  final end = reply.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final v = jsonDecode(reply.substring(start, end + 1));
    return v is Map ? Map<String, dynamic>.from(v) : null;
  } catch (_) {
    return null;
  }
}

/// A chat failure in words: the server's error text, or what's missing.
String aiFailure(Map<String, dynamic> result) {
  final status = result['status'];
  final body = result['body'];
  final serverText = body is Map && body['error'] != null
      ? body['error'].toString()
      : null;
  if (serverText != null) {
    return '$serverText (HTTP $status)${aiKeyHint(serverText)}';
  }
  return result['error']?.toString() ?? 'HTTP ${status ?? '?'}';
}

/// Where to fix a missing provider key, when the server says one is missing.
String aiKeyHint(String serverText) => serverText.contains('key stored')
    ? ' Add the key in Scroll under Settings › Server AI Keys.'
    : '';
