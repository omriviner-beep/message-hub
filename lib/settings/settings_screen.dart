import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../core/app_info.dart';
import '../core/settings.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final AppState s = context.read<AppState>();
  late final family = TextEditingController(text: s.settings.familyAddresses.join('\n'));
  late final familyNames = TextEditingController(text: s.settings.familyNames.join(', '));
  late final friends = TextEditingController(text: s.settings.friendAddresses.join('\n'));
  late final query = TextEditingController(text: s.settings.customQuery);
  late final max = TextEditingController(text: '${s.settings.gmailMax}');
  late ScanRange range = s.settings.scanRange;
  late bool inboxOnly = s.settings.scanInboxOnly;
  late final waName = TextEditingController(text: s.settings.waMyName);
  late final clientId = TextEditingController(text: s.settings.googleWebClientId);
  late bool fromSent = s.settings.friendsFromSent;

  Future<void> _save() async {
    final st = s.settings;
    st.familyAddresses = splitList(family.text);
    st.familyNames = splitList(familyNames.text);
    st.friendAddresses = splitList(friends.text);
    st.friendsFromSent = fromSent;
    st.scanRange = range;
    st.scanInboxOnly = inboxOnly;
    st.customQuery = query.text;
    st.gmailMax = int.tryParse(max.text) ?? 100000;
    st.waMyName = waName.text.trim();
    st.googleWebClientId = clientId.text.trim();
    await s.reclassify();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('נשמר והסיווג עודכן')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final guess = s.effectiveWaName;
    InputDecoration dec(String label, [String? hint]) =>
        InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder());
    return ListView(padding: const EdgeInsets.only(top: 12, bottom: 24), children: [
      SectionCard(
        title: 'סיווג מיילים',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: family, maxLines: 3, textDirection: TextDirection.ltr,
              decoration: dec('כתובות של בני משפחה', 'mom@gmail.com (כתובת בכל שורה)')),
          const SizedBox(height: 12),
          TextField(controller: familyNames, decoration: dec('שם משפחה בשם השולח', 'כהן, cohen')),
          const SizedBox(height: 12),
          TextField(controller: friends, maxLines: 3, textDirection: TextDirection.ltr,
              decoration: dec('כתובות של חברים', 'friend@gmail.com')),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: fromSent,
            onChanged: (v) => setState(() => fromSent = v),
            title: const Text('זיהוי חברים אוטומטי'),
            subtitle: const Text('אנשים פרטיים ששלחת אליהם מייל בעבר יסווגו כ"חברים"'),
          ),
        ]),
      ),
      SectionCard(
        title: 'סריקת Gmail',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('אילו מיילים לסרוק?', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final r in ScanRange.values)
              ChoiceChip(
                label: Text(r.label),
                selected: range == r && query.text.trim().isEmpty,
                onSelected: (_) => setState(() {
                  range = r;
                  query.clear();
                }),
              ),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: inboxOnly,
            onChanged: query.text.trim().isEmpty ? (v) => setState(() => inboxOnly = v) : null,
            title: const Text('רק תיבת הדואר הנכנס'),
            subtitle: const Text('כבוי: גם מיילים שהועברו לארכיון'),
          ),
          Text('בערך דקה לכל 1,000 מיילים. סריקה חוזרת מורידה רק מיילים חדשים, '
              'ואם מרחיבים את הטווח היא משלימה רק את מה שחסר.',
              style: Theme.of(context).textTheme.bodySmall),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: const Text('מתקדם'),
            initiallyExpanded: query.text.trim().isNotEmpty,
            children: [
              TextField(
                controller: query,
                textDirection: TextDirection.ltr,
                onChanged: (_) => setState(() {}),
                decoration: dec('חיפוש Gmail מותאם (אופציונלי)', 'larger:5M  /  from:amazon.com'),
              ),
              const SizedBox(height: 4),
              Text('אותו תחביר כמו בתיבת החיפוש של Gmail. כשהשדה מלא, הוא מחליף את הבחירות למעלה.',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              TextField(controller: max, keyboardType: TextInputType.number, decoration: dec('מספר מיילים מקסימלי לסריקה')),
            ],
          ),
          if (s.isAndroid) ...[
            const SizedBox(height: 12),
            TextField(
              controller: clientId,
              textDirection: TextDirection.ltr,
              decoration: dec('Google Web Client ID', '1234-abc.apps.googleusercontent.com'),
            ),
            const SizedBox(height: 4),
            Text('נדרש פעם אחת להתחברות ל-Gmail. הוראות ב-README.',
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ]),
      ),
      SectionCard(
        title: 'וואטסאפ',
        child: TextField(
          controller: waName,
          decoration: dec('השם שלך בצ\'אטים מיוצאים',
              guess != null && s.settings.waMyName.isEmpty ? 'זוהה אוטומטית: $guess' : 'כפי שמופיע בקובץ הייצוא'),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: FilledButton(onPressed: _save, child: const Text('שמירה')),
      ),
      const SizedBox(height: 16),
      SectionCard(
        title: 'אודות',
        child: FutureBuilder<AppInfo>(
          future: AppInfo.load(),
          builder: (context, snap) {
            final info = snap.data;
            if (info == null) return const SizedBox(height: 40);
            final t = Theme.of(context).textTheme;
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(info.short, style: t.titleMedium),
              const SizedBox(height: 4),
              Text(info.details, style: t.bodySmall, textDirection: TextDirection.ltr),
              const SizedBox(height: 4),
              Text('הקוד של הגרסה הזו שמור ב-GitHub תחת התג ${info.tag}.', style: t.bodySmall),
            ]);
          },
        ),
      ),
      const InfoBox(
        icon: Icons.privacy_tip_outlined,
        title: 'פרטיות',
        body: 'כל הנתונים נשמרים רק בטלפון הזה. האפליקציה לא שולחת מידע לשום שרת, '
            'מלבד הבקשות ל-Gmail עצמו. מהמיילים נשמרים רק כותרות ותקציר קצר; '
            'מ-SMS ומוואטסאפ נשמרים רק זמנים, כיוון ושם איש הקשר, בלי תוכן ההודעות.',
      ),
    ]);
  }
}
