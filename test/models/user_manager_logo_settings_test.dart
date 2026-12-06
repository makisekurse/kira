import 'package:flutter_test/flutter_test.dart';
import 'package:kira/backup/backup_category.dart';
import 'package:kira/models/theme_settings.dart';
import 'package:kira/models/user_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'app logo path is fixed to default launcher asset and logo_index is retired',
    () async {
      SharedPreferences.setMockInitialValues({'logo_index': 1});
      final user = UserManager();
      await user.init();

      expect(ThemeSettings.appLogoPath, 'assets/ic_launcher.png');
      expect(user.appLogoPath, 'assets/ic_launcher.png');
      expect(BackupSchema.retiredKeys, contains('logo_index'));
    },
  );
}
