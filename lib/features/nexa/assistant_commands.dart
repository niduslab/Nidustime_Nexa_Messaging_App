import 'package:flutter/material.dart';

/// "/" commands for the Timo composer. Port of the web `assistantCommands.js`:
/// each command is a ready-made question, so the backend stays the single place
/// that decides what a person may do. `needs` lists the backend tools that make
/// a command meaningful; it is shown only when `ai/capabilities` includes one of
/// them. `run` sends immediately, otherwise the text lands in the box for the
/// person to finish (`thenMention` also opens the "@" people picker).
class SlashCommand {
  const SlashCommand({
    required this.id,
    required this.forPersonas,
    required this.group,
    required this.icon,
    required this.title,
    required this.hint,
    required this.keywords,
    required this.needs,
    required this.prompt,
    this.run = false,
    this.thenMention = false,
    this.scope,
  });

  final String id;
  final List<String> forPersonas;
  final String group;
  final IconData icon;
  final String title;
  final String hint;
  final String keywords;
  final List<String> needs;
  final List<String>? scope;
  final String prompt;
  final bool run;
  final bool thenMention;
}

/// A person found by the "@" picker (name + employee code / email).
class AssistantPerson {
  const AssistantPerson(this.name, this.subtitle);
  final String name;
  final String subtitle;
}

const _all =['employee', 'supervisor', 'hr', 'admin'];

const _groups = {
  'employee': ['Me', 'Requests', 'Company', 'Assistant'],
  'supervisor': ['Team', 'Me', 'Requests', 'Company', 'Assistant'],
  'hr': ['Team', 'Company', 'Me', 'Requests', 'Assistant'],
  'admin': ['Team', 'Company', 'Me', 'Requests', 'Assistant'],
};

/// The backend only exposes a scope (all / team / own), not the web's selected
/// role, so the persona is inferred from it (same fallback the web uses for
/// tenant-made roles). Admin covers everything HR sees plus team productivity.
String personaFor(String? scope) => switch (scope) {
      'all' => 'admin',
      'team' => 'supervisor',
      _ => 'employee',
    };

/// "People" for company-wide roles, "Team" otherwise.
String groupLabel(String persona, String group) => group == 'Team' && (persona == 'hr' || persona == 'admin') ? 'People' : group;

const kSlashCommands = <SlashCommand>[
  // Me
  SlashCommand(id: 'leave', forPersonas: _all, group: 'Me', icon: Icons.event_note_rounded, title: 'Leave balance', hint: 'How much leave you have left', keywords: 'balance days vacation', needs: ['get_leave_balance'], prompt: 'How much leave do I have left this year?', run: true),
  SlashCommand(id: 'attendance', forPersonas: _all, group: 'Me', icon: Icons.event_available_rounded, title: 'My attendance', hint: 'This month, lates and absences', keywords: 'late present punch', needs: ['get_my_attendance'], prompt: 'Show my attendance this month', run: true),
  SlashCommand(id: 'wallet', forPersonas: _all, group: 'Me', icon: Icons.account_balance_wallet_outlined, title: 'Time wallet', hint: 'Banked and owed hours', keywords: 'balance hours makeup', needs: ['get_time_wallet'], prompt: 'What is my time wallet balance?', run: true),
  SlashCommand(id: 'meetings', forPersonas: _all, group: 'Me', icon: Icons.videocam_outlined, title: 'My meetings', hint: 'What is on your calendar today', keywords: 'calendar schedule today', needs: ['get_my_meetings'], prompt: 'What meetings do I have today?', run: true),

  // Requests
  SlashCommand(id: 'request-leave', forPersonas: _all, group: 'Requests', icon: Icons.edit_calendar_outlined, title: 'Request leave', hint: 'e.g. next Monday, or 5-7 March', keywords: 'apply book off vacation', needs: ['prepare_leave_request'], prompt: 'Book me leave for '),
  SlashCommand(id: 'overtime', forPersonas: _all, group: 'Requests', icon: Icons.alarm_add_rounded, title: 'Request overtime', hint: 'Say the date and hours', keywords: 'extra hours ot', needs: ['prepare_overtime_request'], prompt: 'Request overtime for '),
  SlashCommand(id: 'punch', forPersonas: _all, group: 'Requests', icon: Icons.fingerprint_rounded, title: 'Fix a punch', hint: 'Missed or wrong clock-in/out', keywords: 'forgot correction regularize', needs: ['prepare_punch_request'], prompt: 'I need to correct my punch for '),

  // Team
  SlashCommand(id: 'team', forPersonas: ['supervisor'], group: 'Team', icon: Icons.groups_outlined, title: 'Team today', hint: 'Who is in, late or away', keywords: 'attendance present', needs: ['get_team_attendance'], prompt: 'Who on my team is in today?', run: true),
  SlashCommand(id: 'absent', forPersonas: ['hr', 'admin'], group: 'Team', icon: Icons.person_off_outlined, title: 'Absent today', hint: 'Company-wide', keywords: 'missing leave off', needs: ['get_team_attendance'], scope: ['all'], prompt: 'Who is absent today?', run: true),
  SlashCommand(id: 'approvals', forPersonas: ['supervisor', 'hr', 'admin'], group: 'Team', icon: Icons.checklist_rounded, title: 'Needs my approval', hint: 'Leave, overtime and punch requests', keywords: 'pending requests approve', needs: ['get_pending_approvals'], prompt: 'What needs my approval?', run: true),
  SlashCommand(id: 'productivity', forPersonas: ['supervisor', 'admin'], group: 'Team', icon: Icons.trending_up_rounded, title: 'Team productivity', hint: 'This week', keywords: 'performance output', needs: ['get_productivity'], scope: ['team', 'all'], prompt: 'How productive was my team this week?', run: true),
  SlashCommand(id: 'find', forPersonas: ['supervisor', 'hr', 'admin'], group: 'Team', icon: Icons.search_rounded, title: 'Find an employee', hint: 'By name, department or role', keywords: 'search directory who', needs: ['search_employees'], prompt: 'Find employee ', thenMention: true),
  SlashCommand(id: 'where', forPersonas: ['supervisor', 'hr', 'admin'], group: 'Team', icon: Icons.place_outlined, title: 'Where is…', hint: 'Check an employee right now', keywords: 'location whereabouts', needs: ['where_is_employee'], prompt: 'Where is ', thenMention: true),
  SlashCommand(id: 'insights', forPersonas: ['hr', 'admin'], group: 'Team', icon: Icons.insights_rounded, title: 'Employee insights', hint: 'Attendance patterns and signals', keywords: 'signals risk burnout', needs: ['get_employee_signals'], prompt: 'Show insights for ', thenMention: true),

  // Company
  SlashCommand(id: 'holidays', forPersonas: _all, group: 'Company', icon: Icons.card_giftcard_rounded, title: 'Next holiday', hint: 'Company calendar', keywords: 'calendar off day', needs: ['get_company_calendar'], prompt: 'When is the next holiday?', run: true),
  SlashCommand(id: 'add-holiday', forPersonas: ['hr', 'admin'], group: 'Company', icon: Icons.edit_calendar_outlined, title: 'Add a holiday', hint: 'Say the date and name', keywords: 'create calendar', needs: ['prepare_add_holiday'], prompt: 'Add a holiday on '),
  SlashCommand(id: 'policy', forPersonas: _all, group: 'Company', icon: Icons.description_outlined, title: 'Company policy', hint: 'Ask about any policy', keywords: 'rules handbook', needs: ['search_company_policy'], prompt: 'What is the company policy on '),

  // Assistant
  SlashCommand(id: 'note', forPersonas: _all, group: 'Assistant', icon: Icons.sticky_note_2_outlined, title: 'Save a note', hint: 'Jot something down', keywords: 'remind memo', needs: ['prepare_note'], prompt: 'Save a note: '),
  SlashCommand(id: 'remember', forPersonas: _all, group: 'Assistant', icon: Icons.psychology_outlined, title: 'Remember this', hint: 'Teach the assistant about you', keywords: 'memory preference', needs: ['remember_about_me'], prompt: 'Remember that '),
];

/// Commands this person may see, filtered by what they typed after "/".
List<SlashCommand> commandsFor({required List<String> tools, required String? scope, required String query}) {
  final have = tools.toSet();
  final persona = personaFor(scope);
  final q = query.toLowerCase();
  final order = _groups[persona]!;

  final list = <(int, SlashCommand)>[
    for (var i = 0; i < kSlashCommands.length; i++) (i, kSlashCommands[i]),
  ].where((e) {
    final c = e.$2;
    if (!c.forPersonas.contains(persona)) return false;
    if (!c.needs.any(have.contains)) return false;
    if (c.scope != null && !c.scope!.contains(scope)) return false;
    if (q.isEmpty) return true;
    return '${c.id} ${c.title} ${c.keywords}'.toLowerCase().contains(q);
  }).toList();

  list.sort((x, y) {
    final xs = q.isNotEmpty && x.$2.id.startsWith(q) ? 0 : 1;
    final ys = q.isNotEmpty && y.$2.id.startsWith(q) ? 0 : 1;
    if (xs != ys) return xs - ys;
    final gx = order.indexOf(x.$2.group);
    final gy = order.indexOf(y.$2.group);
    if (gx != gy) return gx - gy;
    return x.$1 - y.$1;
  });
  return [for (final e in list) e.$2];
}

/// Whether the caller can look people up (enables the "@" picker).
bool canMention(List<String> tools) => const ['search_employees', 'where_is_employee', 'get_employee_signals'].any(tools.contains);
