import 'package:dawnchat/src/ui/admin/admin_base.dart';
import 'package:dawnchat/src/ui/admin/helpdesk_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sampleTickets = <Map<String, dynamic>>[
    {
      '_id': 't1',
      'subject': 'Harassment report in #general',
      'status': 'open',
      'priority': 'urgent',
      'user_id': 'u1',
      'user_name': 'Alice',
      'assigned_to': '',
      'report_id': 'r100',
    },
    {
      '_id': 't2',
      'subject': 'Account recovery appeal',
      'status': 'in_progress',
      'priority': 'high',
      'user_id': 'u2',
      'user_name': 'Bob',
      'assigned_to': 'staff_me',
      'assigned_to_name': 'ModMe',
    },
    {
      '_id': 't3',
      'subject': 'Question about server badges',
      'status': 'resolved',
      'priority': 'low',
      'user_id': 'u3',
      'user_name': 'Carol',
      'assigned_to': 'staff_other',
    },
  ];

  test('countHelpdeskQueues tallies Zammad saved views accurately', () {
    final counts = countHelpdeskQueues(
      sampleTickets,
      currentUserId: 'staff_me',
    );
    expect(counts[TicketQueue.unassigned], 1);
    expect(counts[TicketQueue.mine], 1);
    expect(counts[TicketQueue.open], 1);
    expect(counts[TicketQueue.inProgress], 1);
    expect(counts[TicketQueue.urgent], 2);
    expect(counts[TicketQueue.closed], 1);
    expect(counts[TicketQueue.all], 3);
  });

  test('filterHelpdeskTickets combines queue, priority, and text search', () {
    final urgentOpen = filterHelpdeskTickets(
      sampleTickets,
      queue: TicketQueue.unassigned,
      currentUserId: 'staff_me',
      priority: 'urgent',
      query: 'r100',
    );
    expect(urgentOpen.map((t) => t['_id']).toList(), ['t1']);

    final mineSearch = filterHelpdeskTickets(
      sampleTickets,
      queue: TicketQueue.mine,
      currentUserId: 'staff_me',
      query: 'bob',
    );
    expect(mineSearch.map((t) => t['_id']).toList(), ['t2']);

    final empty = filterHelpdeskTickets(
      sampleTickets,
      queue: TicketQueue.closed,
      currentUserId: 'staff_me',
      priority: 'urgent',
    );
    expect(empty, isEmpty);
  });

  test('filterHelpdeskTickets accepts the displayed #-prefixed ticket id', () {
    // The list renders ids as '#<tail>'; agents search what they see.
    final hashless = filterHelpdeskTickets(
      sampleTickets,
      queue: TicketQueue.all,
      currentUserId: 'staff_me',
      query: '#t1',
    );
    expect(hashless.map((t) => t['_id']).toList(), ['t1']);

    final bare = filterHelpdeskTickets(
      sampleTickets,
      queue: TicketQueue.all,
      currentUserId: 'staff_me',
      query: 't1',
    );
    expect(bare.map((t) => t['_id']).toList(), ['t1']);
  });

  test('formatAdminRelativeTime formats seconds, minutes, hours, days, and dates', () {
    final now = DateTime.utc(2026, 12, 21, 12, 0, 0);
    expect(
      formatAdminRelativeTime('2026-12-21T11:59:30Z', now: now),
      'just now',
    );
    expect(
      formatAdminRelativeTime('2026-12-21T11:45:00Z', now: now),
      '15m ago',
    );
    expect(
      formatAdminRelativeTime('2026-12-21T09:00:00Z', now: now),
      '3h ago',
    );
    expect(
      formatAdminRelativeTime('2026-12-19T12:00:00Z', now: now),
      '2d ago',
    );
    expect(
      formatAdminRelativeTime('2026-12-01T12:00:00Z', now: now),
      '2026-12-01',
    );
  });

  test('formatSnapshotPreview pretty-prints structured content safely', () {
    expect(formatSnapshotPreview('plain text'), 'plain text');
    expect(formatSnapshotPreview({'type': 'Message', 'id': 'm1'}), contains('"type": "Message"'));
    expect(formatSnapshotPreview(null), '');
  });
}
