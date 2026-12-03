#!/usr/bin/env python3
"""Keep the macOS host loadable and safe below the APIs it was written for.

Builds with an older deployment target (for example Intel macOS 11) weak-link
newer symbols, which are NULL at run time on older systems. Fix the vendored
version checks that do not match the APIs they guard:

- Microphone discovery uses AVCaptureDeviceTypeMicrophone/External (macOS 14)
  behind a macOS 10.15 check; use the legacy device list before 14.
- The system audio tap (AudioHardwareCreateProcessTap) is macOS 14.2, not 14.0.
- libdisplaydevice reads kIOMainPortDefault (macOS 12); MACH_PORT_NULL is the
  documented equivalent default port on every version.

Validate all pinned anchors before writing. Reapplying this overlay is a no-op.
"""
from pathlib import Path
import sys


def apply(source):
    changes = {}

    def replace(relative, old, new, count=1):
        path = source / relative
        text = changes.get(path, path.read_text())
        if text.count(new) == count and text.count(old) == 0:
            return
        if text.count(old) != count:
            raise SystemExit(f'Unsupported macOS legacy source: {relative}: {old[:60]!r}')
        changes[path] = text.replace(old, new)

    replace('src/platform/macos/av_audio.mm',
            '''  if ([[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion) {10, 15, 0})]) {
    BOOST_LOG(debug) << "Using modern AVCaptureDeviceDiscoverySession API"sv;''',
            '''  // AVCaptureDeviceTypeMicrophone/External are macOS 14 symbols (NULL before).
  if ([[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion) {14, 0, 0})]) {
    BOOST_LOG(debug) << "Using modern AVCaptureDeviceDiscoverySession API"sv;''')
    replace('src/platform/macos/av_audio.mm',
            '''  if (![[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion) {14, 0, 0})]) {
    BOOST_LOG(error) << "macOS version requirement not met (need 14.0+)"sv;''',
            '''  // AudioHardwareCreateProcessTap and CATapDescription's initializers are macOS 14.2.
  if (![[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion) {14, 2, 0})]) {
    BOOST_LOG(error) << "macOS version requirement not met (need 14.2+)"sv;''')
    replace('third-party/libdisplaydevice/src/macos/mac_api_layer.cpp',
            'IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)',
            'IOServiceGetMatchingServices(MACH_PORT_NULL, matching, &iterator)')

    for path, text in changes.items():
        path.write_text(text)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('usage: patch-host-macos-legacy.py SOURCE')
    apply(Path(sys.argv[1]))
