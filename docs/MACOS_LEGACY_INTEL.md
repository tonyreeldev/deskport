# Legacy Intel macOS build (intel-macos11 branch)

This branch is a personal port for **older Intel Macs**: x86_64, macOS 11 Big
Sur and later. It is not the current DeskPort release, which targets Apple
silicon and the newest macOS. Every commit on this branch serves the legacy
build; upstream remains the reference for current Macs.

## What differs from the current release

- Qt 6.5 (the last Qt with macOS 11 support) instead of the repository's Qt.
- Host dependencies (FFmpeg, Boost, libdatachannel, miniupnpc) rebuilt for a
  macOS 11 deployment target with `scripts/build-macos-deps.sh`.
- Screen capture falls back to CGDisplayStream before macOS 12.3; features
  that need newer macOS (unattended login item, system audio tap) are hidden
  or disabled there.
- The bundle uses `deskport.icns`, because the `.icon` asset needs Xcode 26.
- Fixes found while testing this build with a Windows host: short local
  session socket names, a saved IP fallback for hosts bound by name, a fixed
  resolution for software-encoding Windows hosts, the device name in the
  session window title and translated session status text.

## Build

```sh
bash scripts/build-macos-deps.sh   # prints the exports below
DESKPORT_ARCH=x86_64 DESKPORT_MACOS_MIN=11.0 \
DESKPORT_QT_BIN=<Qt 6.5>/macos/bin DESKPORT_FFMPEG_ROOT=... \
DESKPORT_DEP_PREFIX=... DESKPORT_DEP_LIB_PATHS=... DESKPORT_BOOST_SOURCE_DIR=... \
DESKPORT_SIGN_IDENTITY=- DESKPORT_ALLOW_ADHOC=1 bash scripts/package-macos.sh
```

Packages from this branch are ad-hoc signed for local use and are not
notarized release downloads.
