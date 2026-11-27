/// Surgically updates conversation defaults in `config.yaml` while
/// preserving the user's comments, formatting, and key order.
///
/// The mechanics (symlink resolution, bootstrap, re-parse validation, atomic
/// write) live in [ConfigYamlWriter]; this class owns only the semantic
/// operations.
library;

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/config/config_file.dart';
import 'package:glue_harness/src/config/config_yaml_writer.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

class ConversationConfigWriter {
  ConversationConfigWriter(String configPath)
    : _writer = ConfigYamlWriter(
        path: configPath,
        validate: _validateConfigFile,
      );

  final ConfigYamlWriter _writer;

  void setModelAndReasoning(ModelRef model, ReasoningConfig reasoning) {
    _writer.mutate((editor, root) {
      editor.update(['active_model'], model.toString());
      _updateReasoning(editor, root, reasoning);
    });
  }

  void setReasoning(ReasoningConfig reasoning) {
    _writer.mutate((editor, root) => _updateReasoning(editor, root, reasoning));
  }

  void _updateReasoning(
    YamlEditor editor,
    Map<dynamic, dynamic> root,
    ReasoningConfig reasoning,
  ) {
    if (root['reasoning'] is Map) {
      editor
        ..update(['reasoning', 'effort'], reasoning.effort.name)
        ..update(['reasoning', 'show_thoughts'], reasoning.showThoughts);
      return;
    }
    editor.update(
      ['reasoning'],
      wrapAsYamlNode({
        'effort': reasoning.effort.name,
        'show_thoughts': reasoning.showThoughts,
      }, collectionStyle: CollectionStyle.BLOCK),
    );
  }

  /// The whole document must still deserialize into [ConfigFile].
  static void _validateConfigFile(String source) {
    final parsed = loadYaml(source);
    if (parsed is! Map) {
      throw const FormatException('document root is not a mapping');
    }
    ConfigFileMapper.fromMap(_stringKeyedMap(parsed));
  }
}

Map<String, dynamic> _stringKeyedMap(Map<dynamic, dynamic> source) => {
  for (final entry in source.entries)
    entry.key.toString(): _plainValue(entry.value),
};

Object? _plainValue(Object? value) => switch (value) {
  final Map<dynamic, dynamic> map => _stringKeyedMap(map),
  final List<dynamic> list => list.map(_plainValue).toList(),
  _ => value,
};
