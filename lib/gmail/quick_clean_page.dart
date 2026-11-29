import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../core/format.dart';
import '../core/native.dart';
import '../widgets/common.dart';
import 'gmail_screen.dart' show MailListPage;
import 'quick_clean.dart';
import 'unsubscribe.dart';

IconData _icon(CleanKind k) => switch (k) {
      CleanKind.promotions => Icons.local_offer_outlined,
      CleanKind.social => Icons.thumb_up_alt_outlined,
      CleanKind.newsletters => Icons.newspaper_outlined,
      CleanKind.notifications => Icons.notifications_none,
      CleanKind.unopenedLists => Icons.unsubscribe_outlined,
      CleanKind.large => Icons.attach_file,
    };

/// Card for the top of the Gmail tab; hidden when there is nothing to suggest.
class QuickCleanBanner extends StatelessWidget {
  final AppState s;
  const QuickCleanBanner(this.s, {super.key});

  @override
  Widget build(BuildContext context) {
    final oneTap = suggestCleanups(s.mail, s.taxonomy).where((x) => x.oneTap).toList();
    if (oneTap.isEmpty) return const SizedBox.shrink();
    final n = oneTap.fold(0, (a, x) => a + x.mail.length);
    final bytes = oneTap.fold(0, (a, x) => a + x.bytes);
    final t = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      color: t.colorScheme.primaryContainer,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Icon(Icons.auto_awesome, color: t.colorScheme.onPrimaryContainer),
        title: const Text('ניקוי מהיר'),
        subtitle: Text('אפשר לפנות ${formatCount(n)} מיילים · ${formatBytes(bytes)}'),
        trailing: const Icon(Icons.chevron_left),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const QuickCleanPage())),
      ),
    );
  }
}

class QuickCleanPage extends StatelessWidget {
  const QuickCleanPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final items = suggestCleanups(s.mail, s.taxonomy);
    final busy = s.progress != null;
    return Scaffold(
      appBar: AppBar(title: const Text('ניקוי מהיר')),
      body: ListView(padding: const EdgeInsets.only(top: 12, bottom: 24), children: [
        if (s.progress != null) LinearProgressIndicator(value: s.progress!.fraction),
        if (items.isEmpty)
          const InfoBox(icon: Icons.check_circle_outline, title: 'הכול נקי', body: 'אין כרגע הצעות לניקוי.'),
        for (final x in items)
          SectionCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(_icon(x.kind), color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(child: Text(x.title, style: Theme.of(context).textTheme.titleMedium)),
              ]),
              const SizedBox(height: 4),
              Text('${formatCount(x.mail.length)} מיילים · ${formatBytes(x.bytes)} · ${x.description}',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _review(x))),
                  child: Text(x.oneTap ? 'סקירה ובחירה' : 'פתיחה'),
                ),
                if (x.oneTap)
                  FilledButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            if (await confirm(
                                context,
                                x.title,
                                '${x.mail.length} מיילים (${formatBytes(x.bytes)}) יועברו לאשפה של Gmail. '
                                    'אפשר לשחזר אותם משם במשך 30 יום. מיילים מסומנים בכוכב או "חשוב" לא נכללים.',
                                ok: 'העבר לאשפה',
                                danger: true)) {
                              await s.trashMail(x.mail);
                              if (context.mounted && s.error == null) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('${x.mail.length} מיילים הועברו לאשפה')));
                              }
                            }
                          },
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('ניקוי'),
                  ),
              ]),
            ]),
          ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text('ההצעות לא כוללות מיילים ממשפחה, חברים ואנשים, מיילים מסומנים בכוכב, ומיילים ש-Gmail סימן כ"חשוב".'),
        ),
      ]),
    );
  }

  Widget _review(CleanSuggestion x) => switch (x.kind) {
        CleanKind.unopenedLists => const MailingListsPage(neverOpenedOnly: true),
        CleanKind.large => MailListPage(title: x.title, ids: {for (final m in x.mail) m.id}),
        _ => MailListPage(title: x.title, categories: x.categories, initialOlderThan: x.olderThanDays),
      };
}

class MailingListsPage extends StatefulWidget {
  final bool neverOpenedOnly;
  const MailingListsPage({super.key, this.neverOpenedOnly = false});

  @override
  State<MailingListsPage> createState() => _MailingListsPageState();
}

class _MailingListsPageState extends State<MailingListsPage> {
  late bool neverOpened = widget.neverOpenedOnly;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final done = s.settings.unsubscribed;
    final lists = mailingLists(s.mail, s.taxonomy).where((l) => !neverOpened || l.neverOpened).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('רשימות תפוצה')),
      body: Column(children: [
        if (s.progress != null) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilterChip(
              label: const Text('רק כאלה שלא פתחתי'),
              selected: neverOpened,
              onSelected: (v) => setState(() => neverOpened = v),
            ),
            Text('${lists.length} שולחים', style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: lists.length,
            itemBuilder: (_, i) {
              final l = lists[i];
              final isDone = done.containsKey(l.sender);
              return ListTile(
                title: Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '${formatCount(l.mail.length)} מיילים · ${l.unread == l.mail.length ? 'אף אחד לא נפתח' : '${l.mail.length - l.unread} נפתחו'}'
                  ' · אחרון ${formatDate(l.latest)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => MailListPage(title: l.sender, senders: {l.sender}))),
                trailing: isDone
                    ? const Chip(label: Text('בוטל'), visualDensity: VisualDensity.compact)
                    : TextButton(
                        onPressed: s.progress != null ? null : () => runUnsubscribe(context, s, l.sender),
                        child: const Text('ביטול מנוי'),
                      ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

/// Full unsubscribe flow: check options -> confirm -> unsubscribe -> offer to trash existing mail.
Future<void> runUnsubscribe(BuildContext context, AppState s, String sender) async {
  final o = await s.unsubscribeOptions(sender);
  if (o == null || !context.mounted) return;
  final method = o.method;
  if (method == UnsubMethod.none) {
    await confirm(context, 'אין אפשרות ביטול', 'השולח $sender לא מציע ביטול מנוי. אפשר לסווג אותו או להעביר את המיילים שלו לאשפה.',
        ok: 'הבנתי');
    return;
  }
  final what = switch (method) {
    UnsubMethod.oneClick => 'האפליקציה תשלח לשולח בקשת ביטול ישירה (בלי לפתוח שום דבר).',
    UnsubMethod.email => 'יישלח מייל ביטול מהחשבון שלך אל ${o.mail.first.path}. השולח מטפל בבקשה בצד שלו.',
    UnsubMethod.browser => 'ייפתח דף הביטול של השולח בדפדפן. שם צריך לאשר את הביטול.',
    UnsubMethod.none => '',
  };
  if (!await confirm(context, 'ביטול מנוי', '$sender\n\n$what', ok: 'ביטול מנוי')) return;

  if (method == UnsubMethod.browser) {
    final url = o.web.first.toString();
    if (!await NativeBridge.openUrl(url)) {
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('לא הצלחתי לפתוח דפדפן. הקישור הועתק.')));
      }
    }
  }
  final used = await s.unsubscribe(sender, o);
  if (used == null || !context.mounted) return;

  final existing = s.mail.where((m) => m.sender == sender && !m.isStarred && !m.isSent).toList();
  final done = used == UnsubMethod.browser ? 'אחרי שתאשר בדף שנפתח, המנוי יבוטל.' : 'בקשת הביטול נשלחה.';
  if (existing.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    return;
  }
  if (await confirm(
      context,
      'המנוי בוטל',
      '$done\n\nלהעביר לאשפה גם את ${existing.length} המיילים שכבר הגיעו מ-$sender (${formatBytes(existing.fold(0, (a, m) => a + m.size))})?',
      ok: 'העבר לאשפה',
      danger: true)) {
    await s.trashMail(existing);
  }
}
