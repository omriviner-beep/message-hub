import 'edition.dart';
import 'native.dart';

// Stamped by tool/release.sh; empty in local debug builds.
// APP_VERSION / APP_BUILD are the fallback where the platform can't be asked (iOS, tests).
const _definedVersion = String.fromEnvironment('APP_VERSION', defaultValue: '?');
const _definedBuild = String.fromEnvironment('APP_BUILD', defaultValue: '?');
const gitCommit = String.fromEnvironment('GIT_COMMIT');
const buildDate = String.fromEnvironment('BUILD_DATE');

class AppInfo {
  final String version; // "0.2.2"
  final String build; // "9"

  const AppInfo(this.version, this.build);

  static Future<AppInfo> load() async {
    final native = await NativeBridge.appVersion();
    if (native == null) return const AppInfo(_definedVersion, _definedBuild);
    // Android flavors append "-lite" to versionName; the edition is shown separately.
    return AppInfo(native.$1.replaceFirst(RegExp(r'-lite$'), ''), native.$2);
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
