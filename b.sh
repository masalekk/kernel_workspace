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
#   - SMOOTH PACK (2026-11-30, base run #33 tanpa SUSFS):
#     BBR/FQ + KSM (TAHAP 4), WireGuard out-of-tree (TAHAP 5,
#     wireguard-linux-compat v1.0.20220627). SUSFS tetap mati
#     (alasan di atas; run #36/#38 bootloop). Jebakan 4.14 +
#     cara verifikasi ada di komentar TAHAP 4/5.
#     2026-12-01 (Masale): BFQ DIHAPUS, zstd DIHAPUS — zram pakai
#     LZ4 saja (CRYPTO_LZ4 sudah =y di defconfig baseline).
#   - TAHAP 1f (2026-12-01, run #42): governor schedXsn
#     cherry-pick dari upstream Xsanzz + K-Lapse auto-schedule
#     (DEFAULT_ENABLE 0 -> 1, time-based 17:30-07:30). BUKAN
#     rebase — WALT + K-Lapse sudah ada di tree ini (walt.c /
#     klapse.c identik dengan upstream; SCHED_WALT=y + KLAPSE=y
#     sudah nyala di run #33/#41).
#   - TAHAP 4a (fix run #39, 2026-11-30): tcp_bbr.c tree ini
#     kehilangan definisi bbr_min_tso_segs() (campuran BBR lama +
#     baru) — BBR tidak pernah di-compile sebelum smooth pack,
#     jadi baru ketahuan saat TCP_CONG_BBR=y. b.sh menyisipkan
#     definisi mainline 4.14 sebelum kompilasi.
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
# TAHAP 1f: Governor schedXsn + K-Lapse auto-schedule (cherry-pick
# dari upstream Xsanzz-13/kernel_workspace, 2026-12-01, run #42)
#   Masale: "gas aj yang stabil" — JANGAN rebase (b.sh upstream
#   pakai tiann KernelSU v3.2.4, bukan Nova; rebase akan buang
#   WireGuard + smooth pack + hook Nova). WALT + K-Lapse SUDAH
#   ada di tree ini (walt.c / klapse.c identik dengan upstream,
#   CONFIG_SCHED_WALT=y + CONFIG_KLAPSE=y sudah nyala di run
#   #33/#41). Yang beneran belum ada cuma governor schedXsn:
#   - kernel/sched/cpufreq_schedXsn.c (1151 baris, turunan
#     schedutil, tuning frekuensi oleh @Xsannn). Pakai
#     cpu_util_freq() / boosted_cpu_util() yang SUDAH ada di
#     tree ini (fair.c:6055, schedutil.c:25-26); core.c /
#     fair.c / sched.h / cpufreq_schedutil.c identik dengan
#     upstream, jadi tidak butuh port scheduler core.
#   - entri Kconfig di drivers/cpufreq/Kconfig + 2 baris di
#     kernel/sched/Makefile + CONFIG_CPU_FREQ_GOV_SCHEDXSN=y
#     di TAHAP 4. Default governor TETAP schedutil (upstream
#     juga begitu: # CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDXSN is
#     not set). schedXsn tinggal dipilih saat runtime.
#   K-Lapse auto-schedule ("layar kuning" otomatis):
#   - DEFAULT_ENABLE 0 -> 1 di include/linux/klapse.h (0=off,
#     1=time-based, 2=brightness-based). Mode 1 aktif otomatis
#     17:30-07:30 (start_minute=1050, stop_minute=450 di
#     klapse.c). Bisa diubah runtime via
#     /sys/module/klapse/parameters/enabled_mode.
# ==========================================
echo "[+] Port governor schedXsn + K-Lapse auto-schedule (upstream Xsanzz)..."
cd "$KERNEL_ROOT"

SCHEDXSN_URL="https://raw.githubusercontent.com/Xsanzz-13/kernel_workspace/main/kernel/sched/cpufreq_schedXsn.c"
SCHEDXSN_SHA="12eba2f88f207e2ce5898dca4b3e970a61d112d5d1c29ddaff2614ee33e868ac"
curl -fsSL "$SCHEDXSN_URL" -o kernel/sched/cpufreq_schedXsn.c
echo "$SCHEDXSN_SHA  kernel/sched/cpufreq_schedXsn.c" | sha256sum -c - || { echo "ERROR: sha256 cpufreq_schedXsn.c tidak cocok — upstream berubah?" >&2; exit 1; }
echo "[+] cpufreq_schedXsn.c diunduh + sha256 cocok"

python3 - <<'PY'
from pathlib import Path

# 1) Kconfig: entri governor schedXsn (teks persis upstream)
kcfg = Path('drivers/cpufreq/Kconfig')
text = kcfg.read_text()
entry = """config CPU_FREQ_GOV_SCHEDXSN
        bool "'schedXsn' cpufreq policy governor"
        depends on CPU_FREQ && SMP
        select CPU_FREQ_GOV_ATTR_SET
        select IRQ_WORK
        help
          This governor is based on schedutil with frequency selection tuning.
          If in doubt, say N.

"""
if 'config CPU_FREQ_GOV_SCHEDXSN' in text:
    print('drivers/cpufreq/Kconfig: entri SCHEDXSN sudah ada, skip')
else:
    anchor = 'comment "CPU frequency scaling drivers"'
    if anchor not in text:
        raise SystemExit('ERROR: anchor Kconfig tidak ditemukan: ' + anchor)
    text = text.replace(anchor, entry + anchor, 1)
    kcfg.write_text(text)
    print('drivers/cpufreq/Kconfig: entri SCHEDXSN ditambahkan')

# 2) Makefile: obj + GCOV untuk schedXsn (teks persis upstream)
mk = Path('kernel/sched/Makefile')
text = mk.read_text()
lines = ("obj-$(CONFIG_CPU_FREQ_GOV_SCHEDXSN) += cpufreq_schedXsn.o\n"
         "GCOV_PROFILE_cpufreq_schedXsn.o :=$(CONFIG_SPRD_SCHED_GCOV)\n")
if 'cpufreq_schedXsn.o' in text:
    print('kernel/sched/Makefile: baris schedXsn sudah ada, skip')
else:
    anchor = ("obj-$(CONFIG_CPU_FREQ_GOV_SCHEDUTIL) += cpufreq_schedutil.o\n"
              "GCOV_PROFILE_cpufreq_schedutil.o :=$(CONFIG_SPRD_SCHED_GCOV)\n")
    if anchor not in text:
        raise SystemExit('ERROR: anchor Makefile tidak ditemukan (baris schedutil)')
    text = text.replace(anchor, anchor + lines, 1)
    mk.write_text(text)
    print('kernel/sched/Makefile: baris schedXsn ditambahkan')

# 3) K-Lapse: DEFAULT_ENABLE 0 -> 1 (time-based auto-schedule 17:30-07:30)
h = Path('include/linux/klapse.h')
text = h.read_text()
if '#define DEFAULT_ENABLE 1' in text:
    print('include/linux/klapse.h: DEFAULT_ENABLE sudah 1, skip')
else:
    anchor = '#define DEFAULT_ENABLE 0'
    if anchor not in text:
        raise SystemExit('ERROR: anchor klapse.h tidak ditemukan: ' + anchor)
    text = text.replace(anchor, '#define DEFAULT_ENABLE 1', 1)
    h.write_text(text)
    print('include/linux/klapse.h: DEFAULT_ENABLE 0 -> 1 (time-based)')
PY

grep -q 'config CPU_FREQ_GOV_SCHEDXSN' drivers/cpufreq/Kconfig || { echo "ERROR: entri SCHEDXSN tidak ada di Kconfig" >&2; exit 1; }
grep -q 'cpufreq_schedXsn.o' kernel/sched/Makefile || { echo "ERROR: baris schedXsn tidak ada di Makefile" >&2; exit 1; }
grep -q '#define DEFAULT_ENABLE 1' include/linux/klapse.h || { echo "ERROR: DEFAULT_ENABLE bukan 1" >&2; exit 1; }
echo "[+] Governor schedXsn + K-Lapse auto-schedule OK"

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

# ---- Smooth pack (2026-11-30, base run #33 tanpa SUSFS) ----
#   - 2026-12-01 (Masale): BFQ DIHAPUS, zstd DIHAPUS. Zram pakai
#     LZ4 saja (CRYPTO_LZ4 sudah =y di defconfig baseline; default
#     comp zram 4.14 adalah lzo — pilih lz4 saat runtime via
#     /sys/block/zram0/comp_algorithm sebelum mkswap/swapon).
#     I/O scheduler kembali ke default baseline ("noop").
#   - TCP_CONG_BBR + DEFAULT_BBR + NET_SCH_FQ: BBR sebagai default
#     congestion control + FQ untuk pacing BBR. DEFAULT_BBR adalah
#     choice yang benar — DEFAULT_TCP_CONG adalah string TURUNAN
#     (default "bbr" if DEFAULT_BBR), jadi JANGAN di-set langsung
#     dengan --set-str (olddefconfig akan menghitung ulang dari
#     choice, dan nilainya sudah diverifikasi di bawah).
#   - KSM=y: Kernel Samepage Merging, hemat RAM. Perlu diaktifkan
#     juga saat runtime via /sys/kernel/mm/ksm/run (default mati).
echo "[+] Mengaktifkan smooth pack (BBR/FQ, KSM)..."
scripts/config --file "$CFG" \
    -e TCP_CONG_BBR \
    -e DEFAULT_BBR \
    -e NET_SCH_FQ \
    -e KSM

# ---- Governor schedXsn (cherry-pick upstream Xsanzz, 2026-12-01) ----
#   File + Kconfig + Makefile dipasang di TAHAP 1f. Governor-nya
#   tersedia; default TETAP schedutil (upstream juga begitu).
#   Pilih schedXsn saat runtime kalau mau coba.
#   HZ tetap 250 (tidak diubah ke 300 — base run #33 yang terbukti).
echo "[+] Mengaktifkan governor schedXsn..."
scripts/config --file "$CFG" \
    -e CPU_FREQ_GOV_SCHEDXSN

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

# Fail fast smooth pack (2026-11-30): semua symbol di bawah HARUS
# jadi =y / ke-set setelah olddefconfig, kalau tidak build gagal
# di sini (bukan diam-diam jadi kernel tanpa fitur).
grep -qx 'CONFIG_TCP_CONG_BBR=y' "$CFG" || { echo 'CONFIG_TCP_CONG_BBR=y hilang' >&2; exit 1; }
grep -qx 'CONFIG_DEFAULT_BBR=y' "$CFG" || { echo 'CONFIG_DEFAULT_BBR=y hilang' >&2; exit 1; }
grep -qx 'CONFIG_DEFAULT_TCP_CONG="bbr"' "$CFG" || { echo 'CONFIG_DEFAULT_TCP_CONG bukan "bbr"' >&2; exit 1; }
grep -qx 'CONFIG_NET_SCH_FQ=y' "$CFG" || { echo 'CONFIG_NET_SCH_FQ=y hilang' >&2; exit 1; }
grep -qx 'CONFIG_KSM=y' "$CFG" || { echo 'CONFIG_KSM=y hilang' >&2; exit 1; }
# Governor schedXsn (TAHAP 1f, 2026-12-01) + zram LZ4 harus ada.
grep -qx 'CONFIG_CPU_FREQ_GOV_SCHEDXSN=y' "$CFG" || { echo 'CONFIG_CPU_FREQ_GOV_SCHEDXSN=y hilang' >&2; exit 1; }
grep -qx 'CONFIG_CRYPTO_LZ4=y' "$CFG" || { echo 'CONFIG_CRYPTO_LZ4=y hilang — zram tidak bisa pakai lz4' >&2; exit 1; }
# Guard jebakan 4.14: DEFAULT_IOSCHED TIDAK BOLEH "bfq" (choice
# hanya deadline/cfq/noop) — kalau ada yang mengembalikannya,
# gagal di sini supaya tidak diam-diam jadi noop lagi.
if grep -qx 'CONFIG_DEFAULT_IOSCHED="bfq"' "$CFG"; then
  echo 'CONFIG_DEFAULT_IOSCHED="bfq" tidak valid di 4.14 — choice hanya deadline/cfq/noop' >&2
  exit 1
fi
echo "[+] Smooth pack config OK (BBR, FQ, KSM) + schedXsn + zram lz4"

# ---- TAHAP 4a: Fix BBR — bbr_min_tso_segs() hilang di tcp_bbr.c ----
#   Run #39 GAGAL compile net/ipv4/tcp_bbr.o:
#     tcp_bbr.c:274: error: implicit declaration of function
#     'bbr_min_tso_segs' [-Werror,-Wimplicit-function-declaration]
#   Penyebab: bbr_tso_segs_goal() memanggil bbr_min_tso_segs(sk),
#   tapi fungsi itu TIDAK ADA di file ini. Tree vendor ini campuran
#   dua versi BBR: gaya lama (bbr_tso_segs_goal pakai
#   bbr_min_tso_segs) + gaya baru (bbr_set_tso_segs_goal pakai
#   bbr_min_tso_rate — yang ADA di line 131). BBR sebelumnya tidak
#   pernah di-compile (TCP_CONG_BBR mati), jadi bug ini baru
#   ketahuan saat smooth pack mengaktifkan BBR di run #39.
#   Definisi di bawah diambil dari mainline 4.14: 1 segmen kalau
#   pacing rate < bbr_min_tso_rate/8, 2 segmen kalau di atasnya —
#   logika yang sama dengan yang sudah di-inline di
#   bbr_set_tso_segs_goal(). Dicek: bbr_min_tso_segs adalah
#   SATU-SATUNYA fungsi bbr_* yang dipakai tapi tidak didefinisikan
#   di file ini.
echo "[+] Fix BBR: tambah bbr_min_tso_segs() yang hilang di tcp_bbr.c..."
cd "$KERNEL_ROOT"
python3 - <<'PY'
from pathlib import Path
p = Path('net/ipv4/tcp_bbr.c')
text = p.read_text()
if 'static u32 bbr_min_tso_segs(struct sock *sk)' in text:
    print('net/ipv4/tcp_bbr.c: bbr_min_tso_segs sudah ada, skip')
else:
    anchor = 'static u32 bbr_tso_segs_goal(struct sock *sk)'
    if anchor not in text:
        raise SystemExit('Anchor bbr_tso_segs_goal tidak ditemukan di net/ipv4/tcp_bbr.c — patch manual, tree ini beda layout')
    fix = ('/* bbr_min_tso_segs() hilang di tree ini (campuran BBR lama +\n'
           ' * baru); definisi dari mainline 4.14 — lihat TAHAP 4a di b.sh. */\n'
           'static u32 bbr_min_tso_segs(struct sock *sk)\n'
           '{\n'
           '\treturn sk->sk_pacing_rate < (bbr_min_tso_rate >> 3) ? 1 : 2;\n'
           '}\n\n')
    p.write_text(text.replace(anchor, fix + anchor, 1))
    print('net/ipv4/tcp_bbr.c: bbr_min_tso_segs ditambahkan')
PY
grep -q 'static u32 bbr_min_tso_segs(struct sock \*sk)' net/ipv4/tcp_bbr.c || { echo "ERROR: bbr_min_tso_segs tidak terpasang di tcp_bbr.c" >&2; exit 1; }
echo "[+] Fix BBR tcp_bbr.c OK"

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
# TAHAP 5: WireGuard (out-of-tree, wireguard-linux-compat)
# ==========================================
# WireGuard belum ada di kernel 4.14 (masuk mainline di 5.6).
# Dipakai wireguard-linux-compat v1.0.20220627 (tag terakhir seri
# 1.0.x; README: "WireGuard for Linux 3.10 - 5.5", out-of-tree
# module). Dibangun sebagai module terhadap tree ini yang SUDAH
# ter-build (butuh .config + Module.symvers hasil TAHAP 4).
# Build-nya via kbuild external module (make -C <tree> O=<out>
# M=<wg>/src modules) — src/Kbuild yang dipakai, dan karena
# KBUILD_EXTMOD ter-set, obj-m aktif TANPA perlu CONFIG_WIREGUARD
# di .config. Compat layer (src/compat/Kbuild.include) mendeteksi
# fitur kernel dari header tree ini dan memakai shim yang kurang
# di 4.14 (ptr_ring, simd, dll. — dicek di wireguard-notes.md).
# Dependensi kernel dari src/Kconfig (NET, INET, NET_UDP_TUNNEL,
# DST_CACHE, CRYPTO, KERNEL_MODE_NEON) semuanya sudah =y di
# defconfig a3core — diverifikasi di bawah, gagal kalau ada yang
# mati (supaya wireguard.ko tidak gagal link karena simbol hilang).
# CATATAN: langkah ini meng-clone + meng-compile kode dari repo
# wireguard-linux-compat di runner. Saat persiapan, repo itu hanya
# dibaca (struktur src/, Kconfig, README terverifikasi cocok untuk
# 4.14); GitHub run adalah compile test-nya.
echo "[+] Build WireGuard (wireguard-linux-compat v1.0.20220627)..."
grep -qx 'CONFIG_NET=y' "$CFG" || { echo 'CONFIG_NET=y hilang — WireGuard butuh NET' >&2; exit 1; }
grep -qx 'CONFIG_INET=y' "$CFG" || { echo 'CONFIG_INET=y hilang — WireGuard butuh INET' >&2; exit 1; }
grep -qx 'CONFIG_NET_UDP_TUNNEL=y' "$CFG" || { echo 'CONFIG_NET_UDP_TUNNEL=y hilang — WireGuard butuh NET_UDP_TUNNEL' >&2; exit 1; }
grep -qx 'CONFIG_DST_CACHE=y' "$CFG" || { echo 'CONFIG_DST_CACHE=y hilang — WireGuard butuh DST_CACHE' >&2; exit 1; }

WG_DIR="$KERNEL_ROOT/wireguard-linux-compat"
git clone --depth=1 --branch v1.0.20220627 https://github.com/WireGuard/wireguard-linux-compat.git "$WG_DIR"
echo "[+] wireguard-linux-compat commit: $(git -C "$WG_DIR" rev-parse HEAD)"

make -C "$KERNEL_ROOT" O="$KERNEL_ROOT/out" -j$(nproc) ARCH=$ARCH \
    CC=$CC \
    CROSS_COMPILE=$CROSS_COMPILE \
    CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 \
    CLANG_TRIPLE=$CLANG_TRIPLE \
    LD=ld.lld \
    AR=llvm-ar \
    NM=llvm-nm \
    KCFLAGS="$KCFLAGS" \
    KBUILD_LDFLAGS="$KBUILD_LDFLAGS" \
    M="$WG_DIR/src" modules

WG_KO="$WG_DIR/src/wireguard.ko"
[ -f "$WG_KO" ] || { echo "ERROR: wireguard.ko tidak terbentuk di $WG_KO" >&2; exit 1; }
echo "[+] wireguard.ko: $(du -h "$WG_KO" | cut -f1)"
# Taruh di out/ supaya langkah ARTIFACTS di bawah ikut mengambilnya
# (find $OUT -name '*.ko' -> $ART/modules/, path relatif dipertahankan,
# jadi di artifact muncul sebagai modules/drivers/net/wireguard/wireguard.ko).
mkdir -p "$KERNEL_ROOT/out/drivers/net/wireguard"
cp "$WG_KO" "$KERNEL_ROOT/out/drivers/net/wireguard/wireguard.ko"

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
