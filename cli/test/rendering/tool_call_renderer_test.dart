import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/rendering/block_renderer.dart';
import 'package:test/test.dart';

void main() {
  late BlockRenderer renderer;

  setUp(() {
    renderer = BlockRenderer(100);
  });

  group('renderToolCallRef across all 12 Glue tool types', () {
    test('read_file renders OSC 8 path, line count, and byte size', () {
      final out = renderer.renderToolCallRef(
        ToolCallRenderState(
          name: 'read_file',
          args: const {'path': 'cli/lib/src/ui/status_bar.dart'},
          phase: ToolCallPhase.done,
          resultSuccess: true,
          resultMetadata: const {
            'path': 'cli/lib/src/ui/status_bar.dart',
            'line_count': 72,
            'bytes': 2150,
          },
        ),
      );
      final plain = stripAnsi(out);
      expect(plain, contains('✓'));
      expect(plain, contains('read'));
      expect(plain, contains('cli/lib/src/ui/status_bar.dart'));
      expect(plain, contains('72 lines'));
      expect(plain, contains('2.1 KB'));
      expect(out, contains('\x1b]8;;file://'));
      expect(out, isNot(contains('\x1b[0m')));
    });

    test('list_directory renders entry count and capped suffix', () {
      final out = renderer.renderToolCallRef(
        ToolCallRenderState(
          name: 'list_directory',
          args: const {'path': 'cli/lib/src/ui'},
          phase: ToolCallPhase.done,
          resultSuccess: true,
          resultMetadata: const {'entry_count': 200, 'capped': true},
        ),
      );
      final plain = stripAnsi(out);
      expect(plain, contains('list'));
      expect(plain, contains('200+ entries'));
    });

    test('grep renders pattern, path, and match count', () {
      final out = renderer.renderToolCallRef(
        ToolCallRenderState(
          name: 'grep',
          args: const {'pattern': 'bg256', 'path': 'cli/lib'},
          phase: ToolCallPhase.done,
          resultSuccess: true,
          resultMetadata: const {'match_count': 3},
        ),
      );
      final plain = stripAnsi(out);
      expect(plain, contains('grep'));
      expect(plain, contains('"bg256" in cli/lib'));
      expect(plain, contains('3 matches'));
    });

    test('edit_file renders +add/-del counts and inline unified diff', () {
      final out = renderer.renderToolCallRef(
        ToolCallRenderState(
          name: 'edit_file',
          args: const {'path': 'lib/a.dart'},
          phase: ToolCallPhase.done,
          resultSuccess: true,
          duration: const Duration(milliseconds: 18),
          resultMetadata: const {
            'path': 'lib/a.dart',
            'old_lines': 1,
            'new_lines': 2,
            'is_new_file': false,
            'diff': {
              'path': 'lib/a.dart',
              'old_text': 'a\nold_line\nc\n',
              'new_text': 'a\nnew_line_1\nnew_line_2\nc\n',
            },
          },
        ),
      );
      final plain = stripAnsi(out);
      expect(plain, contains('edit'));
      expect(plain, contains('+2 -1'));
      expect(plain, contains('-old_line'));
      expect(plain, contains('+new_line_1'));
      expect(plain, contains('+new_line_2'));
    });

    test('write_file renders created status and line/byte metrics', () {
      final out = renderer.renderToolCallRef(
        ToolCallRenderState(
          name: 'write_file',
          args: const {'path': 'lib/new.dart'},
          phase: ToolCallPhase.done,
          resultSuccess: true,
          resultMetadata: const {
            'is_new_file': true,
            'line_count': 40,
            'bytes': 1200,
          },
        ),
      );
      final plain = stripAnsi(out);
      expect(plain, contains('write'));
      expect(plain, contains('created'));
      expect(plain, contains('40 lines'));
    });

    test('bash renders exit code, duration, and bounded stderr on failure', () {
      final out = renderer.renderToolCallRef(
        ToolCallRenderState(
          name: 'bash',
          args: const {'command': 'dart analyze'},
          phase: ToolCallPhase.error,
          resultSuccess: false,
          duration: const Duration(milliseconds: 1500),
          resultContent:
              'STDERR: line 1\nline 2\nline 3\nline 4\nline 5\nExit code: 1\n',
          resultMetadata: const {'exit_code': 1},
        ),
      );
      final plain = stripAnsi(out);
      expect(plain, contains('✗'));
      expect(plain, contains('exit 1'));
      expect(plain, contains('1.5s'));
      expect(plain, contains('line 1'));
      expect(plain, contains('+1 more line'));
    });

    test(
      'web_search, web_fetch, and web_browser surface URL/title/PNG meta',
      () {
        final search = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'web_search',
              args: const {'query': 'ansi 256 colors'},
              phase: ToolCallPhase.done,
              resultSuccess: true,
              duration: const Duration(milliseconds: 600),
              resultMetadata: const {'provider': 'brave'},
            ),
          ),
        );
        expect(search, contains('search'));
        expect(search, contains('"ansi 256 colors"'));
        expect(search, contains('brave'));

        final fetchRaw = renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'web_fetch',
            args: const {'url': 'https://example.com/sgr'},
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {'title': 'SGR Docs', 'bytes': 4096},
          ),
        );
        expect(fetchRaw, contains('\x1b]8;;https://example.com/sgr\x07'));
        expect(stripAnsi(fetchRaw), contains('"SGR Docs"'));
        expect(stripAnsi(fetchRaw), contains('4.0 KB'));

        final browser = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'web_browser',
              args: const {'action': 'screenshot', 'selector': '#sidebar'},
              phase: ToolCallPhase.done,
              resultSuccess: true,
              resultMetadata: const {
                'action': 'screenshot',
                'image_bytes': 20480,
              },
            ),
          ),
        );
        expect(browser, contains('browser'));
        expect(browser, contains('screenshot #sidebar'));
        expect(browser, contains('PNG · 20.0 KB'));
      },
    );

    test(
      'skill, subagents, and MCP tools render cleanly including auth expired',
      () {
        final skill = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'skill',
              args: const {'name': 'idiomatic-rust'},
              phase: ToolCallPhase.done,
              resultSuccess: true,
              resultMetadata: const {
                'skill_name': 'idiomatic-rust',
                'found': true,
              },
            ),
          ),
        );
        expect(skill, contains('skill'));
        expect(skill, contains('activated'));

        final sub = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'spawn_parallel_subagents',
              args: const {
                'tasks': ['Audit headers', 'Audit json'],
              },
              phase: ToolCallPhase.done,
              resultSuccess: true,
              duration: const Duration(seconds: 4),
              resultMetadata: const {'task_count': 2},
            ),
          ),
        );
        expect(sub, contains('subagent'));
        expect(sub, contains('2 parallel'));

        final mcpAuth = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'linear__list_issues',
              args: const {'team': 'ENG'},
              phase: ToolCallPhase.error,
              resultSuccess: false,
              resultMetadata: const {
                'mcp.server_id': 'linear',
                'mcp.tool': 'list_issues',
                'mcp.failure_reason': 'auth_expired',
              },
            ),
          ),
        );
        expect(mcpAuth, contains('mcp'));
        expect(mcpAuth, contains('linear · list_issues'));
        expect(mcpAuth, contains('auth expired (/mcp auth)'));
      },
    );

    test('sanitizes untrusted terminal control escapes in args and errors', () {
      final out = renderer.renderToolCallRef(
        ToolCallRenderState(
          name: 'bash',
          args: const {'command': 'echo \x1b]52;c;evil\x07\x1b[2J'},
          phase: ToolCallPhase.error,
          resultSuccess: false,
          resultContent: 'boom \x1b]52;c;bad\x07\x1b[6n',
          resultMetadata: const {'exit_code': 2},
        ),
      );
      expect(out, isNot(contains('\x1b]52')));
      expect(out, isNot(contains('\x1b[2J')));
      expect(out, isNot(contains('\x1b[6n')));
    });

    test(
      'tool_search renders query, list all, server filter, and match count',
      () {
        final queried = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'tool_search',
              args: const {'query': 'pull request', 'server': 'github'},
              phase: ToolCallPhase.done,
              resultSuccess: true,
              resultMetadata: const {'query': 'pull request', 'match_count': 3},
            ),
          ),
        );
        expect(queried, contains('tool search'));
        expect(queried, contains('"pull request" server:github'));
        expect(queried, contains('3 matches'));

        final listed = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'tool_search',
              args: const {},
              phase: ToolCallPhase.done,
              resultSuccess: true,
              resultMetadata: const {'match_count': 1},
            ),
          ),
        );
        expect(listed, contains('tool search'));
        expect(listed, contains('list all'));
        expect(listed, contains('1 match'));
      },
    );

    test(
      'call_tool unwraps built-in and MCP targets, primary args, and details',
      () {
        final searchOut = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'call_tool',
              args: const {
                'name': 'web_search',
                'arguments': {'query': 'dart 3.14'},
              },
              phase: ToolCallPhase.done,
              resultSuccess: true,
              duration: const Duration(milliseconds: 450),
              resultMetadata: const {
                'deferred.target': 'web_search',
                'provider': 'brave',
              },
            ),
          ),
        );
        expect(searchOut, contains('call'));
        expect(searchOut, contains('web_search "dart 3.14"'));
        expect(searchOut, contains('brave'));

        final fetchRaw = renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'call_tool',
            args: const {
              'name': 'web_fetch',
              'arguments': {'url': 'https://example.com/guide'},
            },
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {
              'deferred.target': 'web_fetch',
              'title': 'Guide',
              'bytes': 2048,
            },
          ),
        );
        expect(fetchRaw, contains('\x1b]8;;https://example.com/guide\x07'));
        expect(
          stripAnsi(fetchRaw),
          contains('web_fetch https://example.com/guide'),
        );
        expect(stripAnsi(fetchRaw), contains('"Guide"'));
        expect(stripAnsi(fetchRaw), contains('2.0 KB'));

        final editOut = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'call_tool',
              args: const {
                'name': 'edit_file',
                'arguments': {'path': 'lib/x.dart'},
              },
              phase: ToolCallPhase.done,
              resultSuccess: true,
              resultMetadata: const {
                'deferred.target': 'edit_file',
                'is_new_file': false,
                'diff': {
                  'path': 'lib/x.dart',
                  'old_text': 'old\n',
                  'new_text': 'new\n',
                },
              },
            ),
          ),
        );
        expect(editOut, contains('edit_file lib/x.dart'));
        expect(editOut, contains('+1 -1'));
        expect(editOut, contains('-old'));
        expect(editOut, contains('+new'));

        final mcpOut = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'call_tool',
              args: const {
                'name': 'linear__list_issues',
                'arguments': {'query': 'memory leak'},
              },
              phase: ToolCallPhase.done,
              resultSuccess: true,
              resultContent: 'x' * 512,
              resultMetadata: const {
                'deferred.target': 'linear__list_issues',
                'mcp.server': 'linear',
                'mcp.server_id': 'linear',
                'mcp.tool': 'list_issues',
              },
            ),
          ),
        );
        expect(mcpOut, contains('call'));
        expect(mcpOut, contains('linear:list_issues "memory leak"'));
        expect(mcpOut, contains('512 B'));
        expect(mcpOut, isNot(contains('call_tool')));

        final mcpAuthOut = stripAnsi(
          renderer.renderToolCallRef(
            ToolCallRenderState(
              name: 'call_tool',
              args: const {'name': 'linear__list_issues'},
              phase: ToolCallPhase.error,
              resultSuccess: false,
              resultContent: 'Error: unauthorized',
              resultMetadata: const {
                'deferred.target': 'linear__list_issues',
                'mcp.server': 'linear',
                'mcp.tool': 'list_issues',
                'mcp.failure_reason': 'auth_expired',
              },
            ),
          ),
        );
        expect(mcpAuthOut, contains('linear:list_issues'));
        expect(mcpAuthOut, contains('auth expired (/mcp auth)'));
        expect(mcpAuthOut, contains('Error: unauthorized'));
      },
    );

    test('skill renders query mode as skill search with match count', () {
      final out = stripAnsi(
        renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'skill',
            args: const {'query': 'rust clippy'},
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {
              'query': 'rust clippy',
              'match_count': 2,
              'skill_count': 40,
            },
          ),
        ),
      );
      expect(out, contains('skill search'));
      expect(out, contains('"rust clippy"'));
      expect(out, contains('2 matches'));
    });

    test('glob renders pattern, optional path, file count, and truncation', () {
      final simple = stripAnsi(
        renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'glob',
            args: const {'pattern': '**/*.dart'},
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {'match_count': 12, 'truncated': false},
          ),
        ),
      );
      expect(simple, contains('glob'));
      expect(simple, contains('**/*.dart'));
      expect(simple, contains('12 files'));

      final scopedTrunc = stripAnsi(
        renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'glob',
            args: const {'pattern': '*.md', 'path': 'docs'},
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {
              'match_count': 150,
              'shown_count': 100,
              'truncated': true,
            },
          ),
        ),
      );
      expect(scopedTrunc, contains('*.md in docs'));
      expect(scopedTrunc, contains('100/150 files'));

      final unwrapped = stripAnsi(
        renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'call_tool',
            args: const {
              'name': 'glob',
              'arguments': {'pattern': 'lib/**/*.dart', 'path': 'cli'},
            },
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {
              'deferred.target': 'glob',
              'match_count': 1,
              'truncated': false,
            },
          ),
        ),
      );
      expect(unwrapped, contains('glob lib/**/*.dart in cli'));
      expect(unwrapped, contains('1 file'));
    });

    test(
      'read_file renders line ranges with clean file link and slice chip',
      () {
        final raw = renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'read_file',
            args: const {
              'path': 'lib/large.dart',
              'start_line': 10,
              'end_line': 50,
            },
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {
              'path': 'lib/large.dart',
              'line_count': 2000,
              'start_line': 10,
              'end_line': 50,
              'bytes': 64000,
              'truncated': false,
            },
          ),
        );
        final plain = stripAnsi(raw);
        expect(plain, contains('read'));
        expect(plain, contains('lib/large.dart:10-50'));
        expect(plain, contains('41/2000 lines'));
        expect(raw, contains('\x1b]8;;file://'));
        expect(raw, isNot(contains('large.dart:10-50\x07')));
      },
    );

    test('grep renders glob filter, files_only, and truncated counts', () {
      final out = stripAnsi(
        renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'grep',
            args: const {
              'pattern': 'TODO',
              'path': 'cli/lib',
              'glob': '*.dart',
              'files_only': true,
            },
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {
              'match_count': 250,
              'shown_count': 100,
              'truncated': true,
              'files_only': true,
              'glob': '*.dart',
            },
          ),
        ),
      );
      expect(out, contains('"TODO" in cli/lib (*.dart) [files]'));
      expect(out, contains('100/250 files'));
    });

    test('edit_file renders multi-edit count and replace_all badge', () {
      final multi = stripAnsi(
        renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'edit_file',
            args: const {
              'path': 'lib/a.dart',
              'edits': [
                {'old_string': 'a', 'new_string': 'A'},
                {'old_string': 'b', 'new_string': 'B'},
                {'old_string': 'c', 'new_string': 'C'},
              ],
            },
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {
              'path': 'lib/a.dart',
              'edit_count': 3,
              'is_new_file': false,
              'diff': {
                'path': 'lib/a.dart',
                'old_text': 'a\nb\nc\n',
                'new_text': 'A\nB\nC\n',
              },
            },
          ),
        ),
      );
      expect(multi, contains('3 edits'));
      expect(multi, contains('+3 -3'));

      final replaceAll = stripAnsi(
        renderer.renderToolCallRef(
          ToolCallRenderState(
            name: 'edit_file',
            args: const {
              'path': 'lib/b.dart',
              'old_string': 'foo',
              'new_string': 'bar',
              'replace_all': true,
            },
            phase: ToolCallPhase.done,
            resultSuccess: true,
            resultMetadata: const {
              'path': 'lib/b.dart',
              'edit_count': 4,
              'replace_all': true,
              'is_new_file': false,
              'diff': {
                'path': 'lib/b.dart',
                'old_text': 'foo\nfoo\nfoo\nfoo\n',
                'new_text': 'bar\nbar\nbar\nbar\n',
              },
            },
          ),
        ),
      );
      expect(replaceAll, contains('all (4)'));
      expect(replaceAll, contains('+4 -4'));
    });
  });
}
