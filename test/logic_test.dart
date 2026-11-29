import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:message_hub/core/db.dart';
import 'package:message_hub/core/models.dart';
import 'package:message_hub/core/native.dart';
import 'package:message_hub/core/settings.dart';
import 'package:message_hub/core/stats.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:message_hub/gmail/classifier.dart';
import 'package:message_hub/gmail/gmail_service.dart';
import 'package:message_hub/gmail/quick_clean.dart';
import 'package:message_hub/gmail/unsubscribe.dart';
import 'package:message_hub/sms/sms_screen.dart' show isAutomatedSender;
import 'package:message_hub/whatsapp/chat_parser.dart';
import 'package:message_hub/whatsapp/media_scanner.dart';
import 'package:message_hub/whatsapp/wa_events.dart';
import 'package:googleapis/gmail/v1.dart' show DetailedApiRequestError;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

MsgEvent ev(DateTime t, {bool out = false, String c = 'x', int b = 0}) =>
    MsgEvent(time: t, outgoing: out, source: Source.sms, contact: c, bytes: b);

void main() {
  quotaTests();
  taxonomyTests();
  scanScopeTests();
  cleanupTests();
  group('stats', () {
    final now = DateTime(2026, 11, 26, 15);
    final events = [
      ev(DateTime(2026, 11, 26, 9)),
      ev(DateTime(2026, 11, 26, 10), out: true, c: 'y'),
      ev(DateTime(2026, 11, 24, 23, 59), b: 100),
      ev(DateTime(2026, 11, 20), b: 999), // outside 7-day window? (20..26 is 7 days) -> inside
      ev(DateTime(2026, 11, 19)), // outside
    ];

    test('daily series is zero-filled and oldest first', () {
      final s = dailySeries(events, days: 7, now: now);
      expect(s.length, 7);
      expect(s.first.day, DateTime(2026, 11, 20));
      expect(s.last.day, DateTime(2026, 11, 26));
      expect(s.last.incoming, 1);
      expect(s.last.outgoing, 1);
      expect(s[4].total, 1); // 24th
      expect(s[5].total, 0);
    });

    test('summary', () {
      final sum = summarize(events, days: 7, now: now);
      expect(sum.total, 4);
      expect(sum.outgoing, 1);
      expect(sum.today, 2);
      expect(sum.bytes, 1099);
      expect(sum.busiestDay!.day, DateTime(2026, 11, 26));
    });

    test('series across DST change keeps one bar per day', () {
      final s = dailySeries([], days: 60, now: DateTime(2026, 11, 26));
      expect(s.map((d) => d.day).toSet().length, 60);
      expect(s.every((d) => d.day.hour == 0), isTrue);
    });

    test('top contacts and hours', () {
      final t = topContacts(events);
      expect(t.first.contact, 'x');
      expect(t.first.incoming, 4);
      expect(hourHistogram(events)[9], 1);
    });
  });

  group('gmail classifier', () {
    final clf = MailClassifier(
      const ClassifierConfig(
        myAddresses: {'me@gmail.com'},
        familyAddresses: {'mom@gmail.com'},
        familyNames: ['כהן'],
        friendAddresses: {'buddy@yahoo.com'},
        extraRules: {MailCategory.promotions: Rules(domains: ['myshop.co.il'])},
      ),
      contacted: {'dana@gmail.com', 'me@gmail.com'},
    );
    MailMeta m(String from, String subject, {String name = '', List<String> labels = const [], String unsub = ''}) =>
        MailMeta(id: from + subject, sender: from, senderName: name, subject: subject, date: DateTime(2026), labels: labels, listUnsubscribe: unsub);

    final cases = <MailMeta, MailCategory>{
      m('mom@gmail.com', 'מה שלומך'): MailCategory.family,
      m('yossi@walla.co.il', 'ארוחת שישי', name: 'יוסי כהן'): MailCategory.family,
      m('buddy@yahoo.com', 'hey'): MailCategory.friends,
      m('dana@gmail.com', 'נפגשים?'): MailCategory.friends,
      m('stranger@gmail.com', 'שאלה'): MailCategory.personal,
      m('orders@shop.com', 'Your receipt from Shop', unsub: '<x>'): MailCategory.receipts,
      m('noreply@wolt.com', 'קבלה עבור הזמנתך'): MailCategory.receipts,
      m('service@isracard.co.il', 'פירוט חיובים'): MailCategory.finance,
      m('alerts@bank.example', 'דף חשבון חודשי'): MailCategory.finance,
      m('noreply@booking.com', 'Booking confirmation'): MailCategory.travel,
      m('notification@facebookmail.com', 'New friend'): MailCategory.social,
      m('deals@store.com', '50% off today', unsub: '<x>'): MailCategory.promotions,
      m('news@store.com', 'Our story', labels: ['CATEGORY_PROMOTIONS']): MailCategory.promotions,
      m('hi@myshop.co.il', 'חדש'): MailCategory.promotions,
      m('digest@substack.com', 'Weekly', unsub: '<x>'): MailCategory.newsletters,
      m('no-reply@github.com', '[repo] issue'): MailCategory.notifications,
      m('me@gmail.com', 're: hi', labels: ['SENT']): MailCategory.other,
      m('news@cohen-shop.com', 'מבצע', name: 'חנות כהן', unsub: '<x>'): MailCategory.promotions,
    };
    cases.forEach((msg, expected) {
      test('${msg.sender} -> ${expected.name}', () => expect(clf.classify(msg), expected));
    });
  });

  group('addresses', () {
    test('parseAddress', () {
      expect(parseAddress('"Dana Levi" <Dana@Gmail.com>'), ('Dana Levi', 'dana@gmail.com'));
      expect(parseAddress('שירות <noreply@x.co.il>'), ('שירות', 'noreply@x.co.il'));
      expect(parseAddress('a@b.com'), ('', 'a@b.com'));
    });
    test('parseAddressList handles commas inside quotes', () {
      expect(parseAddressList('"Levi, Dana" <d@x.com>, b@y.com'), {'d@x.com', 'b@y.com'});
    });
    test('normalizePhone', () {
      expect(normalizePhone('+972 50-123-4567'), '0501234567');
      expect(normalizePhone('972501234567'), '0501234567');
      expect(normalizePhone('050-1234567'), '0501234567');
    });
    test('automated SMS senders', () {
      expect(isAutomatedSender('Leumi'), isTrue);
      expect(isAutomatedSender('בנק'), isTrue);
      expect(isAutomatedSender('5566'), isTrue);
      expect(isAutomatedSender('0501234567'), isFalse);
    });
  });

  group('whatsapp chat parser', () {
    test('Android Hebrew, 24h, day-first, with RTL marks and multi-line', () {
      const txt = '13/11/2026, 21:05 - ההודעות והשיחות מוצפנות מקצה לקצה.\n'
          '‏13/11/2026, 21:06 - אמא: מה נשמע?\n'
          'שורה שנייה של אותה הודעה\n'
          '14/11/2026, 08:00 - אני: <המדיה לא נכללה>\n';
      final c = parseChat(txt, chatName: 'אמא');
      expect(c.messages.length, 2);
      expect(c.messages[0].time, DateTime(2026, 11, 13, 21, 6));
      expect(c.messages[0].sender, 'אמא');
      expect(c.messages[1].isMedia, isTrue);
    });

    test('Android US 12h month-first', () {
      const txt = '11/13/26, 9:05 PM - John: Hi\n11/14/26, 12:30 AM - Me: yo\n';
      final c = parseChat(txt, chatName: 'John');
      expect(c.messages[0].time, DateTime(2026, 11, 13, 21, 5));
      expect(c.messages[1].time, DateTime(2026, 11, 14, 0, 30));
    });

    test('iPhone bracket format with seconds', () {
      const txt = '[13.11.2026, 21:05:33] Dana: hello\n[13.11.2026, 21:06:00] Me: ‎image omitted\n';
      final c = parseChat(txt, chatName: 'Dana');
      expect(c.messages.length, 2);
      expect(c.messages[0].time, DateTime(2026, 11, 13, 21, 5, 33));
      expect(c.messages[1].isMedia, isTrue);
    });

    test('chat name from file name', () {
      expect(chatNameFromFile('WhatsApp Chat with Dana Levi.txt'), 'Dana Levi');
      expect(chatNameFromFile("צ'אט WhatsApp עם משפחה (1).zip"), 'משפחה');
    });

    test('guessMyName picks the sender present in every chat', () {
      final a = parseChat('1/1/2026, 10:00 - Me: a\n1/1/2026, 10:01 - Dana: b\n', chatName: 'Dana');
      final b = parseChat('1/1/2026, 10:00 - Me: a\n1/1/2026, 10:01 - Yossi: b\n', chatName: 'Yossi');
      expect(guessMyName([a, b]), 'Me');
      expect(guessMyName([a]), isNull);
    });

    test('notifications already covered by an export are not double counted', () {
      final chat = parseChat('1/11/2026, 10:00 - Me: a\n2/11/2026, 10:01 - Dana: b\n', chatName: 'Dana');
      final events = whatsAppEvents(chats: [chat], myName: 'Me', notifications: [
        WaNotification(DateTime(2026, 11, 2, 10, 1), 'Dana', 'Dana'), // duplicate of export
        WaNotification(DateTime(2026, 11, 3, 9), 'Dana', 'Dana'), // newer - counted
        WaNotification(DateTime(2026, 11, 1, 9), 'Group', 'Avi'), // other chat - counted
      ]);
      expect(events.length, 4);
      expect(events.where((e) => e.outgoing).length, 1);
    });
  });

  group('media scanner', () {
    late Directory root;
    setUp(() {
      root = Directory.systemTemp.createTempSync('wa');
      File('${root.path}/WhatsApp Images/IMG-1.jpg')..createSync(recursive: true)..writeAsBytesSync(List.filled(1000, 0));
      File('${root.path}/WhatsApp Images/Sent/IMG-2.jpg')..createSync(recursive: true)..writeAsBytesSync(List.filled(500, 0));
      File('${root.path}/WhatsApp Video/VID-1.mp4')..createSync(recursive: true)..writeAsBytesSync(List.filled(5000, 0));
      File('${root.path}/WhatsApp Video/.nomedia').createSync();
      File('${root.path}/WhatsApp Video/VID-1.mp4').setLastModifiedSync(DateTime(2020));
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('groups by kind, detects sent, filters and deletes', () async {
      final scan = scanMedia([root.path, '/does/not/exist']);
      expect(scan.roots, [root.path]);
      expect(scan.totalBytes, 6500);
      expect(scan.byKind()[MediaKind.images]!.count, 2);
      expect(scan.files.where((f) => f.sent).single.name, 'IMG-2.jpg');
      final old = scan.select(olderThanDays: 365);
      expect(old.single.kind, MediaKind.video);
      expect(scan.select(kinds: {MediaKind.images}, sent: false).single.name, 'IMG-1.jpg');
      final (n, freed) = await deleteMedia(old);
      expect((n, freed), (1, 5000));
      expect(scanMedia([root.path]).totalBytes, 1500);
    });
  });

  group('database', () {
    late AppDb db;
    setUp(() async {
      sqfliteFfiInit();
      db = await AppDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    });

    test('mail round trip keeps category and labels', () async {
      await db.upsertMail([
        MailMeta(id: '1', sender: 'a@b.com', date: DateTime(2026, 1, 2), labels: ['INBOX', 'UNREAD'], category: 'receipts', size: 10),
      ]);
      final all = await db.allMail();
      expect(all.single.category, 'receipts');
      expect(all.single.labels, ['INBOX', 'UNREAD']);
      all.single.labels.remove('INBOX'); // must be growable
      await db.deleteMail(['1']);
      expect(await db.allMail(), isEmpty);
    });

    test('re-importing the same chat adds nothing', () async {
      final chat = parseChat('1/11/2026, 10:00 - Me: a\n2/11/2026, 10:01 - Dana: b\n', chatName: 'Dana');
      expect(await db.importChat(chat), 2);
      expect(await db.importChat(chat), 0);
      final chats = await db.importedChats();
      expect(chats.single.messages.length, 2);
    });
  });
}

// ---------------------------------------------------------------- Gmail quota handling

DetailedApiRequestError quotaError() => DetailedApiRequestError(403,
    "Quota exceeded for quota metric 'Total Query Cost' and limit 'Units per minute per user'");

void quotaTests() {
  group('gmail quota', () {
    test('isQuotaError', () {
      expect(isQuotaError(quotaError()), isTrue);
      expect(isQuotaError(DetailedApiRequestError(429, 'Too many')), isTrue);
      expect(isQuotaError(DetailedApiRequestError(403, 'Insufficient Permission')), isFalse);
      expect(isQuotaError(StateError('x')), isFalse);
    });

    test('rate limiter spaces requests', () async {
      final slept = <Duration>[];
      final l = RateLimiter(perSecond: 40, sleep: (d) async => slept.add(d));
      for (var i = 0; i < 5; i++) {
        await l.acquire();
      }
      // 5 requests at 40/s: the 5th waits ~100ms after the 1st
      expect(slept.last.inMilliseconds, inInclusiveRange(90, 101));
    });

    test('pooled pauses on quota error, then finishes every item', () async {
      final waits = <Duration>[];
      var failedOnce = false;
      final out = await pooled<int, int>(
        List.generate(20, (i) => i),
        (i) async {
          if (i == 7 && !failedOnce) {
            failedOnce = true;
            throw quotaError();
          }
          return i * 2;
        },
        parallel: 4,
        onQuotaWait: waits.add,
        quotaPause: const Duration(milliseconds: 20),
      );
      expect(out.toSet(), {for (var i = 0; i < 20; i++) i * 2});
      expect(waits.length, 1);
    });

    test('pooled rides out network drops (DNS failure, timeout)', () async {
      var attempts = 0;
      final out = await pooled<int, int>([1, 2], (i) async {
        if (i == 1 && attempts++ < 3) {
          throw const SocketException("Failed host lookup: 'gmail.googleapis.com'");
        }
        if (i == 2 && attempts < 5) {
          attempts++;
          await Future.delayed(const Duration(milliseconds: 50));
        }
        return i;
      }, parallel: 1, backoff: (_) => Duration.zero, requestTimeout: const Duration(milliseconds: 20));
      expect(out, [1, 2]);
      expect(isTransientError(const SocketException('x')), isTrue);
      expect(isTransientError(TimeoutException('x')), isTrue);
    });

    test('pooled gives up after maxRetries and rethrows real errors at once', () async {
      var calls = 0;
      await expectLater(
        pooled<int, int>([1], (_) async {
          calls++;
          throw quotaError();
        }, quotaPause: Duration.zero, maxRetries: 2),
        throwsA(isA<DetailedApiRequestError>()),
      );
      expect(calls, 3);
      calls = 0;
      await expectLater(
        pooled<int, int>([1], (_) async {
          calls++;
          throw DetailedApiRequestError(404, 'Not found');
        }),
        throwsA(isA<DetailedApiRequestError>()),
      );
      expect(calls, 1);
    });
  });
}

void taxonomyTests() {
  group('custom categories', () {
    MailMeta m(String from, String subject, {List<String> labels = const []}) =>
        MailMeta(id: from + subject, sender: from, subject: subject, date: DateTime(2026), labels: labels);
    const work = CustomCategory(id: 'c_work', name: 'עבודה', domains: ['acme.com']);
    const amazonReceipts = CustomCategory(id: 'c_amz', name: 'אמזון', parent: 'receipts', domains: ['amazon.com']);
    const bigOrders = CustomCategory(id: 'c_big', name: 'הזמנות גדולות', parent: 'c_amz', keywords: ['TV']);
    const tax = Taxonomy(customs: [work, amazonReceipts, bigOrders], senderOverrides: {'news@shop.com': 'finance'});
    final clf = MailClassifier(const ClassifierConfig());

    test('top-level custom category wins over built-ins', () {
      expect(clf.classifyKey(m('boss@mail.acme.com', 'Your receipt'), tax), 'c_work');
    });

    test('sub-category refines only mail already in its parent', () {
      expect(clf.classifyKey(m('auto@amazon.com', 'Your receipt'), tax), 'c_amz');
      expect(clf.classifyKey(m('deals@amazon.com', 'Sale', labels: ['CATEGORY_PROMOTIONS']), tax), 'promotions');
      expect(clf.classifyKey(m('auto@amazon.com', 'Your receipt: TV'), tax), 'c_big');
    });

    test('sender override beats everything', () {
      expect(clf.classifyKey(m('news@shop.com', '50% off', labels: ['CATEGORY_PROMOTIONS']), tax), 'finance');
    });

    test('disabled built-in falls through to the next match', () {
      final noTravel = MailClassifier(const ClassifierConfig(disabled: {MailCategory.travel}));
      expect(noTravel.classify(m('noreply@booking.com', 'Booking confirmation')), MailCategory.notifications);
      // its sub-categories become unreachable, overrides into it are ignored
      const t = Taxonomy(disabled: {MailCategory.receipts}, customs: [amazonReceipts], senderOverrides: {'a@b.com': 'c_amz'});
      expect(t.exists('c_amz'), isFalse);
      expect(t.roots.contains('receipts'), isFalse);
      expect(t.exists('other'), isTrue);
    });

    test('tree helpers', () {
      expect(tax.path('c_big'), 'קבלות/אמזון/הזמנות גדולות');
      expect(tax.subtree('receipts'), {'receipts', 'c_amz', 'c_big'});
      expect(tax.depth('c_big'), 2);
      expect(tax.flatTree.indexOf('c_amz'), tax.flatTree.indexOf('receipts') + 1);
      expect(tax.isProtected('family'), isTrue);
      expect(tax.isProtected('c_amz'), isFalse);
    });

    test('json round trip', () {
      final back = Taxonomy.customsFromJson(tax.customsJson());
      expect(Taxonomy(customs: back).customsJson(), tax.customsJson());
      expect(back[2].parent, 'c_amz');
      expect(Taxonomy.customsFromJson('garbage'), isEmpty);
    });
  });
}

void scanScopeTests() {
  group('scan scope', () {
    test('builds Gmail queries from simple choices', () {
      expect(buildGmailQuery(ScanRange.year, false, ''), 'newer_than:1y -in:chats');
      expect(buildGmailQuery(ScanRange.all, true, ''), 'in:inbox -in:chats');
      expect(buildGmailQuery(ScanRange.month, true, '  larger:5M '), 'larger:5M');
    });

    test('maps queries saved by older versions', () {
      expect(parseLegacyQuery('newer_than:1y -in:chats'), (ScanRange.year, false));
      expect(parseLegacyQuery('newer_than:3y -in:chats'), (ScanRange.years3, false));
      expect(parseLegacyQuery('-in:chats'), (ScanRange.all, false));
      expect(parseLegacyQuery('in:inbox newer_than:3m'), (ScanRange.quarter, true));
      expect(parseLegacyQuery('newer_than:2y -in:chats'), isNull); // not a preset -> kept as custom
      expect(parseLegacyQuery('from:amazon.com'), isNull);
    });

    test('settings migrate an old saved query', () async {
      SharedPreferences.setMockInitialValues({'gmailQuery': 'newer_than:3y -in:chats'});
      final st = await Settings.load();
      expect(st.scanRange, ScanRange.years3);
      expect(st.customQuery, '');
      expect(st.gmailQuery, 'newer_than:3y -in:chats');

      SharedPreferences.setMockInitialValues({'gmailQuery': 'larger:10M'});
      final st2 = await Settings.load();
      expect(st2.customQuery, 'larger:10M');
      expect(st2.gmailQuery, 'larger:10M');
      st2.customQuery = '';
      st2.scanRange = ScanRange.all;
      expect(st2.gmailQuery, '-in:chats');
      expect(st2.scanScopeLabel, 'כל הזמן · כל הדואר');
    });
  });
}

void cleanupTests() {
  group('unsubscribe parsing', () {
    test('mailto and https, one-click', () {
      final o = parseListUnsubscribe('<mailto:unsub@list.com?subject=stop>, <https://list.com/u?id=1>',
          post: 'List-Unsubscribe=One-Click');
      expect(o.mail.single.path, 'unsub@list.com');
      expect(o.web.single.host, 'list.com');
      expect(o.method, UnsubMethod.oneClick);
      expect(parseListUnsubscribe('<https://x.com/u>').method, UnsubMethod.browser);
      expect(parseListUnsubscribe('<mailto:a@b.com>, <https://x.com/u>').method, UnsubMethod.email);
      expect(parseListUnsubscribe('garbage').method, UnsubMethod.none);
    });

    test('unsubscribe e-mail is valid base64url RFC 822', () {
      final raw = buildUnsubscribeEmail(Uri.parse('mailto:u@list.com?subject=unsubscribe%20me'), from: 'me@gmail.com');
      final text = utf8.decode(base64Url.decode(base64Url.normalize(raw)));
      expect(text, contains('To: u@list.com'));
      expect(text, contains('From: me@gmail.com'));
      expect(text, contains('Subject: =?UTF-8?B?${base64.encode(utf8.encode('unsubscribe me'))}?='));
    });
  });

  group('quick clean', () {
    final now = DateTime(2026, 11, 29);
    var n = 0;
    MailMeta m(String from, String cat, int ageDays,
            {List<String> labels = const ['INBOX'], String unsub = '', int size = 1000}) =>
        MailMeta(id: '${n++}', sender: from, date: now.subtract(Duration(days: ageDays)), labels: labels,
            category: cat, listUnsubscribe: unsub, size: size);
    final mail = [
      m('deals@a.com', 'promotions', 40),
      m('deals@a.com', 'promotions', 10), // too new
      m('deals@a.com', 'promotions', 60, labels: ['INBOX', 'STARRED']), // starred: never
      m('deals@a.com', 'promotions', 60, labels: ['INBOX', 'IMPORTANT']), // important: not in bulk
      m('mom@gmail.com', 'family', 400, size: 9 << 20), // protected, but large -> review list only
      for (var i = 0; i < 3; i++) m('news@b.com', 'newsletters', 5 + i, labels: ['INBOX', 'UNREAD'], unsub: '<x>'),
      m('news@c.com', 'newsletters', 5, unsub: '<x>'), // opened
    ];
    final s = {for (final x in suggestCleanups(mail, const Taxonomy(), now: now)) x.kind: x};

    test('old promotions exclude new, starred and important mail', () {
      expect(s[CleanKind.promotions]!.mail.length, 1);
      expect(s[CleanKind.promotions]!.oneTap, isTrue);
    });

    test('never-opened mailing lists and large mail are review-only', () {
      expect(s[CleanKind.unopenedLists]!.mail.map((m) => m.sender).toSet(), {'news@b.com'});
      expect(s[CleanKind.unopenedLists]!.oneTap, isFalse);
      expect(s[CleanKind.large]!.mail.single.sender, 'mom@gmail.com');
      expect(s[CleanKind.large]!.oneTap, isFalse);
      expect(s.containsKey(CleanKind.social), isFalse); // empty suggestions are hidden
    });

    test('mailing lists group by sender and skip protected categories', () {
      final lists = mailingLists(mail, const Taxonomy());
      expect(lists.first.sender, 'news@b.com');
      expect(lists.first.neverOpened, isTrue);
      expect(lists.where((l) => l.sender == 'news@c.com').single.neverOpened, isFalse);
    });

    test('a disabled category produces no suggestion', () {
      final t = Taxonomy(disabled: {MailCategory.promotions});
      expect(suggestCleanups(mail, t, now: now).any((x) => x.kind == CleanKind.promotions), isFalse);
    });
  });
}
