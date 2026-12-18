import 'dart:io';

import 'package:fl_clash/common/agent_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('adds the rules after what the file already says', () {
    expect(
      withAgentRules('# Mine\n\nKeep this.\n'),
      '# Mine\n\nKeep this.\n\n$agentRules',
    );
    expect(withAgentRules(''), agentRules);
  });

  test('replaces an older wording where it stands', () {
    const text = '# Mine\n\n$agentRulesBegin\nold\n$agentRulesEnd\n\n# After\n';
    final updated = withAgentRules(text);
    expect(updated, '# Mine\n\n${agentRules.trimRight()}\n\n# After\n');
    expect(withAgentRules(updated), updated);
  });

  test('takes the rules out and keeps the rest', () {
    expect(withoutAgentRules(withAgentRules('# Mine\n')), '# Mine\n');
    expect(withoutAgentRules('# A\n\n$agentRules\n# B\n'), '# A\n\n# B\n');
    expect(withoutAgentRules(agentRules), '');
    expect(withoutAgentRules('# Mine\n'), '# Mine\n');
  });

  group('on disk', () {
    late Directory home;

    setUp(() => home = Directory.systemTemp.createTempSync('agent-rules-'));
    tearDown(() => home.deleteSync(recursive: true));

    File rules(RuleAgent agent) =>
        File(p.join(home.path, agent.folder, agent.file));

    test(
      'writes only for installed agents and takes out what it added',
      () async {
        Directory(p.join(home.path, '.claude')).createSync();
        rules(RuleAgent.claudeCode).writeAsStringSync('# Mine\n');
        Directory(p.join(home.path, '.gemini')).createSync();

        var state = await readAgentRules(home.path);
        expect(state.installed, [RuleAgent.claudeCode, RuleAgent.antigravity]);
        expect(state.on, isFalse);

        await writeAgentRules(home.path, on: true);
        expect(
          rules(RuleAgent.claudeCode).readAsStringSync(),
          '# Mine\n\n$agentRules',
        );
        expect(rules(RuleAgent.antigravity).readAsStringSync(), agentRules);
        expect(Directory(p.join(home.path, '.codex')).existsSync(), isFalse);
        state = await readAgentRules(home.path);
        expect(state.on, isTrue);

        await writeAgentRules(home.path, on: false);
        expect(rules(RuleAgent.claudeCode).readAsStringSync(), '# Mine\n');
        expect(rules(RuleAgent.antigravity).existsSync(), isFalse);
        state = await readAgentRules(home.path);
        expect(state.on, isFalse);
      },
    );

    test('rules written in one agent count as on for all of them', () async {
      Directory(p.join(home.path, '.codex')).createSync();
      Directory(p.join(home.path, '.gemini')).createSync();
      rules(RuleAgent.antigravity).writeAsStringSync(agentRules);

      expect((await readAgentRules(home.path)).on, isTrue);
      await writeAgentRules(home.path, on: true);
      expect(rules(RuleAgent.codex).readAsStringSync(), agentRules);
    });
  });
}
