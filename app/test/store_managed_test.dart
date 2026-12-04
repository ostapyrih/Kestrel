import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/platform.dart';

void main() {
  test('store installs leave updates to the store', () {
    expect(storeManagedFor({'SNAP': '/snap/kestrel/12'}, '/x/kestrel'), isTrue);
    expect(
      storeManagedFor({'FLATPAK_ID': 'com.ostapyrih.kestrel'}, '/x'),
      isTrue,
    );
    expect(
      storeManagedFor(
        const {},
        r'C:\Program Files\WindowsApps\Kestrel_1.0.1.0_x64__abc\kestrel.exe',
        windows: true,
      ),
      isTrue,
    );
    // the Inno Setup install and the AppImage update themselves
    expect(
      storeManagedFor(
        const {},
        r'C:\Users\me\AppData\Local\Programs\Kestrel\kestrel.exe',
        windows: true,
      ),
      isFalse,
    );
    expect(
      storeManagedFor({'APPIMAGE': '/home/me/k.AppImage'}, '/tmp/x'),
      isFalse,
    );
  });
}
