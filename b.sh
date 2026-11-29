#!/bin/bash
set -e

# ============================================================================
# b.sh — SukiSU Nova (BUKAN ReSukiSU lagi)
# Basis: b.sh commit 9f6e7ec di repo ini — versi yang dipakai run #27
# (Build Kernel Otomatis #27, SUKSES 18 Okt 2026 22:04, 7m 53s,
# artifact Hasil-Kernel-Sprd 12,7 MB).
# Perubahan vs versi itu:
#   - ReSukiSU diganti SukiSU Nova v3.0.0 branch builtin
#     (git clone --depth 1 --branch builtin
#      https://github.com/SukiSU-Nova/SukiSU-Nova.git)
#   - SUSFS TETAP MATI: Nova v3.0.0 memanggil fungsi SUSFS yang
#     baru ada di SUSFS > v1.5.5, sedangkan susfs4ksu buat 4.14
#     cuma v1.5.5 (susfs_add_sus_path_loop,
#     susfs_get_enabled_features, susfs_add_sus_avd_allowed_by_type
#     dll. tidak ada di v1.5.5) — kalau KSU_SUSFS=y, build gagal
#     di compile/link Nova. Root tetap jalan tanpa SUSFS.
#   - Backport fixes Nova di kernel 4.14 (TAHAP 1b, sudah
#     terbukti di repo kernelworkspaces run #8 yang sukses):
#     guard static_call.h, guard KSU_NO_PREINIT, access_ok 3-arg,
#     kvcalloc -> kcalloc, guard pol/old_pol di rules.c.
#   - Manual hook TIDAK dipasang ulang: tree repo ini SUDAH
#     punya hook KSU nempel di fs/exec.c, fs/open.c, fs/stat.c,
#     kernel/reboot.c (era ReSukiSU), dan nama fungsinya SAMA
#     dengan yang Nova sediakan (ksu_handle_execveat,
#     ksu_handle_faccessat, ksu_handle_stat,
#     ksu_handle_sys_reboot). TAHAP 1c cuma VERIFIKASI hook itu
#     ada, plus HAPUS ret_hook newfstat/fstat64 dari fs/stat.c
#     karena fungsi ksu_handle_newfstat_ret /
#     ksu_handle_fstat64_ret TIDAK ADA di Nova v3.0.0
#     (itu yang bikin link error di kernelworkspaces run #7).
#   - path_umount SUDAH ADA di fs/namespace.c tree ini — jadi
#     backport cuma fallback kalau suatu hari hilang.
#   - TAHAP 1e (fix 2026-11-29, run #32 SUDAH boot tapi modul
#     mati): tree ini TIDAK PUNYA hook vfs_read/fstat. Nova
#     menyediakan handler ksu_handle_vfs_read /
#     ksu_handle_vfs_fstat di kernel/runtime/ksud.c, tapi tidak
#     ada yang memanggilnya — handler itu cuma dipanggil dari
#     hook manual di fs/read_write.c dan fs/stat.c. Tanpa hook
#     ini kernel tidak menyisipkan perintah KSU ke init.rc, jadi
#     init tidak pernah menjalankan "/data/adb/ksud post-fs-data",
#     ksud userspace tidak jalan, modul tidak pernah di-mount
#     (ZygiskNext "not installed", Zygisk bawaan "reboot
#     required" terus) — sementara su JALAN karena hook execve
#     tidak butuh rc injection. TAHAP 1e memasang hook
#     vfs_read di fs/read_write.c + hook fstat di newfstat /
#     fstat64 / compat-newfstat di fs/stat.c.
#   - LOCALVERSION "-Nova-@masalek" supaya kernelnya gampang
#     dibedakan dari build ReSukiSU.
# ============================================================================

# ==========================================
# INISIALISASI & PATH
# ==========================================
export KERNEL_ROOT=$GITHUB_WORKSPACE
export TOOLCHAIN_DIR=$KERNEL_ROOT/toolchain_download
export ARCH=arm64
export SUBARCH=arm64
export CC=clang
export CLANG_TRIPLE=aarch64-linux-gnu-
export BSP_BUILD_FAMILY=sharkl3
export BSP_BUILD_ANDROID_OS=y
export DEFCONFIG="a3core_eur_open_defconfig"

# ==========================================
# TAHAP 1: KSU Integration (SukiSU Nova builtin)
# ==========================================
echo "[+] Mengintegrasikan SukiSU Nova (builtin)..."
cd "$KERNEL_ROOT"

rm -rf "$KERNEL_ROOT/KernelSU"
git clone --depth=1 --branch builtin https://github.com/SukiSU-Nova/SukiSU-Nova.git "$KERNEL_ROOT/KernelSU"
echo "[+] SukiSU Nova commit: $(git -C "$KERNEL_ROOT/KernelSU" rev-parse HEAD)"
echo "[+] Branch ter-checkout: $(git -C "$KERNEL_ROOT/KernelSU" rev-parse --abbrev-ref HEAD)"

echo "[+] Cek symlink drivers/kernelsu:"
ls -la "$KERNEL_ROOT/drivers/" | grep -i kernelsu || echo "[!] drivers/kernelsu TIDAK ADA"
echo "[+] Opsi KSU di Kconfig SukiSU Nova:"
grep -n "^config \|^	bool\|default" "$KERNEL_ROOT/KernelSU/kernel/Kconfig" | head -60 || true

# Sanity: branch builtin HARUS punya config KSU_SUSFS di Kconfig.
# (Di Kconfig namanya ditulis "config KSU_SUSFS", BUKAN
# "CONFIG_KSU_SUSFS" — prefix CONFIG_ cuma ada di .config.)
grep -q 'config KSU_SUSFS' "$KERNEL_ROOT/KernelSU/kernel/Kconfig" || {
  echo "ERROR: config KSU_SUSFS tidak ada di KernelSU/kernel/Kconfig — branch builtin tidak terpasang dengan benar" >&2
  exit 1
}
echo "[+] config KSU_SUSFS ADA — builtin terpasang benar."

# ==========================================
# TAHAP 1b: Backport fixes Nova di kernel 4.14
# ==========================================
echo "[+] Backport fixes SukiSU Nova untuk kernel 4.14..."
cd "$KERNEL_ROOT"
python3 - <<'PY'
from pathlib import Path

def patch(path, old, new, what):
    p = Path(path)
    text = p.read_text()
    if new.strip() in text:
        print(f'{path}: {what} sudah ada, skip')
        return
    if old not in text:
        raise SystemExit(f'{path}: anchor untuk {what} tidak ditemukan — cek versi SukiSU yang ter-checkout')
    p.write_text(text.replace(old, new, 1))
    print(f'{path}: {what} dipasang')

# 1. static_call.h: static call baru ada di Linux 5.7+, kernel ini
#    4.14. Ini SATU-SATUNYA pemakaian static_call di branch builtin.
patch('KernelSU/kernel/kernel_includes.h',
    '#include <linux/static_call.h>',
    '#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 7, 0)\n'
    '#include <linux/static_call.h>\n'
    '#endif /* LINUX_VERSION_CODE >= KERNEL_VERSION(5, 7, 0) */',
    'guard static_call.h')

# 2. preinit.h: Makefile Nova nambah -DKSU_NO_PREINIT di command line,
#    dan file ini juga #define KSU_NO_PREINIT tanpa guard -> macro
#    redefined (-Werror). Bungkus dengan #ifndef.
patch('KernelSU/kernel/preinit/common/preinit.h',
    '#if !defined(CONFIG_ARM64) || !defined(KSU_CAN_USE_JUMP_LABEL)\n#define KSU_NO_PREINIT\n#endif',
    '#if !defined(CONFIG_ARM64) || !defined(KSU_CAN_USE_JUMP_LABEL)\n'
    '#ifndef KSU_NO_PREINIT\n'
    '#define KSU_NO_PREINIT\n'
    '#endif\n'
    '#endif',
    'guard KSU_NO_PREINIT di preinit.h')

# 3. kpm.c: access_ok() 2-arg cuma ada di kernel 5.0+, di 4.14
#    bentuknya access_ok(type, addr, size).
patch('KernelSU/kernel/extension/kpm/kpm.c',
    '    if (!access_ok(u64_to_user_ptr(cmd.result_code), sizeof(result))) return -EFAULT;',
    '#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 0, 0)\n'
    '    if (!access_ok(u64_to_user_ptr(cmd.result_code), sizeof(result))) return -EFAULT;\n'
    '#else\n'
    '    if (!access_ok(VERIFY_WRITE, u64_to_user_ptr(cmd.result_code), sizeof(result))) return -EFAULT;\n'
    '#endif',
    'guard access_ok 4.14 di kpm.c')

# 4. dispatch.c: fungsi alokasi array zeroed itu tidak ada di 4.14.
#    Ganti kcalloc: count dibatasi KSU_LOOKUP_SYMBOLS_MAX = 1024,
#    maks 8 KB, kmalloc cukup. Free-nya pakai kvfree (tetap benar
#    untuk pointer kmalloc).
#    (CATATAN: komentar di bawah sengaja TIDAK menyebut nama fungsi
#    lama, karena verifikasi grep di bawah akan gagal kalau ada.)
patch('KernelSU/kernel/supercall/dispatch.c',
    '    names = kvcalloc(cmd.count, sizeof(*names), GFP_KERNEL);\n'
    '    addrs = kvcalloc(cmd.count, sizeof(*addrs), GFP_KERNEL);',
    '    /* fungsi alokasi array zeroed itu tidak ada di 4.14; maks 1024 entri x 8 byte = 8 KB, kcalloc cukup */\n'
    '    names = kcalloc(cmd.count, sizeof(*names), GFP_KERNEL);\n'
    '    addrs = kcalloc(cmd.count, sizeof(*addrs), GFP_KERNEL);',
    'kcalloc di dispatch.c')

# 5. rules.c: 'pol' dan 'old_pol' cuma dipakai di cabang kernel
#    >= 5.10; di 4.14 mereka unused dan build ini -Werror.
patch('KernelSU/kernel/selinux/rules.c',
    '    struct selinux_policy *pol, *old_pol;\n    struct policydb *db;',
    '#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 10, 0)\n'
    '    struct selinux_policy *pol, *old_pol;\n'
    '#endif\n'
    '    struct policydb *db;',
    'guard pol/old_pol di rules.c')
PY
# Verifikasi: tidak ada pemakaian static_call lain yang butuh header
# itu, dan tidak ada lagi kvcalloc di tree Nova.
grep -n -A1 -B1 'static_call.h' KernelSU/kernel/kernel_includes.h
if grep -rn 'static_call\|STATIC_CALL' KernelSU/kernel/ --include='*.c' --include='*.h' | grep -v 'kernel_includes.h'; then
  echo "ERROR: ada pemakaian static_call di luar kernel_includes.h — guard saja tidak cukup" >&2
  exit 1
fi
if grep -rn 'kvcalloc' KernelSU/kernel/ --include='*.c' --include='*.h'; then
  echo "ERROR: masih ada kvcalloc di tree Nova" >&2
  exit 1
fi
echo "[+] Backport fixes Nova 4.14 OK"

# ==========================================
# TAHAP 1c: Verifikasi manual hook (sudah nempel di tree) +
# hapus ret_hook newfstat/fstat64 (tidak ada di Nova)
# ==========================================
echo "[+] Verifikasi manual hook yang sudah ada di tree..."
cd "$KERNEL_ROOT"
# Hook-hook ini nempel di tree sejak era ReSukiSU dan nama fungsinya
# SAMA dengan yang Nova sediakan — jadi tidak perlu dipasang ulang.
grep -q 'ksu_handle_execveat' fs/exec.c || { echo "ERROR: hook execve tidak ada di fs/exec.c" >&2; exit 1; }
grep -q 'ksu_handle_faccessat' fs/open.c || { echo "ERROR: hook faccessat tidak ada di fs/open.c" >&2; exit 1; }
grep -q 'ksu_handle_stat' fs/stat.c || { echo "ERROR: hook newfstatat tidak ada di fs/stat.c" >&2; exit 1; }
grep -q 'ksu_handle_sys_reboot' kernel/reboot.c || { echo "ERROR: hook reboot tidak ada di kernel/reboot.c" >&2; exit 1; }
echo "[+] Hook execve/faccessat/newfstatat/reboot ADA di tree."

# TAPI: fs/stat.c tree ini juga memanggil ksu_handle_newfstat_ret
# dan ksu_handle_fstat64_ret — dua fungsi itu TIDAK ADA di Nova
# v3.0.0 (dicek di clone builtin commit 4bec532 + GitHub code
# search: 0 hasil). Kalau dibiarkan, build gagal di LINK vmlinux
# (undefined reference — persis kernelworkspaces run #7).
# Hook ret itu cuma dibutuhkan Android 16+, HP ini Android 13.
# Hapus baris-baris yang memanggil kedua fungsi itu (baris extern
# dan baris call). JANGAN hapus blok #if...#endif-nya: blok extern
# di file ini BERSARANG (#if KSU di luar, #if ARCH_WANT_STAT64 di
# dalam, cuma satu #endif di tengah) — regex penghapus blok yang
# dipakai sebelumnya salah potong dan menyisakan "#endif without
# #if" (run #31 gagal di fs/stat.c:390 karena ini). Hapus baris
# saja: struktur #if/#endif tetap seimbang, blok kosong tidak
# apa-apa buat preprocessor.
python3 - <<'PY'
from pathlib import Path

p = Path('fs/stat.c')
lines = p.read_text().splitlines(keepends=True)
kept = [l for l in lines
        if 'ksu_handle_newfstat_ret' not in l
        and 'ksu_handle_fstat64_ret' not in l]
removed = len(lines) - len(kept)
if removed == 0:
    print('fs/stat.c: tidak ada baris ret_hook, skip')
else:
    p.write_text(''.join(kept))
    print(f'fs/stat.c: {removed} baris ret_hook dihapus')
PY
if grep -q 'ksu_handle_newfstat_ret\|ksu_handle_fstat64_ret' fs/stat.c; then
  echo "ERROR: ret_hook newfstat/fstat64 masih ada di fs/stat.c" >&2
  exit 1
fi
echo "[+] ret_hook newfstat/fstat64 sudah dihapus dari fs/stat.c."

# ==========================================
# TAHAP 1d: path_umount (sudah ada di tree — backport cuma fallback)
# ==========================================
echo "[+] Cek path_umount di fs/namespace.c..."
cd "$KERNEL_ROOT"
if grep -q 'int path_umount' fs/namespace.c; then
  echo "[+] path_umount sudah ada di tree, tidak perlu backport."
else
  echo "[!] path_umount tidak ada — pasang backport dari kernelsu.org."
  python3 - <<'PY'
from pathlib import Path
path = Path('fs/namespace.c')
text = path.read_text()
anchor = "/*\n * Now umount can handle mount points as well as block devices."
if anchor not in text:
    raise SystemExit('Anchor untuk path_umount tidak ditemukan di fs/namespace.c — patch manual, tree ini beda layout')
patch = '''static int can_umount(const struct path *path, int flags)
{
\tstruct mount *mnt = real_mount(path->mnt);
+
\tif (flags & ~(MNT_FORCE | MNT_DETACH | MNT_EXPIRE | UMOUNT_NOFOLLOW))
\t\treturn -EINVAL;
+
\tif (!may_mount())
\t\treturn -EPERM;
+
\tif (path->dentry != path->mnt->mnt_root)
\t\treturn -EINVAL;
+
\tif (!check_mnt(mnt))
\t\treturn -EINVAL;
+
\tif (mnt->mnt.mnt_flags & MNT_LOCKED)
\t\treturn -EINVAL;
+
\tif (flags & MNT_FORCE && !capable(CAP_SYS_ADMIN))
\t\treturn -EPERM;
+
\treturn 0;
+}
+
+int path_umount(struct path *path, int flags)
+{
\tstruct mount *mnt = real_mount(path->mnt);
\tint ret;
+
\tret = can_umount(path, flags);
\tif (!ret)
\t\tret = do_umount(mnt, flags);
+
\t/* we mustn't call path_put() as that would clear mnt_expiry_mark */
\tdput(path->dentry);
\tmntput_no_expire(mnt);
\treturn ret;
+}
+
'''
patch = '\n'.join(line[1:] if line.startswith('+') else line for line in patch.splitlines()) + '\n'
path.write_text(text.replace(anchor, patch + anchor, 1))
print('path_umount backport dimasukkan ke fs/namespace.c')
PY
  grep -q 'int path_umount' fs/namespace.c
  grep -q 'static int can_umount' fs/namespace.c
  echo "[+] path_umount backport OK"
fi

# ==========================================
# TAHAP 1e: Hook vfs_read + fstat (init.rc injection)
# ==========================================
# TEMUAN 2026-11-29 (dari baca source Nova builtin commit 4bec532):
# - Nova menyediakan handler ksu_handle_vfs_read /
#   ksu_handle_vfs_fstat di kernel/runtime/ksud.c, tapi TIDAK ADA
#   yang memanggilnya di source Nova — handler itu cuma dipanggil
#   dari hook manual di kernel tree (fs/read_write.c, fs/stat.c).
# - Tree kernel_workspace ini TIDAK PUNYA hook itu (dicek langsung
#   di fs/read_write.c: tidak ada satupun baris "ksu").
# - Tanpa hook ini, kernel tidak pernah menyisipkan perintah KSU ke
#   init.rc, jadi init tidak pernah menjalankan "/data/adb/ksud
#   post-fs-data" -> ksud userspace tidak pernah jalan -> modul
#   tidak pernah di-mount (ZygiskNext "not installed", Zygisk
#   bawaan "reboot required" terus). Sementara su JALAN karena hook
#   execve (yang ada di tree) tidak butuh rc injection. Ini
#   menjelaskan SEMUA gejala di HP run #32: manager Working,
#   superuser OK, modul mati, tanpa error di dmesg.
# Pasang 2 hook:
#  (1) ksu_handle_vfs_read di vfs_read() fs/read_write.c — saat
#      init membaca init.rc, kernel menukar file_operations-nya
#      dengan proxy yang menambahkan perintah KSU ke isi file.
#  (2) ksu_handle_vfs_fstat di newfstat/fstat64/compat-newfstat
#      fs/stat.c — menaikkan st_size init.rc sebesar panjang
#      perintah KSU, supaya init membaca file sampai habis (init
#      membaca sebesar st_size).
echo "[+] Pasang hook vfs_read + fstat (init.rc injection)..."
cd "$KERNEL_ROOT"
python3 - <<'PY'
from pathlib import Path

# --- (1) vfs_read hook di fs/read_write.c ---
p = Path('fs/read_write.c')
text = p.read_text()
anchor = """ssize_t vfs_read(struct file *file, char __user *buf, size_t count, loff_t *pos)
{
\tssize_t ret;
"""
hook = anchor + """#ifdef CONFIG_KSU
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeclaration-after-statement"
\textern int ksu_handle_vfs_read(struct file **, char __user **, size_t *, loff_t **);
\tksu_handle_vfs_read(&file, &buf, &count, &pos);
#pragma GCC diagnostic pop
#endif
"""
if 'ksu_handle_vfs_read' in text:
    print('fs/read_write.c: hook vfs_read sudah ada, skip')
elif anchor not in text:
    raise SystemExit('Anchor vfs_read tidak ditemukan di fs/read_write.c — patch manual, tree ini beda layout')
else:
    p.write_text(text.replace(anchor, hook, 1))
    print('fs/read_write.c: hook vfs_read dipasang')

# --- (2) fstat hook di fs/stat.c (newfstat, fstat64, compat newfstat) ---
p = Path('fs/stat.c')
text = p.read_text()
hook_fstat = """#ifdef CONFIG_KSU
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeclaration-after-statement"
\textern void ksu_handle_vfs_fstat(int, loff_t *);
\tksu_handle_vfs_fstat(fd, &stat.size);
#pragma GCC diagnostic pop
#endif
"""
targets = [
    'SYSCALL_DEFINE2(newfstat, unsigned int, fd, struct stat __user *, statbuf)',
    'SYSCALL_DEFINE2(fstat64, unsigned long, fd, struct stat64 __user *, statbuf)',
    'COMPAT_SYSCALL_DEFINE2(newfstat, unsigned int, fd,',
]
for target in targets:
    idx = text.find(target)
    if idx < 0:
        raise SystemExit(f'Fungsi {target[:40]}... tidak ditemukan di fs/stat.c — patch manual')
    needle = '\tint error = vfs_fstat(fd, &stat);'
    j = text.find(needle, idx)
    if j < 0:
        raise SystemExit(f'Anchor vfs_fstat tidak ditemukan setelah {target[:40]}... — patch manual')
    insert_at = j + len(needle)
    if 'ksu_handle_vfs_fstat(fd, &stat.size);' in text[idx:insert_at + 800]:
        print(f'fs/stat.c: hook fstat sudah ada setelah {target[:30]}..., skip')
        continue
    text = text[:insert_at] + '\n' + hook_fstat + text[insert_at:]
    print(f'fs/stat.c: hook fstat dipasang ({target[:30]}...)')
p.write_text(text)
PY
grep -q 'ksu_handle_vfs_read' fs/read_write.c || { echo "ERROR: hook vfs_read tidak terpasang" >&2; exit 1; }
grep -q 'ksu_handle_vfs_fstat' fs/stat.c || { echo "ERROR: hook fstat tidak terpasang" >&2; exit 1; }
echo "[+] Hook vfs_read + fstat OK"

# ==========================================
# TAHAP 2: Extract Kernel Component
# ==========================================
echo "[+] Mengekstrak komponen sound/soc/sprd..."
mkdir -p $KERNEL_ROOT/output
if [ -d "$KERNEL_ROOT/sound/soc/sprd" ]; then
  cp -r $KERNEL_ROOT/sound/soc/sprd $KERNEL_ROOT/output/
  cd $KERNEL_ROOT/output
  zip -r sprd.zip sprd
  cd $KERNEL_ROOT
else
  echo "[!] Direktori sound/soc/sprd tidak ditemukan, melewati tahap ini."
fi

# ==========================================
# TAHAP 3: Setup Toolchains dari Skrip
# ==========================================
mkdir -p $TOOLCHAIN_DIR/gcc-14.3 $TOOLCHAIN_DIR/clang-r383902b

if [ ! -f "$TOOLCHAIN_DIR/clang-r383902b/bin/clang" ]; then
  echo "[+] Downloading Clang ke toolchain directory..."
  wget -q https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/0e9e7035bf8ad42437c6156e5950eab13655b26c/clang-r383902b.tar.gz -O /tmp/clang.tar.gz
  tar -xf /tmp/clang.tar.gz -C $TOOLCHAIN_DIR/clang-r383902b && rm /tmp/clang.tar.gz
else
  echo "[=] Clang sudah terunduh, melewatinya."
fi

if [ ! -f "$TOOLCHAIN_DIR/gcc-14.3/bin/aarch64-none-linux-gnu-gcc" ]; then
  echo "[+] Downloading GCC 14.3 ke toolchain directory..."
  wget -q https://developer.arm.com/-/media/Files/downloads/gnu/14.3.rel1/binrel/arm-gnu-toolchain-14.3.rel1-x86_64-aarch64-none-linux-gnu.tar.xz -O /tmp/gcc.tar.xz
  tar -xf /tmp/gcc.tar.xz -C $TOOLCHAIN_DIR/gcc-14.3 --strip-components=1 && rm /tmp/gcc.tar.xz
else
  echo "[=] GCC 14.3 sudah terunduh, melewatinya."
fi

# Mengatur PATH secara presisi ke bin toolchain baru
export PATH="$TOOLCHAIN_DIR/clang-r383902b/bin:$TOOLCHAIN_DIR/gcc-14.3/bin:$PATH"
export CROSS_COMPILE="$TOOLCHAIN_DIR/gcc-14.3/bin/aarch64-none-linux-gnu-"
export CROSS_COMPILE_ARM32="$TOOLCHAIN_DIR/gcc-14.3/bin/arm-none-linux-gnueabihf-"

# ==========================================
# TAHAP 4: Konfigurasi & Build Kernel (SukiSU Nova)
# ==========================================
cd "$KERNEL_ROOT"
CFG="$KERNEL_ROOT/out/.config"

echo "[+] Melakukan konfigurasi kernel dengan $DEFCONFIG..."
make -C $KERNEL_ROOT O=$KERNEL_ROOT/out ARCH=$ARCH CC=$CC LD=ld.lld $DEFCONFIG

# ---- SukiSU Nova: core + KALLSYMS wajib non-GKI.
# JANGAN enable KSU_MANUAL_HOOK / KSU_TRACEPOINT_HOOK — sudah
# tidak ada di SukiSU Nova. Hook-nya sudah nempel di tree (TAHAP 1c).
# KPM dimatikan (butuh kernel 64-bit + KernelPatch, bukan target ini).
# SUSFS DIMATIKAN: Nova v3.0.0 butuh fungsi SUSFS yang baru ada di
# versi > v1.5.5, sedangkan 4.14 cuma ada v1.5.5.
echo "[+] Mengaktifkan SukiSU Nova (SUSFS mati — Nova butuh SUSFS > v1.5.5)..."
scripts/config --file "$CFG" \
    -e KSU \
    -e KALLSYMS \
    -e KALLSYMS_ALL \
    -d KPM \
    -d KSU_SUSFS

# ---- Nama kernel ----
scripts/config --file "$CFG" --set-str LOCALVERSION "-Nova-@masalek" -d LOCALVERSION_AUTO
echo "[+] LOCALVERSION: -Nova-@masalek"

make -C $KERNEL_ROOT O=$KERNEL_ROOT/out ARCH=$ARCH CC=$CC LD=ld.lld olddefconfig

echo "[+] Config KSU aktif:"
grep -i "CONFIG_KSU" "$CFG" || echo "[!] CONFIG_KSU tidak ada di .config"

# Fail fast kalau config inti hilang setelah olddefconfig.
grep -qx 'CONFIG_KSU=y' "$CFG" || { echo 'CONFIG_KSU=y hilang setelah olddefconfig' >&2; exit 1; }
grep -qx 'CONFIG_KALLSYMS=y' "$CFG" || { echo 'CONFIG_KALLSYMS=y hilang' >&2; exit 1; }
grep -qx 'CONFIG_KALLSYMS_ALL=y' "$CFG" || { echo 'CONFIG_KALLSYMS_ALL=y hilang' >&2; exit 1; }
if grep -qx 'CONFIG_KSU_SUSFS=y' "$CFG"; then
  echo 'CONFIG_KSU_SUSFS=y aktif — ini salah di build Nova ini, SUSFS harus mati' >&2
  exit 1
fi

echo "[+] Memulai kompilasi Kernel Image..."
export KBUILD_BUILD_USER="masalek"
export KBUILD_BUILD_HOST="A03Core"
export KBUILD_BUILD_TIMESTAMP="$(date '+%a %b %d %T WIB %Y')"

# Tambahan Flags Optimasi CPU (Cortex-A55) & Linker
export KCFLAGS="-march=armv8.2-a+crypto -mtune=cortex-a55 -fno-semantic-interposition"
export KBUILD_LDFLAGS="--gc-sections --icf=all"

# Ignore yaml
sed -i '/yamltree.o/d' scripts/dtc/Makefile
sed -i '/dt_to_yaml/d' scripts/dtc/dtc.c

# Eksekusi Build Image
make -C $KERNEL_ROOT O=$KERNEL_ROOT/out -j$(nproc) ARCH=$ARCH \
    CC=$CC \
    CROSS_COMPILE=$CROSS_COMPILE \
    CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 \
    CLANG_TRIPLE=$CLANG_TRIPLE \
    LD=ld.lld \
    AR=llvm-ar \
    NM=llvm-nm \
    KCFLAGS="$KCFLAGS" \
    KBUILD_LDFLAGS="$KBUILD_LDFLAGS" \
    Image

# ==========================================
# BUILD KERNEL MODULES
# ==========================================
echo "[+] Memulai kompilasi kernel modules (.ko)..."

make -C $KERNEL_ROOT O=$KERNEL_ROOT/out -j$(nproc) ARCH=$ARCH \
    CC=$CC \
    CROSS_COMPILE=$CROSS_COMPILE \
    CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 \
    CLANG_TRIPLE=$CLANG_TRIPLE \
    LD=ld.lld \
    AR=llvm-ar \
    NM=llvm-nm \
    KCFLAGS="$KCFLAGS" \
    KBUILD_LDFLAGS="$KBUILD_LDFLAGS" \
    modules

echo "[+] Jumlah .ko yang dihasilkan:"
find "$KERNEL_ROOT/out" -type f -name "*.ko" | wc -l

# ==========================================
# ARTIFACTS: Pengumpulan Hasil Jadi
# ==========================================
echo "[+] Mengumpulkan hasil eksport..."
mkdir -p "$GITHUB_WORKSPACE/output_artifacts"

OUT="$KERNEL_ROOT/out"
ART="$GITHUB_WORKSPACE/output_artifacts"

# Kernel utama
if [ -f "$OUT/arch/arm64/boot/Image" ]; then
    cp "$OUT/arch/arm64/boot/Image" "$ART/"
    echo "[+] Image"
fi

# Kernel config
if [ -f "$OUT/.config" ]; then
    cp "$OUT/.config" "$ART/kernel.config"
    echo "[+] .config"
fi

# System.map
if [ -f "$OUT/System.map" ]; then
    cp "$OUT/System.map" "$ART/"
    echo "[+] System.map"
fi

# Module symbol table
if [ -f "$OUT/Module.symvers" ]; then
    cp "$OUT/Module.symvers" "$ART/"
    echo "[+] Module.symvers"
fi

MODULE_DIR="$ART/modules"
mkdir -p "$MODULE_DIR"

find "$OUT" -type f -name "*.ko" | while read -r ko; do
    rel="${ko#$OUT/}"
    mkdir -p "$MODULE_DIR/$(dirname "$rel")"
    cp -v "$ko" "$MODULE_DIR/$rel"
done

echo ""
echo "[+] Daftar module:"
find "$MODULE_DIR" -type f -name "*.ko" -exec du -h {} \;

echo ""
echo "[+] Daftar artifact:"
find "$ART" -type f -exec du -h {} \;
