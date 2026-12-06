// The live object screen: an object's source, its current state and its
// recent logs side by side, kept up to date while the screen is open, with a
// "Try it" bar to call a method and watch what it changes.
//
// The server has no push for one object yet, so this polls: metadata every
// time (cheap; its log_count and version_count say whether logs or source
// need fetching), state every time. 2 s while things change, slower when
// quiet or in the background, and nothing once the screen closes.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'api.dart';
import 'code_highlight.dart';
import 'live_object.dart';

class LiveObjectView extends StatefulWidget {
  final String objectId;

  /// Opens the source editor (owned by the object workspace); null hides
  /// the Edit button.
  final VoidCallback? onEditSource;

  /// Bumped by the workspace after a source save, to refetch at once.
  final int sourceRevision;

  const LiveObjectView({
    super.key,
    required this.objectId,
    this.onEditSource,
    this.sourceRevision = 0,
  });

  @override
  State<LiveObjectView> createState() => _LiveObjectViewState();
}

class _LiveObjectViewState extends State<LiveObjectView>
    with WidgetsBindingObserver {
  String? _source;
  Map<String, dynamic>? _state;
  List<Map<String, dynamic>> _logs = [];
  bool _logsTruncated = false;

  /// Log archives the server skipped because it couldn't read them.
  List<String> _logsUnreadable = const [];
  Object? _versionCount;
  Object? _logCount;

  /// Whether the server has the newest-first log read (?logs=true&tail=N);
  /// null until the first try. With it, new lines are spotted by the newest
  /// entry's id and metadata (which counts every log file) is read only
  /// every few looks, to catch source changes.
  bool? _tailRead;
  Object? _newestLogId;
  int _looks = 0;
  String? _problem;
  DateTime? _checkedAt;

  Set<String> _flashKeys = {};
  Set<String> _newLogs = {};
  Timer? _flashTimer;

  Timer? _timer;
  bool _focused = true;
  int _quietPolls = 0;
  bool _polling = false;

  String _method = 'GET';
  final _payload = CodeEditingController(
    text: '{}',
    language: CodeLanguage.json,
  );

  /// Form values for the inputs read from the method's source, by name.
  final Map<String, String> _formValues = {};
  bool _running = false;
  Map<String, dynamic>? _lastRun;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poll(initial: true);
  }

  @override
  void didUpdateWidget(LiveObjectView old) {
    super.didUpdateWidget(old);
    if (old.objectId != widget.objectId) {
      _timer?.cancel();
      setState(() {
        _source = null;
        _state = null;
        _logs = [];
        _versionCount = null;
        _logCount = null;
        _tailRead = null;
        _newestLogId = null;
        _looks = 0;
        _lastRun = null;
        _problem = null;
        _method = 'GET';
        _formValues.clear();
        _payload.text = '{}';
      });
      _poll(initial: true);
    } else if (old.sourceRevision != widget.sourceRevision) {
      _versionCount = null; // forces a source fetch on the next look
      _lookNow();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _flashTimer?.cancel();
    _payload.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final focused = state == AppLifecycleState.resumed;
    if (focused == _focused) return;
    setState(() => _focused = focused);
    if (focused) _lookNow();
  }

  void _lookNow() {
    _timer?.cancel();
    _quietPolls = 0;
    _poll();
  }

  void _schedule() {
    _timer?.cancel();
    if (!mounted) return;
    _timer = Timer(
      pollInterval(quietPolls: _quietPolls, focused: _focused),
      _poll,
    );
  }

  Future<void> _poll({bool initial = false}) async {
    if (_polling) return;
    _polling = true;
    final id = widget.objectId;
    final api = ScrollAPI();
    try {
      _looks++;
      final readMeta =
          initial ||
          _tailRead != true ||
          _source == null ||
          _versionCount == null || // after a save: refetch the source now
          _looks % 5 == 0;
      final meta = readMeta
          ? await api.getAdminObjectMetadata(id)
          : <String, dynamic>{'version_count': _versionCount};
      if (!mounted || id != widget.objectId) return;
      if (meta == null) {
        setState(() {
          _problem =
              api.lastError ?? "Can't read this object's details right now.";
          _checkedAt = DateTime.now();
        });
        return;
      }
      var changed = false;

      final versions = meta['version_count'] ?? meta['last_modified'];
      if (_source == null || versions != _versionCount) {
        final source = await api.getAdminObjectSource(id);
        if (!mounted || id != widget.objectId) return;
        if (source != null && source != _source) {
          changed = !initial;
          _source = source;
          final methods = objectMethods(source);
          if (!methods.contains(_method)) _method = methods.first;
        }
        _versionCount = versions;
      }

      final state = await api.getAdminObjectState(id) ?? const {};
      if (!mounted || id != widget.objectId) return;
      final keys = changedStateKeys(_state, state);
      if (keys.isNotEmpty) changed = true;

      final logCount = meta['log_count'];
      var logs = _logs;
      var newIds = <String>{};
      var truncated = _logsTruncated;
      Map<String, dynamic>? tail;
      if (_tailRead != false) {
        tail = await api.getAdminObjectLogTail(id);
        if (!mounted || id != widget.objectId) return;
        final supported =
            tail != null && tail['_status'] == 200 && tail.containsKey('order');
        if (_tailRead == null && tail != null) _tailRead = supported;
        if (!supported) tail = null;
      }
      if (tail != null) {
        final skipped = tail['unreadable_files'];
        _logsUnreadable = [
          for (final f in skipped is List ? skipped : const [])
            f is Map ? '${f['file'] ?? f['name'] ?? f}' : '$f',
        ];
        final newest = tail['newest_entry_id'];
        if (newest != _newestLogId || _logs.isEmpty) {
          final raw = tail['logs'] is List ? tail['logs'] as List : const [];
          logs = raw.whereType<Map>().map(Map<String, dynamic>.from).toList();
          truncated = false;
          if (_newestLogId != null) newIds = newLogIds(_logs, logs);
          if (newIds.isNotEmpty) changed = true;
          _newestLogId = newest;
        }
      } else if (logCount != _logCount) {
        final count = logCount is num ? logCount.toInt() : maxLogRead;
        final raw = await api.getAdminObjectLogs(
          id,
          limit: count.clamp(1, maxLogRead),
        );
        if (!mounted || id != widget.objectId) return;
        final all = raw.whereType<Map>().map(Map<String, dynamic>.from);
        final tail = all.toList();
        logs = tail.length > 50 ? tail.sublist(tail.length - 50) : tail;
        truncated = count > maxLogRead;
        if (_logCount != null) newIds = newLogIds(_logs, logs);
        if (newIds.isNotEmpty) changed = true;
        _logCount = logCount;
      }

      setState(() {
        _problem = null;
        _checkedAt = DateTime.now();
        _state = Map<String, dynamic>.from(state);
        _logs = logs;
        _logsTruncated = truncated;
        if (keys.isNotEmpty || newIds.isNotEmpty) {
          _flashKeys = keys;
          _newLogs = newIds;
          _flashTimer?.cancel();
          _flashTimer = Timer(const Duration(seconds: 2), () {
            if (mounted) {
              setState(() {
                _flashKeys = {};
                _newLogs = {};
              });
            }
          });
        }
      });
      _quietPolls = changed ? 0 : _quietPolls + 1;
    } finally {
      _polling = false;
      if (mounted && id == widget.objectId) _schedule();
    }
  }

  Future<void> _run() async {
    Map<String, dynamic> payload;
    try {
      final text = _payload.text.trim();
      final decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
      if (decoded is! Map) throw const FormatException('not an object');
      payload = Map<String, dynamic>.from(decoded);
    } catch (_) {
      setState(
        () => _lastRun = {
          'problem':
              'The input must be a JSON object, like {"step": 2}. '
              'Leave it as {} to send nothing.',
        },
      );
      return;
    }
    setState(() {
      _running = true;
      _lastRun = null;
    });
    final result = await ScrollAPI().executeAdminObject(
      widget.objectId,
      method: _method,
      payload: payload,
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _lastRun = {...result, 'ran': _method};
    });
    _lookNow(); // show what the call changed right away
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tryItBar(context),
        if (methodInputs(_source, _method) case final inputs
            when inputs.isNotEmpty)
          // Keyed by object and method so fields start empty after a switch.
          KeyedSubtree(
            key: ValueKey('form-${widget.objectId}-$_method'),
            child: _inputForm(context, inputs),
          ),
        if (_lastRun != null) _runResult(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
          child: _liveLine(),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final panes = [
                _pane(
                  context,
                  'Source',
                  Icons.code,
                  _sourcePane(),
                  trailing: widget.onEditSource == null
                      ? null
                      : TextButton.icon(
                          onPressed: widget.onEditSource,
                          icon: const Icon(Icons.edit, size: 14),
                          label: const Text('Edit'),
                        ),
                ),
                _pane(context, 'State', Icons.data_object, _statePane()),
                _pane(context, 'Logs', Icons.receipt_long, _logsPane()),
              ];
              if (c.maxWidth < 900) {
                return ListView(
                  children: [
                    for (final p in panes) SizedBox(height: 360, child: p),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 5, child: panes[0]),
                  const SizedBox(width: 10),
                  Expanded(flex: 3, child: panes[1]),
                  const SizedBox(width: 10),
                  Expanded(flex: 4, child: panes[2]),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _liveLine() {
    final at = _checkedAt;
    final when = at == null
        ? 'loading…'
        : 'checked ${at.hour.toString().padLeft(2, '0')}:'
              '${at.minute.toString().padLeft(2, '0')}:'
              '${at.second.toString().padLeft(2, '0')}';
    final every = pollInterval(
      quietPolls: _quietPolls,
      focused: _focused,
    ).inSeconds;
    return Row(
      children: [
        Icon(
          Icons.circle,
          size: 8,
          color: _problem != null
              ? Colors.redAccent
              : (_focused ? Colors.greenAccent : Colors.white38),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            _problem ??
                'Live · $when · looks again every $every s'
                    '${_focused ? '' : ' (window in background)'}',
            key: const Key('live-object-status'),
            style: TextStyle(
              fontSize: 11,
              color: _problem != null ? Colors.redAccent : Colors.white54,
            ),
          ),
        ),
      ],
    );
  }

  Widget _tryItBar(BuildContext context) {
    final methods = objectMethods(_source);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: Row(
        children: [
          const Text(
            'Try it',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 12),
          DropdownButton<String>(
            key: const Key('live-object-method'),
            value: methods.contains(_method) ? _method : methods.first,
            isDense: true,
            underline: const SizedBox.shrink(),
            items: [
              for (final m in methods)
                DropdownMenuItem(
                  value: m,
                  child: Text(
                    m,
                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
                  ),
                ),
            ],
            onChanged: (m) => setState(() {
              if (m == null || m == _method) return;
              _method = m;
              _formValues.clear();
              _payload.text = '{}';
            }),
          ),
          if (otherMethods(_source) case final others
              when others.isNotEmpty) ...[
            const SizedBox(width: 4),
            Tooltip(
              message:
                  'Also defines ${others.join(', ')}. The server runs only '
                  'GET, POST, PUT and DELETE from here; other methods run '
                  'from the daemon (scheduled tasks) or other objects.',
              child: const Icon(
                Icons.info_outline,
                size: 16,
                color: Colors.white38,
              ),
            ),
          ],
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              key: const Key('live-object-payload'),
              controller: _payload,
              style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Input (JSON)',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _run(),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            key: const Key('live-object-run'),
            onPressed: _running ? null : _run,
            icon: _running
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow, size: 16),
            label: Text('Run $_method'),
          ),
        ],
      ),
    );
  }

  /// A field per input the method reads; editing one rewrites the JSON box
  /// (the JSON stays editable for anything the scan missed).
  Widget _inputForm(BuildContext context, List<MethodInput> inputs) {
    void changed(String name, String value) {
      setState(() {
        _formValues[name] = value;
        _payload.text = jsonEncode(formPayload(inputs, _formValues));
      });
    }

    return Container(
      key: const Key('live-object-form'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final input in inputs)
                if (input.type == 'boolean')
                  SizedBox(
                    width: 200,
                    child: DropdownButtonFormField<String>(
                      key: Key('live-input-${input.name}'),
                      initialValue: _formValues[input.name] ?? '',
                      isDense: true,
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: input.name,
                        border: const OutlineInputBorder(),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text(
                            'default (${input.defaultValue == true ? 'yes' : 'no'})',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const DropdownMenuItem(
                          value: 'true',
                          child: Text('yes', style: TextStyle(fontSize: 12)),
                        ),
                        const DropdownMenuItem(
                          value: 'false',
                          child: Text('no', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                      onChanged: (v) => changed(input.name, v ?? ''),
                    ),
                  )
                else
                  SizedBox(
                    width: 200,
                    child: TextFormField(
                      key: Key('live-input-${input.name}'),
                      initialValue: _formValues[input.name] ?? '',
                      keyboardType:
                          input.type == 'integer' || input.type == 'number'
                          ? TextInputType.number
                          : TextInputType.text,
                      style: const TextStyle(fontSize: 12),
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: '${input.name}${input.required ? ' *' : ''}',
                        hintText: input.defaultValue == null
                            ? (input.required ? 'required' : 'optional')
                            : 'default ${input.defaultValue}',
                        helperText: input.type == 'text' ? null : input.type,
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (v) => changed(input.name, v),
                    ),
                  ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Fields read from the source: a guess, not a contract. Edit the '
            'JSON above for anything this missed.',
            style: TextStyle(fontSize: 11, color: Colors.white38),
          ),
        ],
      ),
    );
  }

  Widget _runResult(BuildContext context) {
    final run = _lastRun!;
    final problem = run['problem'];
    final status = run['status'];
    final ok = problem == null && status is int && status < 400;
    final body = run['body'];
    String text;
    if (problem != null) {
      text = '$problem';
    } else if (status == null || status == 0) {
      text = "Couldn't reach the server. Nothing was run.";
    } else if (!ok) {
      text = requestFailure({'status': status, 'body': body});
    } else {
      text = _short(body);
    }
    return Container(
      key: const Key('live-object-result'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: (ok ? Colors.green : Colors.redAccent).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: (ok ? Colors.green : Colors.redAccent).withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.error_outline,
            size: 16,
            color: ok ? Colors.green : Colors.redAccent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText.rich(
              TextSpan(
                style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
                children: [
                  if (ok)
                    TextSpan(
                      text: '${run['ran'] ?? _method} returned ',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ok && body is! String
                      ? highlightSpan(text, CodeLanguage.json)
                      : TextSpan(text: text),
                ],
              ),
              minLines: 1,
              maxLines: 6,
            ),
          ),
        ],
      ),
    );
  }

  String _short(Object? body) {
    final text = body is String
        ? body
        : const JsonEncoder.withIndent('  ').convert(body);
    return text.length > 1200 ? '${text.substring(0, 1200)}…' : text;
  }

  Widget _pane(
    BuildContext context,
    String title,
    IconData icon,
    Widget child, {
    Widget? trailing,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.36),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
            child: Row(
              children: [
                Icon(icon, size: 15, color: Colors.white54),
                const SizedBox(width: 6),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                ?trailing,
              ],
            ),
          ),
          const Divider(height: 1, color: Colors.white10),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _sourcePane() {
    final source = _source;
    if (source == null) {
      return const Center(child: CircularProgressIndicator());
    }
    // Long lines scroll sideways rather than wrap under the line numbers.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: CodeText(
          source,
          key: const Key('live-object-source'),
          language: CodeLanguage.python,
          lineNumbers: true,
        ),
      ),
    );
  }

  Widget _statePane() {
    final state = _state;
    if (state == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'No state yet. It appears here as soon as the object stores '
            'something.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white38, fontSize: 12),
          ),
        ),
      );
    }
    final keys = state.keys.toList()..sort();
    return ListView(
      key: const Key('live-object-state'),
      padding: const EdgeInsets.all(8),
      children: [
        for (final k in keys)
          AnimatedContainer(
            key: Key('live-state-$k'),
            duration: const Duration(milliseconds: 400),
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: _flashKeys.contains(k)
                  ? Colors.amber.withValues(alpha: 0.22)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    k,
                    style: const TextStyle(
                      fontFamily: 'Menlo',
                      fontSize: 12,
                      color: Colors.white70,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: CodeText(
                    _valueText(state[k]),
                    language: state[k] is String
                        ? CodeLanguage.plain
                        : CodeLanguage.json,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  String _valueText(Object? v) =>
      v is String ? v : const JsonEncoder.withIndent('  ').convert(v);

  Widget _logsPane() {
    if (_checkedAt == null && _logs.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final items = _logs.reversed.toList(); // newest first
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_logsUnreadable.isNotEmpty)
          Container(
            key: const Key('live-logs-unreadable'),
            padding: const EdgeInsets.all(8),
            color: Colors.orange.withValues(alpha: 0.1),
            child: Text(
              "Skipped ${_logsUnreadable.length} log file(s) the server "
              "couldn't read: ${_logsUnreadable.join(', ')}.",
              style: TextStyle(fontSize: 11, color: Colors.orange[200]),
            ),
          ),
        if (_logsTruncated)
          Container(
            padding: const EdgeInsets.all(8),
            color: Colors.orange.withValues(alpha: 0.1),
            child: Text(
              'This object has more than $maxLogRead log entries, and the '
              "server only returns the oldest $maxLogRead, so the newest "
              "can't be shown here yet. Shown: entries up to $maxLogRead.",
              style: TextStyle(fontSize: 11, color: Colors.orange[200]),
            ),
          ),
        Expanded(
          child: items.isEmpty
              ? const Center(
                  child: Text(
                    'No log entries yet.',
                    style: TextStyle(color: Colors.white38, fontSize: 12),
                  ),
                )
              : ListView.builder(
                  key: const Key('live-object-logs'),
                  padding: const EdgeInsets.all(8),
                  itemCount: items.length,
                  itemBuilder: (context, i) => _logLine(items[i]),
                ),
        ),
      ],
    );
  }

  Widget _logLine(Map<String, dynamic> e) {
    final level = '${e['level'] ?? ''}'.toUpperCase();
    final color = switch (level) {
      'ERROR' || 'CRITICAL' => Colors.redAccent,
      'WARNING' => Colors.orange,
      'DEBUG' => Colors.white38,
      _ => Colors.lightBlueAccent,
    };
    final time = logTimeText(e['timestamp']);
    final extra = logExtraFields(e);
    final fresh = _newLogs.contains(logId(e));
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      margin: const EdgeInsets.only(bottom: 3),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: fresh ? Colors.amber.withValues(alpha: 0.18) : null,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                time,
                style: const TextStyle(
                  fontFamily: 'Menlo',
                  fontSize: 11,
                  color: Colors.white38,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                level,
                style: TextStyle(
                  fontFamily: 'Menlo',
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${e['message'] ?? ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          if (extra.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 62, top: 1),
              child: Text(
                extra.entries.map((x) => '${x.key}=${x.value}').join('  '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Menlo',
                  fontSize: 11,
                  color: e['error'] != null && '${e['error']}'.isNotEmpty
                      ? Colors.redAccent
                      : Colors.white54,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
