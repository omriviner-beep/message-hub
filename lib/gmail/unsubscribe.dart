/// Parsing and execution of List-Unsubscribe (RFC 2369) / one-click (RFC 8058).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

class UnsubOptions {
  final List<Uri> web; // https links
  final List<Uri> mail; // mailto links
  final bool oneClick; // List-Unsubscribe-Post: List-Unsubscribe=One-Click

  const UnsubOptions(this.web, this.mail, {this.oneClick = false});

  bool get isEmpty => web.isEmpty && mail.isEmpty;

  /// Best automatic method, in order of reliability.
  UnsubMethod get method {
    if (oneClick && web.isNotEmpty) return UnsubMethod.oneClick;
    if (mail.isNotEmpty) return UnsubMethod.email;
    if (web.isNotEmpty) return UnsubMethod.browser;
    return UnsubMethod.none;
  }
}

enum UnsubMethod {
  oneClick('ביטול ישיר בלחיצה אחת'),
  email('שליחת מייל ביטול מהחשבון שלך'),
  browser('פתיחת דף הביטול של השולח'),
  none('השולח לא מציע ביטול מנוי');

  final String label;
  const UnsubMethod(this.label);
}

/// Parses `<mailto:a@b.com?subject=x>, <https://...>` (angle brackets, comma separated).
UnsubOptions parseListUnsubscribe(String header, {String post = ''}) {
  final web = <Uri>[], mail = <Uri>[];
  for (final m in RegExp(r'<([^>]+)>').allMatches(header)) {
    final uri = Uri.tryParse(m.group(1)!.trim());
    if (uri == null) continue;
    if (uri.scheme == 'https' || uri.scheme == 'http') web.add(uri);
    if (uri.scheme == 'mailto' && uri.path.contains('@')) mail.add(uri);
  }
  final oneClick = post.toLowerCase().replaceAll(' ', '').contains('list-unsubscribe=one-click');
  return UnsubOptions(web, mail, oneClick: oneClick);
}

/// RFC 8058 one-click: POST "List-Unsubscribe=One-Click" to the https link.
Future<bool> postOneClick(Uri url, {http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c
        .post(url,
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: 'List-Unsubscribe=One-Click')
        .timeout(const Duration(seconds: 20));
    return r.statusCode >= 200 && r.statusCode < 300;
  } finally {
    if (client == null) c.close();
  }
}

/// RFC 822 message for a mailto: unsubscribe link, base64url-encoded for Gmail's send API.
String buildUnsubscribeEmail(Uri mailto, {required String from}) {
  final q = mailto.queryParameters;
  final subject = q['subject']?.isNotEmpty == true ? q['subject']! : 'unsubscribe';
  final body = q['body']?.isNotEmpty == true ? q['body']! : 'unsubscribe';
  String enc(String s) => '=?UTF-8?B?${base64.encode(utf8.encode(s))}?=';
  final raw = 'From: $from\r\n'
      'To: ${mailto.path}\r\n'
      'Subject: ${enc(subject)}\r\n'
      'MIME-Version: 1.0\r\n'
      'Content-Type: text/plain; charset=UTF-8\r\n'
      'Content-Transfer-Encoding: base64\r\n'
      '\r\n'
      '${base64.encode(utf8.encode(body))}\r\n';
  return base64Url.encode(utf8.encode(raw)).replaceAll('=', '');
}
