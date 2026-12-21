import 'dart:convert';

/// Zammad-style saved queue views for the admin helpdesk.
enum TicketQueue {
  unassigned('Unassigned'),
  mine('Mine'),
  open('Open'),
  inProgress('In Progress'),
  urgent('High / Urgent'),
  closed('Closed'),
  all('All');

  const TicketQueue(this.label);
  final String label;
}

/// Reusable canned response / internal-note macro for helpdesk agents.
class TicketMacro {
  const TicketMacro({
    required this.name,
    required this.body,
    this.internal = false,
    this.nextStatus,
  });

  final String name;
  final String body;
  final bool internal;
  final String? nextStatus;
}

const List<TicketMacro> defaultHelpdeskMacros = [
  TicketMacro(
    name: 'Request more details',
    body:
        'Thanks for reaching out. Could you share any additional context, message links, or screenshots so we can investigate further?',
    nextStatus: 'in_progress',
  ),
  TicketMacro(
    name: 'Action taken & resolve',
    body:
        'Thank you for reporting this. We have reviewed the report and taken appropriate moderation action under our community guidelines.',
    nextStatus: 'resolved',
  ),
  TicketMacro(
    name: 'No violation found',
    body:
        'We reviewed the reported content and did not find a violation of DawnChat guidelines at this time. Please let us know if you encounter further issues.',
    nextStatus: 'resolved',
  ),
  TicketMacro(
    name: 'Escalate to Trust & Safety (Internal)',
    body:
        'Escalating to Trust & Safety for secondary review and account history check.',
    internal: true,
    nextStatus: 'in_progress',
  ),
];

/// Returns true when a ticket belongs to [queue] for [currentUserId].
bool ticketMatchesQueue(
  Map<String, dynamic> ticket,
  TicketQueue queue, {
  String? currentUserId,
}) {
  final status = '${ticket['status'] ?? ''}';
  final priority = '${ticket['priority'] ?? 'normal'}';
  final assigned = '${ticket['assigned_to'] ?? ''}'.trim();
  final active = status == 'open' || status == 'in_progress';

  return switch (queue) {
    TicketQueue.unassigned => active && assigned.isEmpty,
    TicketQueue.mine =>
      active && currentUserId != null && currentUserId.isNotEmpty && assigned == currentUserId,
    TicketQueue.open => status == 'open',
    TicketQueue.inProgress => status == 'in_progress',
    TicketQueue.urgent => active && (priority == 'urgent' || priority == 'high'),
    TicketQueue.closed => status == 'resolved' || status == 'closed',
    TicketQueue.all => true,
  };
}

/// Computes live ticket counts for every saved queue view.
Map<TicketQueue, int> countHelpdeskQueues(
  List<Map<String, dynamic>> tickets, {
  String? currentUserId,
}) {
  final counts = {for (final q in TicketQueue.values) q: 0};
  for (final t in tickets) {
    for (final q in TicketQueue.values) {
      if (ticketMatchesQueue(t, q, currentUserId: currentUserId)) {
        counts[q] = counts[q]! + 1;
      }
    }
  }
  return counts;
}

/// Filters [tickets] by saved [queue], optional [priority] filter, and search [query].
List<Map<String, dynamic>> filterHelpdeskTickets(
  List<Map<String, dynamic>> tickets, {
  required TicketQueue queue,
  String? currentUserId,
  String priority = '',
  String query = '',
}) {
  // Agents paste the displayed '#xxxxxxxx' form — the '#' is decoration
  // and the short id is the tail of the real id, so substring matching
  // works once the prefix is stripped.
  final q = query.trim().replaceFirst(RegExp(r'^#+'), '').toLowerCase();
  return tickets.where((t) {
    if (!ticketMatchesQueue(t, queue, currentUserId: currentUserId)) {
      return false;
    }
    if (priority.isNotEmpty && '${t['priority'] ?? 'normal'}' != priority) {
      return false;
    }
    if (q.isNotEmpty) {
      final hay = [
        t['_id'],
        t['subject'],
        t['user_id'],
        t['user_name'],
        t['assigned_to'],
        t['assigned_to_name'],
        t['report_id'],
        t['staff_notes'],
      ].whereType<Object>().join(' ').toLowerCase();
      if (!hay.contains(q)) return false;
    }
    return true;
  }).toList();
}

/// Formats a report snapshot payload into a readable snippet for the evidence card.
String formatSnapshotPreview(Object? content) {
  if (content == null) return '';
  if (content is String) return content;
  try {
    return const JsonEncoder.withIndent('  ').convert(content);
  } catch (_) {
    return '$content';
  }
}
