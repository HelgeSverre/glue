/// The read→edit→validate→write engine behind every `config.yaml` mutation.
///
/// Glue has two writers with different *semantics* (MCP server entries,
/// conversation defaults) but exactly one *mechanics*: follow symlinks,
/// bootstrap an absent file from the template, refuse a non-mapping root,
/// apply a scoped `yaml_edit` mutation, re-parse the result to prove the file
/// is still loadable, then replace it atomically.
///
/// Keeping the mechanics here means the symlink-cycle guard and the
/// owner-only atomic write exist once, and a new writer cannot accidentally
/// skip validation.
library;

import 'dart:io';

import 'package:glue_harness/src/config/config_template.dart';
import 'package:glue_harness/src/storage/file_utils.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

/// Thrown when a config edit is refused or cannot be completed.
class ConfigWriteError implements Exception {
  ConfigWriteError(this.message);

  final String message;

  @override
  String toString() => 'ConfigWriteError: $message';
}

/// Checks that [yamlSource] is still a loadable config; throws otherwise.
typedef ConfigFileValidator = void Function(String yamlSource);

class ConfigYamlWriter {
  /// Resolves [path] through any symlinks once, up front, so every later
  /// access (read, validate, atomic write) targets the real file.
  ConfigYamlWriter({
    required String path,
    required this.validate,
    this.subject = 'config.yaml',
    String Function()? template,
  }) : path = _resolveSymlinks(path, subject),
       _template = template ?? buildConfigTemplate;

  /// Absolute path of the real file (symlinks resolved).
  final String path;

  /// Domain validation applied to the edited source before it is written.
  final ConfigFileValidator validate;

  /// Name used in refusal messages, e.g. `config.yaml`.
  final String subject;

  final String Function() _template;

  File get file => File(path);

  /// Current contents, or the template when the file does not exist yet.
  String read() => file.existsSync() ? file.readAsStringSync() : _template();

  /// The parsed document root, or `null` when the document is empty or its
  /// root is not a mapping. Throws [ConfigWriteError] on malformed YAML.
  Map<dynamic, dynamic>? readRoot() {
    final parsed = _parse(read());
    return parsed is Map ? parsed : null;
  }

  /// Applies [operation] to the current document and writes the result.
  ///
  /// [operation] receives the parsed root (empty when the document was
  /// empty) so it can decide between `update` and `remove` on existing keys.
  void mutate(
    void Function(YamlEditor editor, Map<dynamic, dynamic> root) operation,
  ) {
    final original = read();
    final parsed = _parse(original);
    final root = switch (parsed) {
      final Map<dynamic, dynamic> map => map,
      null => <dynamic, dynamic>{},
      _ => throw ConfigWriteError(
        'Refusing to update $subject because its root is not a mapping.',
      ),
    };

    final editor = YamlEditor(
      parsed == null ? _appendEmptyMapping(original) : original,
    );
    operation(editor, root);
    final updated = editor.toString();
    _validateOrThrow(updated);
    atomicWrite(file, updated);
  }

  /// Replaces the whole file, after validating it.
  void replace(String content) {
    _validateOrThrow(content);
    atomicWrite(file, content);
  }

  void _validateOrThrow(String source) {
    try {
      validate(source);
    } on ConfigWriteError {
      rethrow;
    } on Exception catch (error) {
      throw ConfigWriteError(
        'Refusing to write: result would not parse ($error).',
      );
    }
  }

  Object? _parse(String source) {
    try {
      return loadYaml(source);
    } on Exception catch (error) {
      throw ConfigWriteError(
        'Refusing to update an invalid $subject ($error).',
      );
    }
  }

  String _appendEmptyMapping(String source) {
    final separator = source.isEmpty || source.endsWith('\n') ? '' : '\n';
    return '$source$separator{}\n';
  }

  /// Follows symlinks manually so a cycle is an error rather than a hang.
  static String _resolveSymlinks(String rawPath, String subject) {
    var current = p.normalize(p.absolute(rawPath));
    final visited = <String>{};
    while (FileSystemEntity.typeSync(current, followLinks: false) ==
        FileSystemEntityType.link) {
      if (!visited.add(current)) {
        throw ConfigWriteError(
          'Could not update $subject: symbolic link cycle detected.',
        );
      }
      final target = Link(current).targetSync();
      current = p.normalize(
        p.isAbsolute(target) ? target : p.join(p.dirname(current), target),
      );
    }
    return current;
  }
}
