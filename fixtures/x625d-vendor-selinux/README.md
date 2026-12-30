# X625D stock vendor SELinux policy fixtures

Verification-only copies of the vendor policy files extracted from the stock
Infinix Hot 7 Pro X625D (Android 9 / vendor API 28) firmware package
`/sdcard/Download/Infinix-Hot-7-Pro-X625D.zip` (vendor ext4 image, path
`/vendor/etc/selinux/`). They are **not** flashed and are not part of the GSI.

Files:

- `plat_sepolicy_vers.txt` — stock vendor policy version (`28.0`)
- `vendor_sepolicy.cil.xz` — xz copy of stock `/vendor/etc/selinux/vendor_sepolicy.cil`
- `plat_pub_versioned.cil.xz` — xz copy of stock `/vendor/etc/selinux/plat_pub_versioned.cil`
- `SHA256SUMS` — hashes of the uncompressed files, checked after decompression

`scripts/check-selinux-split.sh` mirrors Android 11 `init`'s
`LoadSplitPolicy()` compile step using these stock vendor files plus the
platform SELinux policy extracted from the built `system.img`. A successful
compile is still a static check only; runtime policy loading on the device is
unverified until first boot.
