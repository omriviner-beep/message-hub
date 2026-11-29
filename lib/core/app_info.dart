import 'package:package_info_plus/package_info_plus.dart';

import 'edition.dart';

// Stamped by tool/release.sh; empty in local debug builds.
const gitCommit = String.fromEnvironment('GIT_COMMIT');
const buildDate = String.fromEnvironment('BUILD_DATE');

class AppInfo {
  final String version; // "0.2.2"
  final String build; // "9"

  const AppInfo(this.version, this.build);

  static Future<AppInfo> load() async {
    try {
      final p = await PackageInfo.fromPlatform();
      // Android flavors append "-lite" to versionName; the edition is shown separately.
      return AppInfo(p.version.replaceFirst(RegExp(r'-lite$'), ''), p.buildNumber);
    } catch (_) {
      return const AppInfo('?', '?');
    }
  }

  String get edition => isLite ? 'קלה' : 'מלאה';

  /// Matches the git tag of the release, e.g. "v0.2.2".
  String get tag => 'v$version';

  /// One line for the About card, e.g. "גרסה 0.2.2 (9) · קלה".
  String get short => 'גרסה $version ($build) · $edition';

  /// Extra build details, when the build was made with tool/release.sh.
  String get details => [
        if (gitCommit.isNotEmpty) 'commit $gitCommit',
        if (buildDate.isNotEmpty) 'נבנתה $buildDate',
        if (gitCommit.isEmpty) 'בנייה מקומית',
      ].join(' · ');
}
