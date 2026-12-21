import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Stage 4.39 Batch 4 — Android & iOS Security Hardening', () {
    test(
      'F-15 Release signing forbids debug fallback, enforces credentials, and enables R8',
      () {
        final gradleFile = File('android/app/build.gradle.kts');
        expect(gradleFile.existsSync(), isTrue);
        final gradle = gradleFile.readAsStringSync();

        expect(gradle, isNot(contains('signingConfigs.getByName("debug")')));
        expect(gradle, contains('signingConfigs.getByName("release")'));
        expect(gradle, contains('create("release")'));
        expect(gradle, contains('key.properties'));
        expect(gradle, contains('ANDROID_KEYSTORE_PATH'));
        expect(gradle, contains('ANDROID_KEYSTORE_PASSWORD'));
        expect(gradle, contains('ANDROID_KEY_ALIAS'));
        expect(gradle, contains('ANDROID_KEY_PASSWORD'));
        expect(
          gradle,
          contains('GradleException(releaseSigningFailureReason)'),
        );
        expect(gradle, contains('isMinifyEnabled = true'));
        expect(gradle, contains('isShrinkResources = true'));
        expect(gradle, contains('"proguard-rules.pro"'));

        final proguardFile = File('android/app/proguard-rules.pro');
        expect(proguardFile.existsSync(), isTrue);
        final proguard = proguardFile.readAsStringSync();
        expect(proguard, contains('io.flutter.embedding.**'));
        expect(proguard, contains('com.google.android.gms.maps.**'));
        expect(proguard, contains('com.baseflow.geolocator.**'));

        final gitignore = File('.gitignore').readAsStringSync();
        expect(gitignore, contains('android/key.properties'));
        expect(gitignore, contains('*.jks'));
        expect(gitignore, contains('*.keystore'));
      },
    );

    test(
      'F-02 Android manifest and backup rules disable cloud backup and device transfer',
      () {
        final manifestFile = File('android/app/src/main/AndroidManifest.xml');
        expect(manifestFile.existsSync(), isTrue);
        final manifest = manifestFile.readAsStringSync();

        expect(manifest, contains('android:allowBackup="false"'));
        expect(
          manifest,
          contains('android:fullBackupContent="@xml/backup_rules"'),
        );
        expect(
          manifest,
          contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
        );
        expect(manifest, contains('android.permission.ACCESS_COARSE_LOCATION'));
        expect(manifest, contains('android.permission.ACCESS_FINE_LOCATION'));
        expect(manifest, isNot(contains('ACCESS_BACKGROUND_LOCATION')));
        expect(manifest, isNot(contains('usesCleartextTraffic')));

        final backupRules = File(
          'android/app/src/main/res/xml/backup_rules.xml',
        );
        expect(backupRules.existsSync(), isTrue);
        final backupContent = backupRules.readAsStringSync();
        expect(
          backupContent,
          contains('<exclude domain="sharedpref" path="." />'),
        );
        expect(
          backupContent,
          contains('<exclude domain="database" path="." />'),
        );
        expect(backupContent, contains('<exclude domain="file" path="." />'));

        final extractionRules = File(
          'android/app/src/main/res/xml/data_extraction_rules.xml',
        );
        expect(extractionRules.existsSync(), isTrue);
        final extractionContent = extractionRules.readAsStringSync();
        expect(extractionContent, contains('<cloud-backup>'));
        expect(extractionContent, contains('<device-transfer>'));
        expect(
          extractionContent,
          contains('<exclude domain="sharedpref" path="." />'),
        );
      },
    );

    test(
      'F-14 iOS Info.plist declares foreground-only location usage without background modes',
      () {
        final infoPlistFile = File('ios/Runner/Info.plist');
        expect(infoPlistFile.existsSync(), isTrue);
        final plist = infoPlistFile.readAsStringSync();

        expect(
          plist,
          contains('<key>NSLocationWhenInUseUsageDescription</key>'),
        );
        expect(plist, contains('My Location'));
        expect(plist, isNot(contains('NSLocationAlwaysUsageDescription')));
        expect(
          plist,
          isNot(contains('NSLocationAlwaysAndWhenInUseUsageDescription')),
        );
        expect(plist, isNot(contains('UIBackgroundModes')));
      },
    );
  });
}
