# FIC standalone Android Builder regression fixture
Run only on a disposable local Android emulator. Requires Gradle 8.9, JDK 17, Android SDK 35, ADB, and a Git checkout containing candidate 2d1ffb72584570e0f8a3cd4392eea04af3814ef8.

    bash run.sh /path/to/FlClash emulator-5554

The runner extracts the exact candidate Kotlin helper and checks its Git blob identifier. It builds two separately identified synthetic apps, checks the real builder with the dummy installed, then uninstalls it and checks the exact Android exception plus continued registration. It never establishes a VPN. No source checkout or normal FIC installation is modified. Validated here: Bash syntax and both XML manifests. Not yet built or run: host lacked Gradle, Android SDK, Kotlin and ADB. This fixture does not assert the shipped UI's saved package list flows into the helper.
