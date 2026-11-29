import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../gmail/classifier.dart';

/// User preferences, persisted in SharedPreferences.
class Settings {
  final SharedPreferences _p;
  Settings(this._p);

  static Future<Settings> load() async => Settings(await SharedPreferences.getInstance());

  List<String> _list(String k) => _p.getStringList(k) ?? const [];

  int get periodDays => _p.getInt('periodDays') ?? 30;
  set periodDays(int v) => _p.setInt('periodDays', v);

  // ------------------------------------------------------------- Gmail scan scope

  /// How far back to scan. Replaces typing a raw Gmail query.
  ScanRange get scanRange {
    final stored = ScanRange.values.asNameMap()[_p.getString('scanRange')];
    if (stored != null) return stored;
    return parseLegacyQuery(_p.getString('gmailQuery'))?.$1 ?? ScanRange.year;
  }

  set scanRange(ScanRange v) => _p.setString('scanRange', v.name);

  /// Only mail still in the inbox (skip archived mail).
  bool get scanInboxOnly =>
      _p.getBool('scanInboxOnly') ?? parseLegacyQuery(_p.getString('gmailQuery'))?.$2 ?? false;
  set scanInboxOnly(bool v) => _p.setBool('scanInboxOnly', v);

  /// Advanced: a raw Gmail search query that overrides the simple choices when set.
  String get customQuery {
    final c = _p.getString('customQuery');
    if (c != null) return c;
    final legacy = _p.getString('gmailQuery');
    return legacy != null && parseLegacyQuery(legacy) == null ? legacy : '';
  }

  set customQuery(String v) => _p.setString('customQuery', v.trim());

  String get gmailQuery => buildGmailQuery(scanRange, scanInboxOnly, customQuery);

  /// Human description of what a scan covers, e.g. "שנה אחרונה · כל הדואר".
  String get scanScopeLabel => customQuery.isNotEmpty
      ? 'חיפוש מותאם: $customQuery'
      : '${scanRange.label} · ${scanInboxOnly ? 'רק תיבת הדואר הנכנס' : 'כל הדואר'}';

  /// Safety cap on messages per scan (advanced).
  int get gmailMax => _p.getInt('gmailMax2') ?? 100000;
  set gmailMax(int v) => _p.setInt('gmailMax2', v);

  List<String> get myAddresses => _list('myAddresses');
  set myAddresses(List<String> v) => _p.setStringList('myAddresses', v);

  List<String> get familyAddresses => _list('familyAddresses');
  set familyAddresses(List<String> v) => _p.setStringList('familyAddresses', v);

  List<String> get familyNames => _list('familyNames');
  set familyNames(List<String> v) => _p.setStringList('familyNames', v);

  List<String> get friendAddresses => _list('friendAddresses');
  set friendAddresses(List<String> v) => _p.setStringList('friendAddresses', v);

  bool get friendsFromSent => _p.getBool('friendsFromSent') ?? true;
  set friendsFromSent(bool v) => _p.setBool('friendsFromSent', v);

  /// OAuth "Web application" client id (Android needs it as serverClientId).
  String get googleWebClientId => _p.getString('googleWebClientId') ?? '';
  set googleWebClientId(String v) => _p.setString('googleWebClientId', v);

  /// Your display name as it appears in exported WhatsApp chats (decides in vs out).
  String get waMyName => _p.getString('waMyName') ?? '';
  set waMyName(String v) => _p.setString('waMyName', v);

  /// Senders you unsubscribed from (address -> ISO date), shown as a badge.
  Map<String, String> get unsubscribed => Taxonomy.overridesFromJson(_p.getString('unsubscribed'));
  void markUnsubscribed(String sender) =>
      _p.setString('unsubscribed', jsonEncode({...unsubscribed, sender: DateTime.now().toIso8601String()}));

  // ------------------------------------------------------------- categories

  Set<MailCategory> get disabledCategories =>
      {for (final n in _list('disabledCategories')) ?MailCategory.values.asNameMap()[n]};
  set disabledCategories(Set<MailCategory> v) =>
      _p.setStringList('disabledCategories', [for (final c in v) c.name]);

  List<CustomCategory> get customCategories => Taxonomy.customsFromJson(_p.getString('customCategories'));
  set customCategories(List<CustomCategory> v) =>
      _p.setString('customCategories', Taxonomy(customs: v).customsJson());

  Map<String, String> get senderOverrides => Taxonomy.overridesFromJson(_p.getString('senderOverrides'));
  set senderOverrides(Map<String, String> v) => _p.setString('senderOverrides', jsonEncode(v));

  Taxonomy taxonomy() => Taxonomy(
        disabled: disabledCategories,
        customs: customCategories,
        senderOverrides: senderOverrides,
      );

  void saveCustomCategory(CustomCategory c) {
    final list = customCategories;
    final i = list.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      list[i] = c;
    } else {
      list.add(c);
    }
    customCategories = list;
  }

  /// Children move up to the deleted category's parent; overrides pointing at it are dropped.
  void deleteCustomCategory(String id) {
    final list = customCategories;
    final gone = list.where((c) => c.id == id).firstOrNull;
    if (gone == null) return;
    customCategories = [
      for (final c in list)
        if (c.id != id) c.parent == id ? c.copyWith(parent: () => gone.parent) : c,
    ];
    senderOverrides = {
      for (final e in senderOverrides.entries)
        if (e.value != id) e.key: e.value,
    };
  }

  void setSenderOverride(String sender, String? key) {
    final m = senderOverrides;
    if (key == null) {
      m.remove(sender);
    } else {
      m[sender] = key;
    }
    senderOverrides = m;
  }

  ClassifierConfig classifierConfig() => ClassifierConfig(
        disabled: disabledCategories,
        myAddresses: myAddresses.map((e) => e.toLowerCase()).toSet(),
        familyAddresses: familyAddresses.map((e) => e.toLowerCase()).toSet(),
        familyNames: familyNames.map((e) => e.toLowerCase()).toList(),
        friendAddresses: friendAddresses.map((e) => e.toLowerCase()).toSet(),
        friendsFromSent: friendsFromSent,
      );
}

List<String> splitList(String s) =>
    s.split(RegExp(r'[,\n]')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

enum ScanRange {
  month('חודש אחרון', 'newer_than:1m'),
  quarter('3 חודשים אחרונים', 'newer_than:3m'),
  year('שנה אחרונה', 'newer_than:1y'),
  years3('3 שנים אחרונות', 'newer_than:3y'),
  all('כל הזמן', null);

  final String label;
  final String? query;
  const ScanRange(this.label, this.query);
}

String buildGmailQuery(ScanRange range, bool inboxOnly, String custom) {
  if (custom.trim().isNotEmpty) return custom.trim();
  return [?range.query, if (inboxOnly) 'in:inbox', '-in:chats'].join(' ');
}

/// Maps a query saved by older versions back to the simple choices; null if it was custom.
(ScanRange, bool)? parseLegacyQuery(String? q) {
  if (q == null) return null;
  final parts = q.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toSet()..remove('-in:chats');
  final inbox = parts.remove('in:inbox');
  if (parts.isEmpty) return (ScanRange.all, inbox);
  if (parts.length > 1) return null;
  final r = ScanRange.values.where((r) => r.query == parts.single).firstOrNull;
  return r == null ? null : (r, inbox);
}
