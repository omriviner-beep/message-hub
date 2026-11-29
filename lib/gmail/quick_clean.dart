/// Ready-made cleanup suggestions computed from the scanned mail.
library;

import 'classifier.dart';

enum CleanKind { promotions, social, newsletters, notifications, unopenedLists, large }

class CleanSuggestion {
  final CleanKind kind;
  final String title;
  final String description;
  final List<MailMeta> mail;
  final Set<String>? categories; // for "review" (opens the category list pre-filtered)
  final int? olderThanDays;
  final bool oneTap; // safe to clean straight from the card

  const CleanSuggestion({
    required this.kind,
    required this.title,
    required this.description,
    required this.mail,
    this.categories,
    this.olderThanDays,
    this.oneTap = true,
  });

  int get bytes => mail.fold(0, (a, m) => a + m.size);
}

class MailingList {
  final String sender;
  final String name;
  final List<MailMeta> mail;
  const MailingList(this.sender, this.name, this.mail);

  int get unread => mail.where((m) => m.isUnread).length;
  bool get neverOpened => mail.isNotEmpty && unread == mail.length;
  DateTime get latest => mail.map((m) => m.date).reduce((a, b) => a.isAfter(b) ? a : b);
  int get bytes => mail.fold(0, (a, m) => a + m.size);
}

/// Mail that may be cleaned in bulk: not starred, not Gmail-"important", not sent,
/// and not in a protected (people) category.
bool cleanable(MailMeta m, Taxonomy tax) =>
    !m.isStarred && !m.isImportant && !m.isSent && !tax.isProtected(m.category ?? 'other');

/// Senders with a List-Unsubscribe header, biggest first.
List<MailingList> mailingLists(List<MailMeta> mail, Taxonomy tax) {
  final by = <String, List<MailMeta>>{};
  for (final m in mail) {
    if (m.listUnsubscribe.isNotEmpty && !m.isSent && !tax.isProtected(m.category ?? 'other')) {
      by.putIfAbsent(m.sender, () => []).add(m);
    }
  }
  return [
    for (final e in by.entries)
      MailingList(e.key, e.value.map((m) => m.senderName).firstWhere((n) => n.isNotEmpty, orElse: () => e.key), e.value),
  ]..sort((a, b) => b.mail.length.compareTo(a.mail.length));
}

List<CleanSuggestion> suggestCleanups(List<MailMeta> mail, Taxonomy tax, {DateTime? now}) {
  final t = now ?? DateTime.now();
  bool olderThan(MailMeta m, int days) => m.date.isBefore(t.subtract(Duration(days: days)));
  List<MailMeta> inCat(MailCategory c, int days) {
    if (!tax.exists(c.name)) return const [];
    final keys = tax.subtree(c.name);
    return [for (final m in mail) if (keys.contains(m.category) && olderThan(m, days) && cleanable(m, tax)) m];
  }

  final out = <CleanSuggestion>[
    CleanSuggestion(
      kind: CleanKind.promotions,
      title: 'פרסומות ישנות מחודש',
      description: 'מבצעים והנחות שכבר לא רלוונטיים',
      mail: inCat(MailCategory.promotions, 30),
      categories: tax.subtree(MailCategory.promotions.name),
      olderThanDays: 30,
    ),
    CleanSuggestion(
      kind: CleanKind.social,
      title: 'התראות מרשתות חברתיות ישנות מחודש',
      description: 'פייסבוק, לינקדאין, אינסטגרם וכו\'',
      mail: inCat(MailCategory.social, 30),
      categories: tax.subtree(MailCategory.social.name),
      olderThanDays: 30,
    ),
    CleanSuggestion(
      kind: CleanKind.newsletters,
      title: 'ניוזלטרים ישנים מ-3 חודשים',
      description: 'רשימות תפוצה שכבר עברו',
      mail: inCat(MailCategory.newsletters, 90),
      categories: tax.subtree(MailCategory.newsletters.name),
      olderThanDays: 90,
    ),
    CleanSuggestion(
      kind: CleanKind.notifications,
      title: 'התראות אוטומטיות ישנות מ-3 חודשים',
      description: 'קודי אימות, עדכוני מערכת, "no-reply"',
      mail: inCat(MailCategory.notifications, 90),
      categories: tax.subtree(MailCategory.notifications.name),
      olderThanDays: 90,
    ),
  ];

  final unopened = mailingLists(mail, tax).where((l) => l.neverOpened && l.mail.length >= 3).toList();
  out.add(CleanSuggestion(
    kind: CleanKind.unopenedLists,
    title: '${unopened.length} רשימות תפוצה שלא פתחת אף מייל מהן',
    description: 'ביטול מנוי בלחיצה, ומחיקת המיילים שכבר הגיעו',
    mail: [for (final l in unopened) ...l.mail.where((m) => cleanable(m, tax))],
    oneTap: false,
  ));

  // Large mail can be from anyone, so it is review-only.
  final large = [for (final m in mail) if (m.size >= 5 << 20 && !m.isSent && !m.isStarred) m]
    ..sort((a, b) => b.size.compareTo(a.size));
  out.add(CleanSuggestion(
    kind: CleanKind.large,
    title: 'מיילים גדולים (מעל 5MB)',
    description: 'בדרך כלל קבצים מצורפים. אלה תופסים הכי הרבה מקום ב-Google',
    mail: large,
    oneTap: false,
  ));

  return out.where((s) => s.mail.isNotEmpty).toList();
}
