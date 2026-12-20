import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

void main(List<String> args) async {
  final apiUrl = args.isNotEmpty
      ? args[0]
      : 'https://sage-lightyellow-antelope-42.hostingersite.com/api/config';

  Map<String, dynamic> branding;
  try {
    final res = await http
        .get(Uri.parse(apiUrl))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      exit(1);
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    branding = data['branding'] as Map<String, dynamic>? ?? {};
  } catch (e) {
    exit(1);
  }

  final appName = branding['app_name'] ?? 'Tamil Radios FM';
  final logoUrl = branding['logo_url'] ?? '';
  final launcherIconUrl = branding['launcher_icon_url'] ?? '';

  // Use the logo URL (preferred in screenshot) or launcherIconUrl
  final targetImageUrl = (logoUrl.isNotEmpty) ? logoUrl : launcherIconUrl;

  // 1. Download icon image
  if (targetImageUrl.isNotEmpty) {
    try {
      final imgRes = await http.get(Uri.parse(targetImageUrl));
      if (imgRes.statusCode == 200) {
        final logoPath = 'assets/images/app_logo_full.png';
        final birdPath = 'assets/images/app_bird_icon.png';
        await File(logoPath).writeAsBytes(imgRes.bodyBytes);
        await File(birdPath).writeAsBytes(imgRes.bodyBytes);
      } else {
        stderr.writeln(
          'Warning: Failed to download brand icon (HTTP ${imgRes.statusCode})',
        );
      }
    } catch (e) {
      stderr.writeln('Warning: Error downloading brand icon: $e');
    }
  }

  // 2. Update AndroidManifest.xml app label
  final manifestFile = File('android/app/src/main/AndroidManifest.xml');
  if (manifestFile.existsSync()) {
    String manifestContent = await manifestFile.readAsString();
    final regex = RegExp(r'android:label="[^"]*"');
    if (regex.hasMatch(manifestContent)) {
      manifestContent = manifestContent.replaceFirst(
        regex,
        'android:label="$appName"',
      );
      await manifestFile.writeAsString(manifestContent);
    }
  }

  // 3. Run flutter_launcher_icons
  final result = Process.runSync('dart', [
    'run',
    'flutter_launcher_icons',
  ], runInShell: true);

  if (result.stderr.toString().isNotEmpty) {}
}
