import 'dart:convert';

import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'models.dart';

/// Parses and emits OneNote native tags (to-do/checkbox, important, starred,
/// custom) as [OneNotePageTagModel] rows.
///
/// Scope: this module only maps between HTML tag markup and tag rows. It does
/// not read/write the database, does not touch note body hashtags (NoteTags),
/// and does not alter ink regions. The converter owns Markdown checkbox syntax;
/// this module preserves the `data-tag` checkbox convention it uses.
class OneNoteNativeTagsModule {
  OneNoteNativeTagsModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  // Matches self-closing <one:Tag .../> or paired <one:Tag ...>...</one:Tag>.
  // Malformed/unterminated tags (no closing /> or no </one:Tag>) do not match.
  static final RegExp _oneTagRe = RegExp(
    r'<one:Tag\b([^<>]*?)\s*/\s*>|<one:Tag\b([^<>]*?)\s*>([\s\S]*?)</one:Tag\s*>',
    caseSensitive: false,
  );
  static final RegExp _dataTagElementRe = RegExp(
    r'''<([a-zA-Z][\w:.-]*)\b([^<>]*\bdata-tag\s*=\s*(?:"[^"]*"|'[^']*'|[^\s<>]+)[^<>]*)>''',
    caseSensitive: false,
  );
  static final RegExp _inputCheckboxRe = RegExp(
    r'''<input\b[^>]*\btype\s*=\s*(?:"checkbox"|'checkbox'|checkbox)[^>]*>''',
    caseSensitive: false,
  );

  /// Extracts native tags from [html]. [pageId] is attached to returned rows;
  /// pass the owning page id when persisting.
  Future<List<OneNotePageTagModel>> parse(
    String html, {
    String pageId = '',
  }) async {
    final out = <OneNotePageTagModel>[];

    // 1) Explicit OneNote tag elements.
    for (final m in _oneTagRe.allMatches(html)) {
      final raw = m.group(0)!;
      final attrs = _parseAttrs(m.group(1) ?? m.group(2) ?? '');
      final inner = m.group(3);
      final model = _fromOneTag(
        raw: raw,
        attrs: attrs,
        inner: inner,
        pageId: pageId,
        ordinal: out.length,
      );
      out.add(model);
    }

    // 2) data-tag attributes (OneNote native tags expressed as attributes).
    // Skip to-do checkbox markers that are only the converter's own form when
    // an equivalent one:Tag was already captured for the same element; but
    // keep them if no one:Tag exists so we still round-trip.
    for (final m in _dataTagElementRe.allMatches(html)) {
      final tagName = m.group(1)!.toLowerCase();
      final attrSource = m.group(2) ?? '';
      final attrs = _parseAttrs(attrSource);
      final dataTag = (attrs['data-tag'] ?? '').trim();
      if (dataTag.isEmpty) continue;
      final normalized = _normalizeDataTag(dataTag);
      if (normalized == null) continue;
      // Only list/paragraph-level tags represent native page tags.
      if (!_isTagCarrier(tagName)) continue;
      final rawElement = m.group(0)!;
      final nearbySlice = html.substring(
        m.start,
        (m.end + 300).clamp(0, html.length),
      );
      final inputMatch = _inputCheckboxRe.firstMatch(nearbySlice);
      final model = _fromDataTag(
        dataTag: dataTag,
        normalized: normalized,
        attrs: attrs,
        pageId: pageId,
        ordinal: out.length,
        rawElement: rawElement,
        hasCheckboxInput: inputMatch != null,
        checkboxChecked: inputMatch != null
            ? _isInputChecked(inputMatch.group(0)!)
            : null,
      );
      out.add(model);
    }

    return out;
  }

  /// Returns [html] with native tag markup regenerated from [tags].
  ///
  /// - To-do tags map to the converter checkbox convention
  ///   (`data-tag="toDo:checked|unchecked"` on li, checkbox input state) and
  ///   also carry a `one:Tag` marker for fidelity.
  /// - Non-to-do tags emit `one:Tag` markup.
  /// - Unknown tags are re-emitted verbatim from `rawJson`.
  /// - Ink regions and unrelated markup (including body hashtags) are untouched.
  Future<String> emit(String html, List<OneNotePageTagModel> tags) async {
    if (tags.isEmpty) return html;
    var out = html;

    final todoTags = tags.where(_isTodo).toList();
    final otherTags = tags.where((t) => !_isTodo(t)).toList();

    // Apply to-do tags to existing checkbox/list markers in order.
    if (todoTags.isNotEmpty) {
      out = _emitTodoTags(out, todoTags);
    }

    // Emit non-todo/unknown tags as one:Tag markers only when not already
    // represented in the HTML (idempotent, avoids duplicate rows on re-parse).
    if (otherTags.isNotEmpty) {
      final missing = <String>[];
      final rawCounts = <String, int>{};
      for (final tag in otherTags) {
        final raw = _rawElementFromJson(tag.rawJson);
        if (raw != null && raw.isNotEmpty) {
          final needed = (rawCounts[raw] ?? 0) + 1;
          rawCounts[raw] = needed;
          final present = _countOccurrences(out, raw);
          if (present >= needed) {
            continue;
          }
        }
        final kind = _kindFromRawJson(tag.rawJson);
        if (kind == 'dataTag') {
          // Original data-tag carrier missing; emit as one:Tag fallback so the
          // tag is not silently lost.
          missing.add(_renderOneTag(tag));
          continue;
        }
        // Unknown/raw one:Tag not found verbatim (e.g. new or mutated): inject.
        missing.add(_markerForTag(tag));
      }
      if (missing.isNotEmpty) {
        out = _injectMarkers(out, missing.join());
      }
    }

    // For to-do tags with no existing carrier, markers were injected above.
    // When carriers exist (data-tag/checkbox/one:Tag), the in-place updates
    // already preserve the round-trip without adding duplicate representations.

    return out;
  }

  OneNotePageTagModel _fromOneTag({
    required String raw,
    required Map<String, String> attrs,
    required String? inner,
    required String pageId,
    required int ordinal,
  }) {
    final type = (attrs['type'] ?? attrs['symbol'] ?? attrs['name'] ?? '')
        .trim();
    final completedRaw = (attrs['completed'] ?? attrs['status'] ?? '').trim();
    final index = (attrs['index'] ?? '').trim();
    final label = (attrs['name'] ?? attrs['label'] ?? '').trim();
    final normalized = _normalizeTagType(type, attrs: attrs, label: label);
    final status = _statusFor(normalized, completedRaw, attrs);

    final rawMap = <String, dynamic>{
      'kind': 'oneTag',
      'element': raw,
      'attrs': attrs,
      if (inner != null && inner.isNotEmpty) 'inner': inner,
      if (index.isNotEmpty) 'index': index,
    };

    return OneNotePageTagModel(
      id: _stableId(pageId, ordinal, raw),
      pageId: pageId,
      tag: normalized,
      status: status,
      label: label.isEmpty ? null : label,
      rawJson: jsonEncode(rawMap),
    );
  }

  OneNotePageTagModel _fromDataTag({
    required String dataTag,
    required String normalized,
    required Map<String, String> attrs,
    required String pageId,
    required int ordinal,
    required String rawElement,
    required bool hasCheckboxInput,
    required bool? checkboxChecked,
  }) {
    final lower = dataTag.toLowerCase().trim();
    String? status;
    if (_isTodoTag(normalized)) {
      if (lower.contains('unchecked') || lower.contains('notcompleted')) {
        status = 'unchecked';
      } else if (lower.contains('checked') ||
          lower.contains('completed') ||
          lower == 'to-do:completed') {
        status = 'completed';
      } else {
        status = 'unchecked';
      }
      // If there is an explicit checkbox input nearby, prefer its checked
      // state over the data-tag attribute value.
      if (hasCheckboxInput && checkboxChecked != null) {
        status = checkboxChecked ? 'completed' : 'unchecked';
      }
    } else {
      final s = (attrs['data-tag-status'] ?? '').trim();
      status = s.isEmpty ? null : s;
    }

    final label = (attrs['data-tag-label'] ?? attrs['title'] ?? '').trim();
    final rawMap = <String, dynamic>{
      'kind': 'dataTag',
      'dataTag': dataTag,
      'attrs': attrs,
      'element': rawElement,
    };

    return OneNotePageTagModel(
      id: _stableId(pageId, ordinal, rawElement),
      pageId: pageId,
      tag: normalized,
      status: status,
      label: label.isEmpty ? null : label,
      rawJson: jsonEncode(rawMap),
    );
  }

  String _emitTodoTags(String html, List<OneNotePageTagModel> tags) {
    var out = html;
    var tagIndex = 0;

    // Update existing converter-style checkbox markers in document order.
    out = out.replaceAllMapped(
      RegExp(
        r'''(<(?:li|p)\b)([^>]*\bdata-tag\s*=\s*["'])(to-?do(?::[^"']*)?)(["'])([^>]*>)''',
        caseSensitive: false,
      ),
      (m) {
        if (tagIndex >= tags.length) return m.group(0)!;
        final tag = tags[tagIndex++];
        final desired = _isCompleted(tag) ? 'toDo:checked' : 'toDo:unchecked';
        return '${m.group(1)}${m.group(2)}$desired${m.group(4)}${m.group(5)}';
      },
    );

    // Update checkbox inputs that may not have data-tag.
    tagIndex = 0;
    out = out.replaceAllMapped(_inputCheckboxRe, (m) {
      final raw = m.group(0)!;
      if (tagIndex >= tags.length) return raw;
      final tag = tags[tagIndex++];
      final completed = _isCompleted(tag);
      if (completed) {
        if (RegExp(r'\bchecked\b', caseSensitive: false).hasMatch(raw)) {
          return raw;
        }
        if (raw.endsWith('/>')) {
          return '${raw.substring(0, raw.length - 2)} checked="checked" />';
        }
        if (raw.endsWith('>')) {
          return '${raw.substring(0, raw.length - 1)} checked="checked">';
        }
        return raw;
      }
      return raw.replaceAll(
        RegExp(
          r'''\s*\bchecked(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?''',
          caseSensitive: false,
        ),
        '',
      );
    });

    // Update explicit one:Tag to-do elements.
    tagIndex = 0;
    out = out.replaceAllMapped(_oneTagRe, (m) {
      final raw = m.group(0)!;
      final attrs = _parseAttrs(m.group(1) ?? m.group(2) ?? '');
      final type = (attrs['type'] ?? attrs['symbol'] ?? attrs['name'] ?? '')
          .trim();
      final normalized = _normalizeTagType(
        type,
        attrs: attrs,
        label: (attrs['name'] ?? '').trim(),
      );
      if (!_isTodoTag(normalized)) return raw;
      if (tagIndex >= tags.length) return raw;
      final tag = tags[tagIndex++];
      return _renderOneTag(tag, fallbackRaw: raw);
    });

    // If there were no existing carriers but we have todo tags, append markers.
    if (!_containsTodoCarrier(out) && tags.isNotEmpty) {
      final markers = tags.map(_markerForTag).join();
      out = _injectMarkers(out, markers);
    }

    return out;
  }

  String _markerForTag(OneNotePageTagModel tag) {
    final raw = _rawElementFromJson(tag.rawJson);
    if (raw != null && raw.isNotEmpty) {
      if (_isUnknownFromRaw(tag)) return raw;
      return _renderOneTag(tag, fallbackRaw: raw);
    }
    return _renderOneTag(tag);
  }

  bool _isUnknownFromRaw(OneNotePageTagModel tag) {
    final rawJson = tag.rawJson;
    if (rawJson == null || rawJson.isEmpty) return false;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return false;
      final kind = decoded['kind'];
      if (kind == 'oneTag') {
        final attrs = decoded['attrs'];
        if (attrs is Map) {
          final type = (attrs['type'] ?? attrs['symbol'] ?? attrs['name'] ?? '')
              .toString();
          final normalized = _normalizeTagType(
            type,
            attrs: attrs.map((k, v) => MapEntry(k.toString(), v.toString())),
            label: (attrs['name'] ?? '').toString(),
          );
          return normalized == 'unknown';
        }
      }
      if (kind == 'dataTag') {
        final dataTag = (decoded['dataTag'] ?? '').toString();
        return _normalizeDataTag(dataTag) == null;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  String? _kindFromRawJson(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final kind = decoded['kind'];
      return kind is String ? kind : null;
    } catch (_) {
      return null;
    }
  }

  String? _rawElementFromJson(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final element = decoded['element'];
      if (element is String && element.isNotEmpty) return element;
    } catch (_) {
      if (rawJson.trimLeft().startsWith('<')) return rawJson;
    }
    return null;
  }

  String? _innerFromRawJson(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final inner = decoded['inner'];
      if (inner is String && inner.isNotEmpty) return inner;
    } catch (_) {
      return null;
    }
    return null;
  }

  String _renderOneTag(OneNotePageTagModel tag, {String? fallbackRaw}) {
    final rawAttrs = _attrsFromRawJson(tag.rawJson);
    if (tag.tag == 'unknown' && fallbackRaw != null && fallbackRaw.isNotEmpty) {
      return fallbackRaw;
    }
    final attrs = <String, String>{};
    if (rawAttrs != null) {
      attrs.addAll(rawAttrs);
    }

    final index = attrs['index'] ?? '';
    if (index.isNotEmpty) attrs['index'] = index;

    if (_isTodoTag(tag.tag)) {
      attrs['type'] = attrs['type'] ?? 'to-do';
      attrs['completed'] = _isCompleted(tag) ? 'true' : 'false';
      attrs.remove('status');
    } else {
      attrs['type'] = attrs['type'] ?? tag.tag;
      if (tag.status != null && tag.status!.isNotEmpty) {
        attrs['status'] = tag.status!;
      }
      attrs.remove('completed');
    }
    if (tag.label != null && tag.label!.isNotEmpty) {
      attrs['name'] = tag.label!;
    }

    final orderedKeys = <String>[
      'index',
      'type',
      'name',
      'completed',
      'status',
      ...attrs.keys.where(
        (k) =>
            !const {'index', 'type', 'name', 'completed', 'status'}.contains(k),
      ),
    ];
    final seen = <String>{};
    final buf = StringBuffer('<one:Tag');
    for (final key in orderedKeys) {
      if (!seen.add(key)) continue;
      final value = attrs[key];
      if (value == null) continue;
      buf.write(' $key="${_escapeAttr(value)}"');
    }
    final inner = _innerFromRawJson(tag.rawJson);
    if (inner != null && inner.isNotEmpty) {
      buf.write('>');
      buf.write(inner);
      buf.write('</one:Tag>');
    } else {
      buf.write(' />');
    }
    return buf.toString();
  }

  Map<String, String>? _attrsFromRawJson(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final attrs = decoded['attrs'];
      if (attrs is! Map) return null;
      return attrs.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return null;
    }
  }

  String _injectMarkers(String html, String markers) {
    if (markers.isEmpty) return html;
    final bodyOpen = RegExp(
      r'<body\b[^>]*>',
      caseSensitive: false,
    ).firstMatch(html);
    if (bodyOpen != null) {
      final insertAt = bodyOpen.end;
      return '${html.substring(0, insertAt)}$markers${html.substring(insertAt)}';
    }
    return '$markers$html';
  }

  static bool _isTodo(OneNotePageTagModel tag) => _isTodoTag(tag.tag);

  static bool _isTodoTag(String tag) {
    final t = tag.toLowerCase().trim();
    return t == 'to-do' || t == 'todo' || t == 'task';
  }

  static bool _isCompleted(OneNotePageTagModel tag) {
    final s = (tag.status ?? '').toLowerCase().trim();
    return s == 'completed' || s == 'checked' || s == 'true' || s == 'done';
  }

  static bool _containsTodoCarrier(String html) {
    return RegExp(
          r'''data-tag\s*=\s*["'][^"']*to-?do''',
          caseSensitive: false,
        ).hasMatch(html) ||
        _inputCheckboxRe.hasMatch(html) ||
        RegExp(
          r'''<one:Tag\b[^>]*\btype\s*=\s*["']to-do["']''',
          caseSensitive: false,
        ).hasMatch(html);
  }

  static bool _isTagCarrier(String tagName) {
    const carriers = {
      'p',
      'li',
      'div',
      'span',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
      'table',
      'tr',
      'td',
      'th',
      'ul',
      'ol',
    };
    return carriers.contains(tagName.toLowerCase());
  }

  static String _normalizeTagType(
    String type, {
    required Map<String, String> attrs,
    required String label,
  }) {
    final t = type.toLowerCase().trim();
    if (t.isEmpty) {
      if (attrs.containsKey('completed')) return 'to-do';
      final dataTag = (attrs['data-tag'] ?? '').toLowerCase();
      final normalized = _normalizeDataTag(dataTag);
      return normalized ?? 'unknown';
    }
    if (t == 'to-do' || t == 'todo' || t == 'task' || t == '0') {
      return 'to-do';
    }
    if (t == 'important' || t == 'critical' || t == '1') return 'important';
    if (t == 'question' || t == '2') return 'question';
    if (t == 'remember for later' || t == 'rememberforlater' || t == '3') {
      return 'remember-for-later';
    }
    if (t == 'definition' || t == '4') return 'definition';
    if (t == 'highlight' || t == '5') return 'highlight';
    if (t == 'contact' || t == '6') return 'contact';
    if (t == 'address' || t == '7') return 'address';
    if (t == 'phone number' || t == 'phonenumber' || t == '8') {
      return 'phone-number';
    }
    if (t == 'web site to visit' || t == 'websitetovisit' || t == '9') {
      return 'web-site-to-visit';
    }
    if (t == 'idea' || t == '10') return 'idea';
    if (t == 'password' || t == '11') return 'password';
    if (t == 'reminder' || t == '12') return 'reminder';
    if (t == 'project a' || t == 'projecta' || t == '13') return 'project-a';
    if (t == 'project b' || t == 'projectb' || t == '14') return 'project-b';
    if (t == 'starred' || t == 'star' || t == 'favorite') return 'starred';
    if (label.isNotEmpty) return 'custom:${label.toLowerCase().trim()}';
    if (t.contains('custom')) return 'custom';
    return 'unknown';
  }

  static String? _normalizeDataTag(String dataTag) {
    final t = dataTag.toLowerCase().trim();
    if (t.isEmpty) return null;
    if (t == 'to-do' ||
        t == 'todo' ||
        t.startsWith('to-do:') ||
        t.startsWith('todo:')) {
      return 'to-do';
    }
    if (t == 'important' || t == 'critical') return 'important';
    if (t == 'starred' || t == 'star' || t == 'favorite') return 'starred';
    if (t == 'question') return 'question';
    if (t == 'remember-for-later' || t == 'remember for later') {
      return 'remember-for-later';
    }
    if (t == 'definition') return 'definition';
    if (t == 'highlight') return 'highlight';
    if (t == 'contact') return 'contact';
    if (t == 'address') return 'address';
    if (t == 'phone-number' || t == 'phone number') return 'phone-number';
    if (t == 'web-site-to-visit' || t == 'web site to visit') {
      return 'web-site-to-visit';
    }
    if (t == 'idea') return 'idea';
    if (t == 'password') return 'password';
    if (t == 'reminder') return 'reminder';
    if (t == 'project-a' || t == 'project a') return 'project-a';
    if (t == 'project-b' || t == 'project b') return 'project-b';
    if (t == 'discuss-with-person-a' || t == 'discuss with person a') {
      return 'discuss-with-person-a';
    }
    if (t == 'discuss-with-person-b' || t == 'discuss with person b') {
      return 'discuss-with-person-b';
    }
    if (t == 'discuss-with-manager' || t == 'discuss with manager') {
      return 'discuss-with-manager';
    }
    if (t == 'send-in-email' || t == 'send in email') return 'send-in-email';
    if (t == 'schedule-meeting' || t == 'schedule meeting') {
      return 'schedule-meeting';
    }
    if (t == 'call-back' || t == 'call back') return 'call-back';
    if (t == 'to-do-priority-1' || t == 'to-do priority 1') {
      return 'to-do-priority-1';
    }
    if (t == 'to-do-priority-2' || t == 'to-do priority 2') {
      return 'to-do-priority-2';
    }
    if (t == 'client-request' || t == 'client request') {
      return 'client-request';
    }
    if (t.startsWith('onenote:') || t.startsWith('custom')) return 'custom';
    return null;
  }

  static String? _statusFor(
    String normalizedTag,
    String rawStatus,
    Map<String, String> attrs,
  ) {
    if (_isTodoTag(normalizedTag)) {
      final s = rawStatus.toLowerCase().trim();
      if (s == 'true' || s == 'completed' || s == 'checked' || s == '1') {
        return 'completed';
      }
      if (s == 'false' ||
          s == 'unchecked' ||
          s == 'notcompleted' ||
          s == '0' ||
          s.isEmpty) {
        return 'unchecked';
      }
      return 'unchecked';
    }
    final s = rawStatus.trim();
    if (s.isNotEmpty) return s;
    final ds = (attrs['data-tag-status'] ?? '').trim();
    return ds.isEmpty ? null : ds;
  }

  static String _stableId(String pageId, int ordinal, String raw) {
    final base = '$pageId|$ordinal|$raw';
    var hash = 0x811c9dc5;
    for (var i = 0; i < base.length; i++) {
      hash ^= base.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    final hex = hash.toRadixString(16).padLeft(8, '0');
    return 'onetag-$hex-$ordinal';
  }

  static int _countOccurrences(String haystack, String needle) {
    if (needle.isEmpty) return 0;
    var count = 0;
    var start = 0;
    while (true) {
      final idx = haystack.indexOf(needle, start);
      if (idx < 0) return count;
      count++;
      start = idx + needle.length;
    }
  }

  static bool _isInputChecked(String inputRaw) {
    return RegExp(
      r'''\bchecked(?:\s*=\s*(?:"checked"|'checked'|checked))?\b''',
      caseSensitive: false,
    ).hasMatch(inputRaw);
  }

  static Map<String, String> _parseAttrs(String source) {
    final attrs = <String, String>{};
    final re = RegExp(
      r'''([a-zA-Z_:\-][a-zA-Z0-9_:\-.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    );
    for (final m in re.allMatches(source)) {
      final key = m.group(1)!.toLowerCase();
      final value = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
      attrs[key] = value;
    }
    return attrs;
  }

  static String _escapeAttr(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('"', '&quot;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
  }
}
