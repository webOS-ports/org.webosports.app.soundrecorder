# Sound Recorder tests

## QML (`qml/`), on the build host

    tests/run-qml-tests.sh [path to luneos-components]
    PROFILES=q25 tests/run-qml-tests.sh ...     the screens on one device only
    TESTS= tests/run-qml-tests.sh ...           only the screens

- `tst_recordings.qml`: `qml/js/Recordings.js` - names, formats (only
  those Qt can write offered, MP3 always, an unwritable stored one
  recording MP3), times, search, sorting, the meter's decibels.
- `tst_ui.qml`: the app itself, `qml/main.qml` and its pages, with
  luneos-components' desktop stand-ins (`test/imports`) and
  `qml/imports/SoundRecorderApp`, a QML stand-in for the C++ plugin over
  files held in memory. Empty list, order, search, the player opening in
  place, rename (cleaned names, never over another), delete, the rename
  and delete dialogs from the player and from the menu (Cancel keeps, OK
  acts, a cancelled name is not offered again), swipe to delete (long
  swipe asks, Cancel keeps, short swipe springs back), the "…" menu, the
  notice's close key, the screen kept on (what the display manager is
  asked, and let go), the privacy switch and full storage refusing to
  record, the
  unfinished recording kept out of the list, preferences (offering the
  formats the recorder can write; mono and the quality reaching the
  recorder, no quality for lossless formats), and the list giving way to
  a recording on a short screen. Run once.
- `tst_screens.qml`: every screen of the app, once per device screen in
  `PROFILES` - by default the mindphone (480x800), the Q25 (720x720), the
  TouchPad (1024x768) and the FuriPhone FLX1s (`radon`, 720x1600, with a
  notch and rounded corners), each with its own grid unit. The stand-ins
  read their profile once, as they load, so the script runs each against a
  copy of `LunaNext/Common` whose default profile is that one. The screens:
  the empty list, recordings, search and nothing found, a recording's
  player, the "…" menu, details, the rename and delete dialogs, swipe to
  delete, the notice, the privacy switch, the app menu, the preferences
  (top and bottom), and a recording in progress, paused, and its
  dashboard. Each is checked for what breaks a layout - shown, not empty,
  inside the window, the record button inside its bar, the dialogs and
  menus inside the window, the "…" menu at its button, the explanation
  under the list readable on the page, nothing wider than it - and saved as
  `build/test-output/ui/<profile>-<screen>.png`, with radon's notch and
  corners painted over it (`PanelShape.qml`) to show what the panel hides.
  The recording is a real one, from the build host's microphone through Qt
  Multimedia, into `build/test-output/recordings` (removed after); it is
  skipped on a host without one. The microphone has to be closed behind
  another app and once nothing has been recorded for a while, and the level
  meter must not listen before the recorder has sound.

luneos-components needs its desktop build (`CONFIG+=desktop`), with the
LuneOS.Components plugin: its `image://artwork` provider draws the app's
buttons (`ArtworkImage`), and the test that they load fails without it. A
build of it made elsewhere can go ahead of the checkout's with
`tests/run-qml-tests.sh <luneos-components> -import <dir>`. The artwork
cache, like the preferences, goes to a throwaway directory. The style is
named by its module, `QT_QUICK_CONTROLS_STYLE=QtQuick.Controls.LuneOS`: Qt 6
takes a plain "LuneOS" for a module of that name and fails with "module
LuneOS is not installed".

## Unit tests (`unit/`), gtest

The plugin's C++: `FileOperations` (listing, rename that never replaces,
confinement to the folder against "..", symlinks and subfolders),
`AudioPeak::peak` (every sample format, full scale both ways, unaligned
buffers, partial samples), the meter's fall-back and the encoder ranks
(`EncoderRanks`: ours first, so a rank set from outside still wins).

There is no recipe sysroot with Qt Multimedia and googletest together, so
`host-sysroot.sh` puts one together from a build's sysroot components and
`host-toolchain.cmake` builds against it with the host's compiler and the
build's native Qt tools (moc must match the target Qt):

    tests/host-sysroot.sh <build TMPDIR> <sysroot>
    cmake -S . -B build/tests -G Ninja -DBUILD_TESTING=ON \
        -DCMAKE_TOOLCHAIN_FILE=tests/host-toolchain.cmake \
        -DTEST_SYSROOT=<sysroot> -DQT_HOST_PATH=<qtbase-native etc.>/usr
    ninja -C build/tests
    <sysroot>/usr/lib/ld-linux-x86-64.so.2 \
        --library-path <sysroot>/usr/lib:<sysroot>/usr/lib/pulseaudio build/tests/tests/soundrecorder-tests

The script's list of components is what Qt and its libraries needed on
2026-10-15; a later build may need another, from the same
`sysroots-components` directory. The tests were mutation-checked: rename without
`RENAME_NOREPLACE`, no confinement, ignoring negative samples, the wrong
full scale, a meter that never falls and ranks that would override one set
from outside each fail them; so do, in the QML tests, offering formats
without MP3, recording a stored format that cannot be written and a
Channels preference that does not reach the recorder.

## Sanitizers and valgrind

Host compilers with `-fsanitize=address,undefined` (GCC with
`-static-libasan -static-libubsan`, Clang) and `-fsanitize=thread
-static-libtsan`, against the same sysroot, run through its loader. TSan
re-executes itself to turn off address randomisation, which loses the
loader; run it under `setarch x86_64 -R`. Valgrind:

    valgrind --leak-check=full --errors-for-leak-kinds=definite \
        <sysroot>/usr/lib/ld-linux-x86-64.so.2 --library-path ... soundrecorder-tests

## Static analysis

    APP_SYSROOT=<sysroot> tests/static-analysis.sh

gcc `-fanalyzer` at -O0 and -O2, the clang analyzer with the alpha
checkers, clang-tidy, cppcheck (exhaustive, inconclusive), flawfinder, and
Coccinelle with `cocci/`. sparse parses C only.

## Six builds

    tests/build-matrix.sh <build TMPDIR> <x86-64 sysroot> <Qt host dir> <out dir>

GCC and Clang for armv7, aarch64 and x86-64, with `-Wall -Wextra
-Wpedantic -Wshadow -Wold-style-cast` and more; fails on any warning in the
app's code. armv7 GCC prints a `-Wpsabi` note (not a warning) from
libstdc++'s `std::map` header for `QVariantMap`.

## On a device

    tools/install.sh <build dir> <adb serial>
    tools/test-device.sh <adb serial> <name> [seconds]

Records in MP3, AAC, Ogg Vorbis, Opus (when offered: without an Opus
encoder the app records MP3 and the case is skipped), FLAC and WAV, in
mono (MP3, Opus), and in MP3 at Low and at Very high quality (Very high
must come out at least half again Low's bit rate), through the
`record`/`stop` launch actions,
pulls each file and checks with ffprobe/ffmpeg that it is that format, has
sound in it, and is as long as the app says. Screenshots and files go to
`build/test-output/device/<name>/`; the app's preferences are put back and
the test recordings deleted. Last it closes the app while it records: the
recording must be kept and the app must not crash (`coredumpctl` lists no
new `qml-runner`).

Passed on the mindphone (armv7, 480x800) with every case, with LuneOS's
Qt Multimedia patch 0006 and gst-plugins-base's Opus, and on the TouchPad
(armv7, 1024x768) with MP3, FLAC and WAV, 2026-10-15.
