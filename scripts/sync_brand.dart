import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

void main(List<String> args) async {
  print('======================================================');
  print('🔄 Syncing White-Label Branding from Admin Panel...');
  print('======================================================');

  final apiUrl = args.isNotEmpty 
      ? args[0] 
      : 'https://isaiparavaifm.vercel.app/api/config';

  print('📡 Fetching active branding from: $apiUrl');

  Map<String, dynamic> branding;
  try {
    final res = await http.get(Uri.parse(apiUrl)).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      print('❌ Failed to fetch config. HTTP ${res.statusCode}');
      exit(1);
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    branding = data['branding'] as Map<String, dynamic>? ?? {};
  } catch (e) {
    print('❌ Error connecting to backend: $e');
    exit(1);
  }

  final appName = branding['app_name'] ?? 'Tamil Radios FM';
  final logoUrl = branding['logo_url'] ?? '';
  final launcherIconUrl = branding['launcher_icon_url'] ?? '';

  // Use the logo URL (preferred in screenshot) or launcherIconUrl
  final targetImageUrl = (logoUrl.isNotEmpty) ? logoUrl : launcherIconUrl;

  print('🏷️  Target App Name: "$appName"');
  print('🖼️  Target Icon URL: $targetImageUrl');

  // 1. Download icon image
  if (targetImageUrl.isNotEmpty) {
    try {
      print('📥 Downloading icon artwork...');
      final imgRes = await http.get(Uri.parse(targetImageUrl));
      if (imgRes.statusCode == 200) {
        final logoPath = 'assets/images/app_logo_full.png';
        final birdPath = 'assets/images/app_bird_icon.png';
        await File(logoPath).writeAsBytes(imgRes.bodyBytes);
        await File(birdPath).writeAsBytes(imgRes.bodyBytes);
        print('✅ Saved to $logoPath and $birdPath (${imgRes.bodyBytes.length} bytes)');
      } else {
        print('⚠️ Could not download icon image: HTTP ${imgRes.statusCode}');
      }
    } catch (e) {
      print('⚠️ Failed to download icon: $e');
    }
  }

  // 2. Update AndroidManifest.xml app label
  final manifestFile = File('android/app/src/main/AndroidManifest.xml');
  if (manifestFile.existsSync()) {
    String manifestContent = await manifestFile.readAsString();
    final regex = RegExp(r'android:label="[^"]*"');
    if (regex.hasMatch(manifestContent)) {
      manifestContent = manifestContent.replaceFirst(regex, 'android:label="$appName"');
      await manifestFile.writeAsString(manifestContent);
      print('✅ Updated AndroidManifest.xml -> android:label="$appName"');
    }
  }

  // 3. Run flutter_launcher_icons
  print('⚙️  Regenerating native Android & iOS launcher icons...');
  final result = Process.runSync(
    'dart',
    ['run', 'flutter_launcher_icons'],
    runInShell: true,
  );

  print(result.stdout);
  if (result.stderr.toString().isNotEmpty) {
    print(result.stderr);
  }

  print('======================================================');
  print('🎉 SUCCESS! Home screen icon & app name are synced!');
  print('👉 Now build your app: flutter run  OR  flutter build appbundle');
  print('======================================================');
}
