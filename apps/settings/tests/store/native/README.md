# Native store integration tests

This non-installed harness builds the real CLI, Services page, update agent and installer from the working tree. A second executable substitutes the fixture trust root and local asset transport. It shares the production verification, file operations, runtime probe and consent code. Never install the fixture executables. Test keys are short-lived and unrelated to a publisher.

Run the native-store workflow in a disposable CI environment. It checks out the v0.2.0 parser at `6064e0a1d65ef9393ff6ede4678003edc91076fd` and the pre-change parser at `29337f5f0bc98798977761f78b7b2add7d416e9f`. The CMake checks validate file hashes before compiling these sources. Each client starts from an empty profile. The TLS fixture serves two signed catalogs with consecutive sequence numbers and no production network access. Public metadata fixtures are the original NkMail v0.1.3 and NkMonitor v0.1.0 flatpak-release.json files. Their SHA-256 values are fixed in transactions.py.

To reproduce on a disposable Linux machine with Qt 6.8+, install the test dependencies listed in `container.sh` there. Check out both referenced trees separately and run as a non-root user from the current repository.

```sh
export QT_QUICK_BACKEND=software QT_QPA_PLATFORM=offscreen QT_QPA_OFFSCREEN_NO_GLX=1
export QT_QUICK_CONTROLS_STYLE=Basic LANG=C.UTF-8
cmake -S apps/settings/tests/store/native -B build-native-store -GNinja \
    -DCMAKE_BUILD_TYPE=Release -DQT_QML_NO_CACHEGEN=ON \
    -DLEGACY_TREE="$LEGACY" -DBASELINE_TREE="$BASELINE"
cmake --build build-native-store --parallel 3
ctest --test-dir build-native-store --output-on-failure --parallel 2
```

Use both checkout paths for release acceptance. Omitting them limits the local build to the current client. The suite checks malformed tar records, ABI and signature errors, actual missing QML modules and desktop plugins, interrupted first install and update, disk budget, lock contention, modified files, cancellation, negative replacement and origin changes, explicit opening, update detection and uninstall with a coexisting Flatpak record and desktop entry. The background process test runs the agent entry point with a signed metadata cache and no candidate archive. It checks update detection, revocation and preservation of the active version. The CI container supplies a separate noexec tmpfs at `/native-noexec` and sets `NATIVE_TEST_NOEXEC_DIR` to test rejection before activation. The runtime suite also removes the SVG image plugin independently of QML and the platform plugin. Optional `NATIVE_TEST_SQ` selects a local Sequoia executable for ephemeral fixture signing on hosts without GnuPG agent sockets. Verification always uses gpgv.

The NkMonitor release workflow separately installs the real production payload in clean Debian 13 and Ubuntu 26.04 userspaces and requires its own native architecture and Wayland checks. These isolated tests do not replace desktop integration and restart acceptance.
