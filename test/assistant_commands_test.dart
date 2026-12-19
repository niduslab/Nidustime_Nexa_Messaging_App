import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/features/nexa/assistant_commands.dart';

void main() {
  const employeeTools = ['get_leave_balance', 'get_my_attendance', 'prepare_leave_request', 'get_team_attendance'];
  const adminTools = [...employeeTools, 'search_employees', 'get_pending_approvals', 'get_productivity'];

  List<String> ids(String? scope, List<String> tools, [String q = '']) => commandsFor(tools: tools, scope: scope, query: q).map((c) => c.id).toList();

  test('employee sees only own commands the backend allows', () {
    final r = ids('own', employeeTools);
    expect(r, containsAll(['leave', 'attendance', 'request-leave']));
    expect(r, isNot(contains('team'))); // supervisor only
    expect(r, isNot(contains('find')));
    expect(r, isNot(contains('wallet'))); // tool not granted
  });

  test('company-wide scope gets people commands and absent', () {
    final r = ids('all', adminTools);
    expect(r, containsAll(['absent', 'approvals', 'find', 'productivity']));
    expect(r.first, 'absent'); // Team group leads for admins
  });

  test('query filters and prefix matches lead', () {
    expect(ids('all', adminTools, 'ap').first, 'approvals');
    expect(ids('own', employeeTools, 'zzz'), isEmpty);
  });

  test('canMention needs a lookup tool', () {
    expect(canMention(employeeTools), isFalse);
    expect(canMention(adminTools), isTrue);
  });

  test('persona from scope', () {
    expect(personaFor('all'), 'admin');
    expect(personaFor('team'), 'supervisor');
    expect(personaFor(null), 'employee');
  });
}
