// Wraps the user-visible English of a Flutter app in tr() and lists it.
//
//   dart run bin/wrap.dart <app dir> <package name> <keys out.json> [--apply]
//
// A string is user-visible when it is passed to a String parameter whose name
// says it is shown (Text's first argument, label, title, hintText, tooltip,
// message, ...). Interpolated strings become tr('Paid {0} by {1}', [a, b]).
// A const context around one loses its `const`, unless const is required
// there (a const variable, a default value, an annotation, a case), in which
// case the string is left in English and counted as skipped.
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

const shownNames = {
  'data', 'label', 'labelText', 'hintText', 'helperText', 'errorText', 'tooltip', 'message', 'title', 'subtitle',
  'semanticLabel', 'semanticsLabel', 'hint', 'counterText', 'prefixText', 'suffixText', 'text', 'content',
  'description', 'confirmLabel', 'cancelLabel', 'okLabel', 'buttonLabel', 'actionLabel', 'body', 'heading',
  'caption', 'placeholder', 'header', 'subtitleText', 'titleText', 'detail', 'details', 'note', 'empty',
  'emptyText', 'question', 'prompt', 'confirm', 'cta', 'primaryLabel', 'secondaryLabel', 'trailingText',
  'headline', 'sub', 'subhead', 'blurb', 'why', 'hintTitle', 'explain', 'explanation', 'reason', 'warning',
  'how', 'what', 'verb', 'cameraHint', 'thankYou', 'customerQrCaption', 'alertMessageIos', 'error', 'fallback', 'action',
};

class Edit {
  final int offset, end;
  final String text;
  Edit(this.offset, this.end, this.text);
}

bool prose(String s) => RegExp(r'[A-Za-z]{2}').hasMatch(s) &&
    !RegExp(r'^[a-z0-9_]+([._/-][a-z0-9_]+)*$').hasMatch(s) && // keys, ids, paths
    !RegExp(r'^https?://').hasMatch(s);

String dartQuote(String s) =>
    "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$').replaceAll('\n', r'\n')}'";

Future<void> main(List<String> args) async {
  final sep = Platform.pathSeparator;
  // The analyzer takes only this system's own separators (Windows, 2026-12-22).
  final dir = Directory(args[0]).absolute.path.replaceAll(RegExp(r'[/\\]'), sep);
  final pkg = args[1];
  final out = args[2];
  final apply = args.contains('--apply');
  final keys = <String>{};
  mixedOnly = args.contains('--mixed');
  final missedAll = <String, int>{};
  final allExisting = <String>{};
  final leftAll = <String>[];
  var files = 0, wrapped = 0, skipped = 0, consts = 0;
  final collection = AnalysisContextCollection(includedPaths: ['$dir${sep}lib']);
  for (final context in collection.contexts) {
    for (final path in context.contextRoot.analyzedFiles().where((p) => p.endsWith('.dart'))) {
      if (path.endsWith('.g.dart') || path.endsWith('.freezed.dart') || path.contains('${sep}l10n$sep')) continue;
      final r = await context.currentSession.getResolvedUnit(path);
      if (r is! ResolvedUnitResult) continue;
      final v = _V(r.content);
      r.unit.accept(v);
      v.missed.forEach((k, n) => missedAll[k] = (missedAll[k] ?? 0) + n);
      allExisting.addAll(v.existing);
      skipped += v.skippedCount;
      for (final l in v.left) {
        leftAll.add('${path.substring('$dir/lib/'.length)}: $l');
      }
      if (v.edits.isEmpty) continue;
      keys.addAll(v.keys);
      wrapped += v.wrappedCount;
      consts += v.constDrops.length;
      files++;
      if (!apply) continue;
      final edits = [...v.edits, ...v.constDrops.map((t) => Edit(t.offset, t.end + _space(r.content, t.end), ''))];
      // Imports: after the last directive, or at the top.
      final rel = path.substring('$dir/lib/'.length).replaceAll(sep, '/');
      final imp = "import 'package:$pkg/l10n/tr.dart';\n";
      if (!RegExp(r"import [^;]*l10n/tr\.dart").hasMatch(r.content) && rel != 'l10n/tr.dart') {
        final dirs = r.unit.directives.where((d) => d is ImportDirective || d is ExportDirective || d is LibraryDirective).toList();
        if (dirs.isEmpty) {
          edits.add(Edit(0, 0, imp));
        } else {
          edits.add(Edit(dirs.last.end, dirs.last.end, '\n$imp'.trimRight()));
        }
      }
      edits.sort((a, b) => b.offset.compareTo(a.offset));
      var src = r.content;
      int? last;
      for (final e in edits) {
        if (last != null && e.end > last) continue; // overlapping: keep the later one
        src = src.replaceRange(e.offset, e.end, e.text);
        last = e.offset;
      }
      File(path).writeAsStringSync(src);
    }
  }
  final sorted = {...keys, ...allExisting}.toList()..sort();
  File(out).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(sorted));
  final m = missedAll.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  if (args.contains('--missed')) stdout.writeln(m.take(60).map((e) => '${e.key}=${e.value}').join(' '));
  if (args.contains('--left')) stdout.writeln(leftAll.join('\n'));
  stdout.writeln('$files files, $wrapped strings wrapped (${keys.length} unique), $consts const keywords dropped, $skipped left (const required)');
}

const denyParams = {
  'key', 'id', 'path', 'url', 'route', 'name', 'channel', 'method', 'event', 'type', 'kind', 'mode', 'code', 'field',
  'column', 'table', 'asset', 'font', 'fontFamily', 'package', 'pattern', 'separator', 'format', 'locale', 'scheme',
  'host', 'query', 'header', 'contentType', 'mime', 'source', 'provider', 'tag', 'debugLabel', 'restorationId',
  'androidNotificationChannelName', 'playerName', 'schemeName', 'phone', 'device', 'value', 'newValue', '_value',
  'k', 's', 'd', 't', 'to', 'replace', 'words', 'status', 'area', 'maker', 'appVersion', 'subject',
};
const denyCalls = {
  'print', 'debugPrint', 'log', 'getString', 'setString', 'getBool', 'setBool', 'getInt', 'setInt', 'remove',
  'containsKey', 'get', 'post', 'put', 'patch', 'delete', '_send', 'send', 'parse', 'tryParse', 'startsWith',
  'endsWith', 'contains', 'split', 'replaceAll', 'replaceFirst', 'indexOf', 'padLeft', 'padRight', 'jsonDecode',
  'invokeMethod', 'invokeMapMethod', 'invokeListMethod', 'read', 'write', 'add', 'where', 'firstWhere', 'join',
  'DateFormat', 'RegExp', 'Uri', 'ValueKey', 'Key', 'GlobalKey', 'ObjectKey', 'PageStorageKey', 'MethodChannel',
  'EventChannel', 'AssetImage', 'Image', 'NetworkImage', 'FileImage', 'File', 'Directory', 'Exception',
  'StateError', 'ArgumentError', 'FormatException', 'UnsupportedError', 'TapApiError', 'assert',
};

/// A sentence or a label a person reads, not a code.
/// `--mixed`: wrap only text written over several lines with values in it.
var mixedOnly = false;

/// The literal's words, with # where a value goes.
String _words(StringLiteral n) => switch (n) {
      SimpleStringLiteral() => n.value,
      StringInterpolation() => n.elements.map((e) => e is InterpolationString ? e.value : '#').join(),
      AdjacentStrings() => n.strings.map(_words).join(),
    };

/// Not text for a person: a request header, a PowerShell command, a page, a
/// registry folder. Never wrapped, whatever the parameter is called.
bool _technical(String v) => RegExp(
      r'^(Bearer |Get-|\(Get-|Start-Process|\$[a-z]+ ?=|@echo|<!doctype)|\\Vesopa|^\(no label\)$',
      caseSensitive: false,
    ).hasMatch(v);

bool _sentence(StringLiteral n) {
  final v = _words(n);
  final letters = v.replaceAll(RegExp(r'[^A-Za-z]'), '');
  if (letters.length < 3) return false;
  if (RegExp(r'^[a-z0-9_]+([._/:-][a-z0-9_]+)*$').hasMatch(v.trim())) return false;
  if (RegExp(r'^[A-Z0-9_]+$').hasMatch(v.trim()) && !v.contains(' ')) return false;
  if (v.contains('://') || v.startsWith('/') || v.contains('{') && v.contains('"')) return false;
  return RegExp(r'^[A-Z£€\$0-9(]').hasMatch(v.trim()) && (v.contains(' ') || RegExp(r'^[A-Z][a-z]+$').hasMatch(v.trim()))
      || RegExp(r'[.?!]$').hasMatch(v.trim()) && v.contains(' ');
}

/// Not used as data: a key, a comparison, an API body, a log line or a pattern.
bool _broadOk(StringLiteral node, Expression arg) {
  if (!_sentence(node)) return false;
  final up = arg.parent;
  if (up is IndexExpression) return false;
  if (up is MapLiteralEntry && up.key == arg) return false;
  if (up is BinaryExpression && (up.operator.type == TokenType.EQ_EQ || up.operator.type == TokenType.BANG_EQ)) return false;
  if (up is ExpressionStatement) return false;
  for (AstNode? a = up; a != null; a = a.parent) {
    if (a is ThrowExpression || a is AssertStatement || a is Annotation || a is SwitchPatternCase || a is CaseClause ||
        a is GuardedPattern || a is ConstantPattern || a is ImportDirective || a is PartDirective) return false;
    if (a is MapLiteralEntry && a.value != arg && a.key is! SimpleStringLiteral) return false;
    if (a is MethodInvocation && denyCalls.contains(a.methodName.name)) return false;
    if (a is InstanceCreationExpression && denyCalls.contains(a.constructorName.type.name.lexeme)) return false;
    if (a is MethodInvocation && a.target != null && denyCalls.contains(a.methodName.name)) return false;
    // A map handed to a call is an API body or a stored record: leave its values.
    if (a is SetOrMapLiteral && a.parent is ArgumentList && a.isMap) return false;
    if (a is FunctionBody || a is ClassMember || a is CompilationUnitMember) break;
  }
  return true;
}

String? _fnName(AstNode n) {
  for (AstNode? a = n.parent; a != null; a = a.parent) {
    if (a is FunctionExpression && a.parent is! FunctionDeclaration) return null; // a closure
    if (a is FunctionDeclaration) return a.returnType?.toSource().startsWith('String') == true ? a.name.lexeme : null;
    if (a is MethodDeclaration) return a.returnType?.toSource().startsWith('String') == true ? a.name.lexeme : null;
  }
  return null;
}

int _space(String s, int i) => (i < s.length && s[i] == ' ') ? 1 : 0;

class _V extends RecursiveAstVisitor<void> {
  _V(this.src);
  final String src;
  final edits = <Edit>[];
  final keys = <String>{};
  final missed = <String, int>{};
  final constDrops = <Token>{};
  var wrappedCount = 0, skippedCount = 0;

  /// Shown English in a const that must stay const: translate it where it is drawn.
  final left = <String>[];

  /// Keys already wrapped: tr('...') in the code.
  final existing = <String>{};
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'tr' && node.target == null && node.argumentList.arguments.isNotEmpty) {
      final a = node.argumentList.arguments.first;
      if (a is SimpleStringLiteral) existing.add(a.value);
      if (a is AdjacentStrings && a.stringValue != null) existing.add(a.stringValue!);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) => _try(node);
  @override
  void visitAdjacentStrings(AdjacentStrings node) => _try(node);
  @override
  void visitStringInterpolation(StringInterpolation node) => _try(node);

  void _try(StringLiteral node) {
    final p = node.parent;
    if (p is AdjacentStrings || p is StringInterpolation || p is InterpolationExpression) return;
    // Already tr('...').
    if (p is ArgumentList && p.parent is MethodInvocation && (p.parent as MethodInvocation).methodName.name == 'tr') return;
    // Through a choice to the argument it is: Text(paid ? 'Paid' : 'Due'),
    // Text(x ?? 'None'), Text(switch (s) { A => 'One', _ => 'Two' }).
    Expression arg = node;
    while (true) {
      final up = arg.parent;
      if (up is ConditionalExpression && (up.thenExpression == arg || up.elseExpression == arg)) { arg = up; continue; }
      if (up is ParenthesizedExpression) { arg = up; continue; }
      if (up is BinaryExpression && up.operator.type == TokenType.QUESTION_QUESTION && up.rightOperand == arg) { arg = up; continue; }
      if (up is SwitchExpressionCase && up.expression == arg && up.parent is SwitchExpression) { arg = up.parent as SwitchExpression; continue; }
      break;
    }
    final ap = arg.parent;
    final param = arg.correspondingParameter ?? (ap is NamedArgument ? ap.correspondingParameter : null);
    String name;
    if (param != null) {
      name = param.name ?? '';
      if (!param.type.isDartCoreString) return;
      if (!shownNames.contains(name) && !denyParams.contains(name) && _sentence(node) && _broadOk(node, arg)) name = 'label';
    } else if (_broadOk(node, arg)) {
      name = 'label';
    } else {
      // Returned from a getter or function whose name says it is shown text:
      // String get label => ..., String _title(Mode m) { return ...; }.
      final fn = (ap is ExpressionFunctionBody || ap is ReturnStatement) ? _fnName(arg) : null;
      if (fn == null || !RegExp(r'(?:^|_)(?:label|title|subtitle|text|hint|message|description|caption|heading|blurb|explain|summary|status|verb|line)s?$', caseSensitive: false).hasMatch(fn.replaceAll(RegExp(r'([a-z])([A-Z])'), r'$1_$2'))) return;
      name = 'label';
    }
    if (!shownNames.contains(name)) {
      final v = node is SimpleStringLiteral ? node.value : (node.stringValue ?? '');
      if (RegExp(r'^[A-Z][a-z]').hasMatch(v) || v.contains(' ')) missed['$name'] = (missed['$name'] ?? 0) + 1;
      return;
    }
    // Text('...'): the parameter is `data`; elsewhere `data` is not shown text.
    if (name == 'data') {
      final call = ap is ArgumentList ? ap.parent : null;
      final cls = call is InstanceCreationExpression ? call.constructorName.type.name.lexeme : (call is MethodInvocation ? call.methodName.name : '');
      if (cls != 'Text' && cls != 'SelectableText') return;
    }
    // The text and its arguments.
    String key;
    final args = <String>[];
    if (node is StringInterpolation) {
      final b = StringBuffer();
      for (final e in node.elements) {
        if (e is InterpolationString) {
          b.write(e.value);
        } else if (e is InterpolationExpression) {
          b.write('{${args.length}}');
          args.add(src.substring(e.expression.offset, e.expression.end));
        }
      }
      key = b.toString();
    } else if (node is AdjacentStrings) {
      // 'One line {a} ' 'and the next': one key, the values numbered through.
      final b = StringBuffer();
      for (final part in node.strings) {
        if (part is StringInterpolation) {
          for (final e in part.elements) {
            if (e is InterpolationString) {
              b.write(e.value);
            } else if (e is InterpolationExpression) {
              b.write('{${args.length}}');
              args.add(src.substring(e.expression.offset, e.expression.end));
            }
          }
        } else {
          b.write((part as SimpleStringLiteral).value);
        }
      }
      key = b.toString();
    } else {
      key = (node as SimpleStringLiteral).value;
    }
    if (_technical(key)) return;
    if (mixedOnly && !(node is AdjacentStrings && args.isNotEmpty)) return;
    if (!prose(key.replaceAll(RegExp(r'\{\d+\}'), ''))) return;
    // Const: required here, or droppable?
    Token? drop;
    for (AstNode? a = node.parent; a != null; a = a.parent) {
      if (a is VariableDeclarationList && a.isConst) { skippedCount++; left.add(key); return; }
      if (a is FieldDeclaration && a.fields.isConst) { skippedCount++; left.add(key); return; }
      if (a is ConstructorDeclaration && a.constKeyword != null) { skippedCount++; left.add(key); return; }
      if (a is FormalParameterDefaultClause || a is Annotation || a is SwitchCase || a is ConstantPattern ||
          a is EnumConstantArguments || a is ConstructorInitializer && false) { skippedCount++; left.add(key); return; }
      if (a is InstanceCreationExpression && a.keyword?.type == Keyword.CONST) drop = a.keyword;
      if (a is TypedLiteral && a.constKeyword != null) drop = a.constKeyword;
      if (a is FunctionBody || a is ClassMember) break;
    }
    // A const context without the keyword (inside a const constructor call higher up was handled; a
    // const constructor's initializer list or an implicitly const context we cannot drop): leave it.
    if (drop == null && node.inConstantContext) { skippedCount++; left.add(key); return; }
    if (drop != null) constDrops.add(drop);
    final call = args.isEmpty ? 'tr(${dartQuote(key)})' : 'tr(${dartQuote(key)}, [${args.join(', ')}])';
    edits.add(Edit(node.offset, node.end, call));
    keys.add(key);
    wrappedCount++;
  }
}
