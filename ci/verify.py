"""Verify the packaged ARMv7 executable and the seals required by legacy iOS."""
# Adapted from EightFin ci/verify.py (MIT). See LICENSE for its notice.
import hashlib
import plistlib
import struct
import sys
import zipfile

root = "Payload/LegacyFinMusic.app/"
with zipfile.ZipFile(sys.argv[1]) as ipa:
    info_data = ipa.read(root + "Info.plist")
    info = plistlib.loads(info_data)
    assert info["CFBundleIdentifier"] == "org.legacyfin.music"
    assert info["MinimumOSVersion"] == "8.0"
    assert info["CFBundleExecutable"] == "LegacyFinMusic"
    assert info["UIDeviceFamily"] == [1, 2] and "audio" in info["UIBackgroundModes"]
    resource_path = root + "_CodeSignature/CodeResources"
    assert resource_path in ipa.namelist(), "Missing bundle resource seal"
    resources = ipa.read(resource_path)
    sealed_files = plistlib.loads(resources)["files"]
    for variant in ("Icon-60@2x.png", "Icon-76.png", "Icon-76@2x.png"):
        icon = ipa.read(root + variant)
        assert sealed_files[variant] == hashlib.sha1(icon).digest(), f"Icon seal mismatch: {variant}"
    binary = ipa.read(root + "LegacyFinMusic")

magic, cpu, subtype, kind, count = struct.unpack_from("<5I", binary)
assert (magic, cpu, subtype & 0xffffff, kind) == (0xfeedface, 12, 9, 2), "Expected ARMv7 executable"
offset = 28
versions = []
signature = None
for _ in range(count):
    command, size = struct.unpack_from("<II", binary, offset)
    assert size >= 8 and offset + size <= len(binary)
    if command == 0x25:  # LC_VERSION_MIN_IPHONEOS
        versions.append(struct.unpack_from("<I", binary, offset + 8)[0])
    if command == 0x1d:  # LC_CODE_SIGNATURE
        start, length = struct.unpack_from("<II", binary, offset + 8)
        signature = binary[start:start + length]
    offset += size
assert versions == [8 << 16], f"Unexpected iOS deployment target {versions}"
print("Verified LegacyFinMusic ARMv7 executable and iOS 8.0 minimum")

assert signature, "Missing executable signature"
tag, length, entries = struct.unpack_from(">III", signature)
assert tag == 0xfade0cc0 and length <= len(signature)
slots = dict(struct.unpack_from(">II", signature, 12 + i * 8) for i in range(entries))
directory = slots[0]
hash_offset, _, special = struct.unpack_from(">III", signature, directory + 16)
width, algorithm = struct.unpack_from("BB", signature, directory + 36)
assert special >= 3 and algorithm == 1 and width == 20, "Expected legacy SHA-1 directory"
start = directory + hash_offset - 3 * width
assert signature[start:start + width] == hashlib.sha1(resources).digest(), "Resource seal mismatch"
print("Verified bundle resource seal against the executable signature")

info_start = directory + hash_offset - width
assert signature[info_start:info_start + width] == hashlib.sha1(info_data).digest(), "Info.plist seal mismatch"
entitlements_start = slots[5]
magic, entitlements_length = struct.unpack_from(">II", signature, entitlements_start)
assert magic == 0xfade7171, "Expected XML entitlements"
entitlements = plistlib.loads(signature[entitlements_start + 8:entitlements_start + entitlements_length])
assert entitlements["application-identifier"] == info["CFBundleIdentifier"]
print("Verified bundle identity, sealed Info.plist and Home Screen icons")
