cd C:\BoxingGymSensorsProject\box_sensors

Write-Host "=== 1. Flutter doctor ==="
flutter doctor -v

Write-Host "=== 2. Stop Gradle daemons ==="
cd android
.\gradlew --stop
.\gradlew --status

Write-Host "=== 3. Gradle clean ==="
.\gradlew clean
cd ..

Write-Host "=== 4. Flutter clean ==="
flutter clean

Write-Host "=== 5. Delete android\.gradle (project Gradle cache) ==="
Remove-Item -Recurse -Force android\.gradle -ErrorAction SilentlyContinue

Write-Host "=== 6. Get dependencies ==="
flutter pub get

Write-Host "=== 7. Upgrade dependencies within current constraints ==="
flutter pub upgrade

Write-Host "=== 8. Check outdated packages ==="
flutter pub outdated

Write-Host "=== 9. Analyze project ==="
flutter analyze

# === 9b. Debug build (optional, remove the # to enable; adds several minutes) ===
# Write-Host "=== 9b. Build debug APK ==="
# flutter build apk --debug

Write-Host "=== 10. Build release App Bundle ==="
flutter build appbundle --release

Write-Host "=== DONE ==="
