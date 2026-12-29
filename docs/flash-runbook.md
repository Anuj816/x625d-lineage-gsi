# Flash runbook — LineageOS 18.1 (Android 11) GApps GSI on Infinix Hot 7 Pro X625D

> **Status: experimental, untested on this phone.** No one has booted this
> image on an X625D yet. It is built from pinned source + patches, and CI
> verifies the image shape/filesystem/GApps/properties, but that does not prove
> it will boot or that every hardware feature works. Do not proceed unless you
> can accept a soft-brick risk and have a recovery path.

This runbook keeps the existing setup as intact as possible:

- **Flashing target:** `system` partition only, plus a reversible `vbmeta`
  verity/verification disable and data/cache/metadata wipes.
- **Never flash or erase:** `boot`, `recovery`, `vendor`, `dtbo`, `preloader`,
  `lk`/`lk2`, or any other firmware partition. Do **not** relock the bootloader.
- **Root:** the phone is rooted by Magisk in the recovery partition
  (`Ramdisk: No`). The build does **not** include PHH `su` or Lineage `su`;
  Magisk stays the only root. Whether the existing Android 9-era Magisk works
  with Android 11 is **unknown** until tested. If root is missing after
  flashing, do not re-patch boot/recovery without deciding that separately.
- **Host:** Bugjaeger on a second Android phone over USB OTG is the normal
  flashing host. A borrowed PC is an emergency fallback only.
- **No physical buttons on the X625D:** every mode change must be done from
  software (ADB/fastboot) or rely on the phone's failure fallback; the phone has
  sometimes entered fastboot automatically after a failed boot.

Artifacts are published on the GitHub prerelease for the CI run (and as the
workflow artifact):

- `system.img` — raw ext4 image for direct fastboot/Bugjaeger flashing, if it
  is under GitHub's 2 GiB per-file release-asset limit.
- `system.img.xz` — compressed copy, always published (fallback/transfer).
- `SHA256SUMS`, `build-info.txt`, `build-manifest.xml`, `applied-patches.txt`,
  `patch-overlays.txt`, `patch-projects.tsv`, `patch.log`, `patch-summary.txt`,
  `image-verification.txt`, `image-props.txt`.
- If raw `system.img` is ≥ 2 GiB it is omitted from the release; download it
  from the workflow run's artifact instead and decompress it on the host
  (raw image required for flashing).

---

## 0. Read this first: stop gates

Complete **every** gate before flashing anything. If any gate fails, stop and
fix it or roll back plan; do not improvise partitions.

| Gate | Requirement |
|---|---|
| Battery / connection | X625D charged (preferably > 60%), stable USB OTG cable/connection, host phone charged. |
| Backups | `boot`, `recovery`, `vbmeta`, `vendor`, `system`, `para` dumped and pulled to the host; `metadata` too if space allows. At least one **second copy** exists somewhere safe (another phone/PC/microSD/cloud). |
| Backup integrity | SHA-256 recorded, file size equals the device-reported partition size, and magic checks pass (see §2). |
| Root | Normal boot has working root: `su -c id` reports `uid=0(root)`. |
| Fastboot | Bugjaeger can reboot to fastboot, run `fastboot getvar product` (or show device info), **and reboot back to system**. Test this before flashing. |
| Host storage | Host phone has room for the backups (~4.8 GiB), the GSI raw image (~2 GiB), and a second copy (10–12 GiB free recommended). X625D `/sdcard` needs ~5 GiB free for temporary dumps before pulling. |
| Data | Personal data on X625D is backed up; userdata/cache/metadata will be erased. |
| Payload | Raw `system.img` downloaded and checksum/size verified; `vbmeta_noverify.img` prepared and verified (§3). |
| No-buttons plan | You know how to get to fastboot from normal boot and what you will try if the phone bootloops. |

If you cannot pass the **backup**, **root**, or **fastboot round-trip** gate,
**do not flash**. A failed flash without verified backups can turn a soft brick
into a much harder recovery job.

---

## 1. Download the image to the host phone

Use the GitHub release for the successful workflow run (run link is in the
workflow summary) or the workflow artifact.

1. Download **`system.img`** (raw) directly on the host phone when the release
   includes it. It is the primary Bugjaeger-flashable payload.
2. Download `SHA256SUMS`, `build-info.txt`, `RELEASE_NOTES.md` for the record.
3. Verify the raw image before flashing if at all possible:
   - Compare its byte size with `size_bytes` in `build-info.txt`.
   - Compute SHA-256 with a checksum app/Termux (`sha256sum system.img`) and
     compare with `SHA256SUMS`. If no hashing tool is available on the host,
     at least confirm the size was reported and the HTTPS download completed;
     a transfer-corrupted image must not be flashed.
4. If the release omitted `system.img` because it is ≥ 2 GiB: download the
   workflow artifact, unzip it on a host that can decompress (borrowed PC, or
   Termux on the host phone), and use the raw `system.img`. `system.img.xz`
   requires an xz decompressor; it is a backup path, not the normal Bugjaeger
   payload.

Expected image properties (also printed in `image-verification.txt` and
`build-info.txt`): raw ext4 (not Android sparse), Android 11 / LineageOS 18.1,
`lineage_arm64_bgN-userdebug`, GApps included (`GmsCore`, `Phonesky`,
`SetupWizard`, `WebViewGoogle`), no bundled PHH/Lineage `su`.

---

## 2. Pre-flight checks on the X625D (read-only)

Use Bugjaeger's ADB connection (or `adb` in a shell).

### 2.1 ADB and root

From the host:

```sh
adb devices
# should list the X625D as "device" (not "unauthorized")

adb shell su -c id
# must print: uid=0(root) gid=0(root) ... (Magisk prompt may appear on phone)
```

If `su -c id` fails, stop. Backups and `vbmeta` preparation rely on working
root in normal boot.

### 2.2 Partition names and sizes

Open an ADB shell on the X625D and run (as root):

```sh
adb shell
su
ls -l /dev/block/by-name/
```

Confirm the expected names exist: `boot`, `recovery`, `vbmeta`, `vendor`,
`system`, `para`, `metadata`, `userdata`, `cache`. Record any differences.
The X625D has **no** `misc` partition; `para` is used as `/misc` (BCB).

Record the exact partition sizes (in bytes). One way, still in the root shell:

```sh
for p in boot recovery vbmeta vendor system para metadata userdata cache; do
  dev="$(readlink -f /dev/block/by-name/$p)"
  secs="$(cat /sys/class/block/$(basename "$dev")/size)"
  echo "$p $dev $secs sectors $((secs * 512)) bytes"
done
```

Expected sizes from the stock `MT6765_Android_scatter.txt` (`x625d_h623`,
2020-09-17) — **confirm against the live device output**: `system`
0xed8ce000 = 3,985,432,576 B (~3.71 GiB), `vendor` 0x2c000000 = 738,197,504 B
(~704 MiB), `boot` and `recovery` 33,554,432 B each, `vbmeta` partition
0xf32000 (15,929,344 B; the stock image itself is 4,096 B), `metadata` 32 MiB,
`para` 512 KiB. Write down the numbers. If the device differs, prefer the
live device values and stop to understand why before flashing.

### 2.3 Test fastboot round-trip before touching anything

1. From the host, with the phone booted normally: `adb reboot bootloader`
   (or use Bugjaeger's reboot-to-bootloader action).
2. In Bugjaeger's fastboot screen run `fastboot getvar product` / read device
   info. It should respond with the device's product/codename. Do not flash.
3. Reboot back to system: `fastboot reboot` / Bugjaeger reboot action.
4. Wait for normal boot and confirm it is still rooted (`adb shell su -c id`).

If fastboot is not visible to Bugjaeger, or the phone does not come back from
fastboot, stop and resolve that before flashing. Keep a note of what
`fastboot getvar` prints, including `unlocked`/`secure` if available.

---

## 3. Back up partitions (mandatory)

Backups are taken from the rooted normal-boot system. `/sdcard` lives on
`userdata`, which **will be erased** — so you must pull the dumps off the phone
and keep a second copy before flashing.

### 3.1 Dump on the X625D

In the root ADB shell (`adb shell` then `su`):

```sh
mkdir -p /sdcard/x625d-backup
cd /sdcard/x625d-backup

for p in boot recovery vbmeta vendor system para; do
  echo "Dumping $p ..."
  dd if=/dev/block/by-name/$p of=/sdcard/x625d-backup/$p.img bs=1M
done

# If space allows (recommended; only 32 MiB):
dd if=/dev/block/by-name/metadata of=/sdcard/x625d-backup/metadata.img bs=1M
```

Notes:
- `system` is ~3.71 GiB and `vendor` ~704 MiB, so the dumps total ~4.4 GiB
  (~4.8 GiB with `metadata`); this needs ~5 GiB free on `/sdcard` and several
  minutes.
- Do not interrupt `dd`. Check that each file was created.

### 3.2 Verify each dump on the device

Still in the root shell:

```sh
cd /sdcard/x625d-backup
ls -l
wc -c *.img
sha256sum *.img | tee SHA256SUMS
```

If `sha256sum` is missing on Android 9, compute SHA-256 on the host after
pulling with a checksum app or Termux (`sha256sum`) and record it in
`SHA256SUMS`; do not skip the size checks.

For every partition, compare `wc -c` byte count with the size from §2.2
(they must be **equal**, no rounding). Then magic checks:

```sh
# boot and recovery must begin with "ANDROID!"
head -c 8 boot.img; echo
head -c 8 recovery.img; echo

# vbmeta must begin with "AVB0"
head -c 4 vbmeta.img; echo

# system and vendor should have ext4 superblock magic 0xEF53 at byte 1080:
# little-endian bytes 53 ef
dd if=system.img bs=1 skip=1080 count=2 2>/dev/null | od -An -tx1
dd if=vendor.img bs=1 skip=1080 count=2 2>/dev/null | od -An -tx1
```

Also inspect the **header** bytes for boot/recovery (kernel/ramdisk present)
and record `para`/`metadata` sizes. If a magic does not match, stop: the
backup is not verified. (If `vendor.img` shows a different filesystem magic,
record what it is and do not proceed until you understand it; do not flash a
mismatched vendor backup.)

### 3.3 Pull to the host and keep a second copy

Exit the phone shell (`exit` twice, back to host), then pull from the host:

```sh
adb pull /sdcard/x625d-backup ./x625d-backup
ls -l ./x625d-backup
```

Using Bugjaeger without a shell: use its file manager to pull each file from
`/sdcard/x625d-backup/` to a folder on the host phone, and also pull
`SHA256SUMS`.

Verify on the host if possible (`sha256sum -c SHA256SUMS`). Then copy the whole
`x625d-backup` folder to a **second** location (host microSD/USB/cloud/PC). The
copy on the X625D alone is not a backup because userdata will be wiped.

> Full replacement of stock images in an emergency requires a fastboot host or
> a PC with SP Flash Tool + stock firmware. Your stock firmware package should
> be stored somewhere safe as the last-resort path.

### 3.4 Prepare `vbmeta_noverify.img` while backups are on `/sdcard`

The X625D needs verity/verification disabled for a custom system image
(per the X625D BoardConfig note; stock `vbmeta.img` in the firmware package was
inspected and its flags field at offset 120–123 is zero, with descriptors for
`boot`, `dtbo`, `vendor`, and chained `system`/`recovery`). Fastboot's
`--disable-verity --disable-verification` flags set bits 0 and 1 of the AVB
flags field at offset 120–123 (big-endian); the byte that carries those bits is
**offset 123**.

Use the backup `vbmeta.img` you just made and create a patched copy **on the
phone** (root shell, while `/sdcard/x625d-backup` still exists):

```sh
cd /sdcard/x625d-backup

# 1. Confirm this is an AVB image:
head -c 4 vbmeta.img; echo    # must print AVB0

# 2. Confirm the original flags byte at offset 123 is 0:
#    (if it is NOT 0, STOP — do not patch blindly; use fastboot with
#     --disable-verity --disable-verification from a PC/CLI instead.)
dd if=vbmeta.img bs=1 skip=123 count=1 2>/dev/null | od -An -tu1

# 3. Copy and set bit 0 (verity) + bit 1 (verification):
cp vbmeta.img vbmeta_noverify.img
printf '\003' | dd of=vbmeta_noverify.img bs=1 seek=123 conv=notrunc

# 4. Verify only that byte changed:
dd if=vbmeta_noverify.img bs=1 skip=123 count=1 2>/dev/null | od -An -tu1   # must print 3
```

Pull `vbmeta_noverify.img` to the host as well (along with the original
`vbmeta.img`; keep the original for rollback):

```sh
adb pull /sdcard/x625d-backup/vbmeta_noverify.img ./x625d-backup/
adb pull /sdcard/x625d-backup/vbmeta.img ./x625d-backup/
```

Do **not** flash a foreign `vbmeta` image. The original stock `vbmeta.img`
re-enables verity when flashed back.

Alternative only if Bugjaeger's fastboot can pass custom flags/commands:
`fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img`.
That is equivalent to flashing `vbmeta_noverify.img` without `--...` flags.
If Bugjaeger cannot pass flags, use the on-device patched image above through
Bugjaeger's normal vbmeta flash action.

---

## 4. Flash sequence (Bugjaeger fastboot)

Everything below is fastboot from the host phone. Keep the cable connected and
the X625D charged. Transfer of a ~2 GiB raw system image can take a while; do
not unplug or interrupt it.

Stop immediately if any command reports an error or the device drops off USB.

### Step A — Enter fastboot

From normal boot: `adb reboot bootloader`, or Bugjaeger's reboot → bootloader
option. Confirm fastboot is visible (`fastboot getvar product` / device info).

### Step B — Flash patched vbmeta (reversible AVB disable)

In Bugjaeger's fastboot flashing UI, flash the file:

- partition: **`vbmeta`**
- file: **`vbmeta_noverify.img`** (NOT the unmodified `vbmeta.img`)

Equivalent CLI: `fastboot flash vbmeta vbmeta_noverify.img`.

### Step C — Flash system (the only OS image flashed)

- partition: **`system`**
- file: **raw `system.img`** downloaded from the release/artifact

Equivalent CLI: `fastboot flash system system.img`.

Do not flash `boot`, `recovery`, `vendor`, `dtbo`, `preloader`, `lk`/`lk2`,
or any other partition. Do not relock the bootloader.

### Step D — Wipe incompatible state

The old data is Android 9 encrypted data and must not be reused.

1. Erase user data and cache: Bugjaeger's wipe userdata/cache action, or
   `fastboot -w` (equivalent to erasing `userdata` and `cache`). If using
   per-partition actions, explicitly erase **`userdata`** and **`cache`**.
2. **Erase `metadata`** (required): this is the raw 32 MiB FDE footer; Android
   11 cannot reuse Android 9 encryption metadata.
3. If the device keeps booting into recovery instead of system, erase
   **`para`** to clear a stale bootloader control block (BCB). On X625D
   `/misc` is mapped to `para`; there is no separate `misc` partition. The user
   has previously seen the device fall back to fastboot after failures.
4. If Bugjaeger rejects or does not offer erase for `metadata`/`para`, use the
   borrowed PC with Android platform-tools fastboot for those erases. Do not
   skip them.

### Step E — First boot

Reboot to system (`fastboot reboot` or Bugjaeger reboot action). Do not boot
into recovery, do not flash anything else.

- First boot can take a long time (GApps setup, dex optimization); allow
  several minutes and keep power connected. Lack of immediate boot is not proof
  of failure.
- Expected first-boot setup: Google/Lineage setup wizard, then check basic
  hardware/network.

---

## 5. Troubleshooting and capturing evidence

If the phone does not boot normally:

1. Wait a reasonable first-boot period (≥ 10–15 minutes) before assuming a
   bootloop; the MT6765 is slow and GApps/dexopt is heavy.
2. Observe and write down: what appears on screen (logo, boot animation,
   flicker, recovery, fastboot), whether it vibrates/reboots, and how long
   between reboots.
3. If it boots to fastboot (automatically or via key-less fallback), connect
   Bugjaeger and record `fastboot getvar product` / device state. Do not flash
   random images.
4. If `adb` appears during a partial boot (`adb devices` shows `device` or
   `unauthorized`), capture logs if authorized:
   `adb logcat -d > logcat-firstboot.txt`, `adb shell dmesg > dmesg.txt`.
   After a data wipe adb may be unauthorized; that is expected.
5. If a pstore/last kernel log is obtainable from an existing recovery/root
   path without changing partitions, save it. Do not flash recovery to get it.
6. If it still fails after a reasonable wait, roll back (§7) rather than
   flashing speculative files.

A known slow/blank first boot, repeated recovery landing, or no-ADB state is
reported evidence to diagnose — not a reason to flash boot/recovery/vendor.

---

## 6. Post-boot checklist

After setup completes, check and record results:

- Play Store / Google basics, setup wizard, WebView-dependent apps.
- Wi-Fi, mobile data, calls, SMS (VoLTE/IMS may not work on a GSI with stock
  vendor — record behavior, do not assume).
- Bluetooth, audio/mic/speaker/headphones, cameras (photo/video), fingerprint,
  sensors, GPS, USB/ADB, charging, hotspot.
- Performance and battery/temperature behavior.
- **Root:** install the Magisk app (data was wiped), then test
  `su -c id` from normal boot. Root is **unknown** on Android 11 with the
  existing recovery-partition Magisk. If root is missing, collect evidence and
  stop; do not patch boot/recovery without a separate decision and backup.

---

## 7. Rollback to stock (fastboot)

You have verified stock backups for `boot`, `recovery`, `vbmeta`, `vendor`,
`system`, `para`, and (if taken) `metadata`. Keep the original stock `vbmeta.img`
and a copy of `system.img` under clear names (for example
`stock-system.img`, `stock-vbmeta.img`) so you do not mix them with the GSI.

1. Enter fastboot: `adb reboot bootloader` if the system still responds
   (otherwise use the device's fastboot fallback; the user has seen it enter
   fastboot after a failed boot).
2. Flash back the stock partitions that were changed:

   ```sh
   fastboot flash system stock-system.img
   fastboot flash vbmeta stock-vbmeta.img
   ```

   In Bugjaeger, flash the stock `system.img` backup to `system` and the
   original stock `vbmeta.img` to `vbmeta`. Flashing the unmodified stock
   `vbmeta` re-enables verity/verification.
3. Wipe userdata/cache/metadata (and `para` if needed) as in Step D.
4. `fastboot reboot` and wait for the stock system to boot (first boot after
   wipe can take a while).

You should not need to flash `boot` or `recovery` for this rollback because
this runbook never touched them. If you ever do need to restore them (or the
phone shows no fastboot/ADB at all), use the stock firmware package
(`/sdcard/Download/Infinix-Hot-7-Pro-X625D.zip`; see
[`docs/stock-firmware-notes.md`](stock-firmware-notes.md) for verified hash,
scatter and contents) and SP Flash Tool from the borrowed PC as the emergency
last resort. Prefer **Download Only** in SP Flash Tool; avoid **Format All +
Download** because it can erase NVRAM/IMEI/calibration data. Do not flash
`preloader`/`lk`/other firmware partitions casually.

---

## 8. If something goes wrong before flashing

- **Bugjaeger cannot see the phone / no root / fastboot fails:** stop; no
  partitions were changed. Fix host/cable/authorization first.
- **Backup size or magic mismatch:** do not proceed. Re-dump or verify on a
  PC; a bad backup is worse than no flash.
- **Wrong file selected:** before pressing flash, double-check partition name
  and filename. `vbmeta` gets `vbmeta_noverify.img`; `system` gets raw
  `system.img`. Never select `boot`/`recovery`/`vendor`.
- **SHA-256 mismatch:** re-download the image; never flash a corrupted file.
