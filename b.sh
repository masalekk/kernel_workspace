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
#   - SUSFS NYALA (v1.5.5, 2026-11-30, TAHAP 1a): susfs4ksu
#     kernel-4.14 diintegrasikan — patch 50_add_susfs + 7 hunk
#     yang diperbaiki manual (tree Samsung beda dari AOSP 4.14)
#     + fix bug patch upstream: fanotify_fdinfo jadi 3-arg
#     (run #34 gagal karena patch lupa mengubahnya, 2026-11-30)
#     + stub 9 fungsi Nova yang tidak ada di v1.5.5 + perbaikan
#     panggilan API v1.x (dispatch mengoper *arg, bukan arg).
#     Sub-fitur yang tidak ada di v1.5.5 dimatikan: ENABLE_LOG,
#     SUS_MAP, PRIORITY_UID_FILTER. Yang jalan: sus_path,
#     sus_mount, sus_kstat, spoof_uname, spoof_cmdline,
#     open_redirect, hide_symbols, sus_overlayfs (opsi baru
#     di Kconfig Nova).
#     + fix panic run #36 (2026-11-30): Nova mengganti signature
#     ksu_handle_stat/faccessat jadi struct filename ** saat
#     SUSFS=y, sedangkan tree ini memanggilnya dengan user-pointer
#     -> panic 0.575s di unpack initramfs (ksu_handle_stat+0x20).
#     fix-nova.py section 6 mengganti DUA fungsi itu di blok SUSFS
#     dengan versi user-pointer (disalin dari blok #else beserta
#     helper-nya) + menyamakan deklarasi di sucompat.h. Blok SUSFS
#     tetap dipakai (percobaan mematikan seluruh blok gagal di run
#     #37: API sulog + adb_root juga beralih dengan SUSFS).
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
# TAHAP 1a: Integrasi SUSFS 1.5.5 (susfs4ksu kernel-4.14)
# ==========================================
# SUSFS buat kernel 4.14 cuma ada v1.5.5, sedangkan Nova v3.0.0
# memanggil fungsi SUSFS yang baru ada di > v1.5.5. Supaya build
# dengan KSU_SUSFS=y bisa jalan, langkah ini:
#  (1) clone susfs4ksu branch kernel-4.14, copy file susfs ke tree,
#      apply patch 50_add_susfs_in_kernel-4.14.patch;
#  (2) perbaiki 7 hunk yang `patch` tolak karena tree Samsung beda
#      dari AOSP 4.14 (include tambahan Samsung, body fungsi beda,
#      path_umount nempel di akhir namespace.c);
#  (3) pasang stub + perbaiki panggilan API di kode Nova (dispatch.c,
#      sepolicy.c, Kconfig) — lihat komentar di tiap blok.
# Urutan penting: patch SUSFS dulu, baru TAHAP 1b/1c/1d/1e — patch
# menyentuh fs/stat.c dan fs/namespace.c yang juga disentuh hook.
# (Dites 2026-11-30 di clone lokal tree ini: patch 50_add_susfs
#  7 hunk gagal, semua diperbaiki manual; 1c+1e tetap jalan setelah
#  patch; semua simbol susfs_* ter-audit.)
echo "[+] Integrasi SUSFS 1.5.5 (susfs4ksu kernel-4.14)..."
cd "$KERNEL_ROOT"

rm -rf "$KERNEL_ROOT/susfs4ksu"
git clone --depth=1 --branch kernel-4.14 https://gitlab.com/simonpunk/susfs4ksu.git "$KERNEL_ROOT/susfs4ksu"
echo "[+] susfs4ksu commit: $(git -C "$KERNEL_ROOT/susfs4ksu" rev-parse HEAD)"
grep -q 'SUSFS_VERSION "v1.5.5"' "$KERNEL_ROOT/susfs4ksu/kernel_patches/include/linux/susfs.h" || {
  echo "ERROR: susfs4ksu kernel-4.14 bukan v1.5.5 — cek branch" >&2
  exit 1
}

cp "$KERNEL_ROOT/susfs4ksu/kernel_patches/fs/"* "$KERNEL_ROOT/fs/"
cp "$KERNEL_ROOT/susfs4ksu/kernel_patches/include/linux/"* "$KERNEL_ROOT/include/linux/"
echo "[+] File susfs disalin ke fs/ dan include/linux/."

# patch -p1 mengembalikan exit 1 kalau ada hunk yang gagal — itu
# diharapkan (7 hunk, sudah diketahui), jadi jangan biarkan set -e
# membunuh script di sini. Fix manual di bawah menangani hunk yang
# gagal; verifikasi setelahnya memastikan tidak ada .rej tersisa.
patch -p1 < "$KERNEL_ROOT/susfs4ksu/kernel_patches/50_add_susfs_in_kernel-4.14.patch" || true
python3 - <<'PY'
"""Manual fix for the 7 hunks of 50_add_susfs_in_kernel-4.14.patch that
`patch` rejected against the Samsung kernel_workspace tree.
Each fix mirrors the rejected hunk, adapted to Samsung's differing
context (extra includes, different function bodies).
Run from the kernel root. Fails loudly if an anchor is missing.
"""
import sys
from pathlib import Path


def patch(path, old, new, what):
    p = Path(path)
    text = p.read_text()
    if new.strip() in text:
        print(f'{path}: {what} sudah ada, skip')
        return
    if old not in text:
        raise SystemExit(f'{path}: anchor untuk {what} tidak ditemukan')
    p.write_text(text.replace(old, new, 1))
    print(f'{path}: {what} dipasang')


# --- 1. fs/namei.c hunk #1: include susfs_def.h ---
# AOSP: uaccess.h lalu langsung "internal.h". Samsung: ada
# <linux/avc_backtrace.h> di antaranya, jadi context patch gagal.
patch('fs/namei.c',
      '#include <linux/uaccess.h>\n#include <linux/avc_backtrace.h>\n',
      '#include <linux/uaccess.h>\n'
      '#if defined(CONFIG_KSU_SUSFS_SUS_PATH) || defined(CONFIG_KSU_SUSFS_OPEN_REDIRECT)\n'
      '#include <linux/susfs_def.h>\n'
      '#endif\n'
      '#include <linux/avc_backtrace.h>\n',
      'include susfs_def.h di namei.c')

# --- 2. fs/namespace.c hunk #1 (bagian include) ---
# AOSP: sched/task.h lalu langsung "pnode.h". Samsung: ada
# <linux/fslog.h> di antaranya.
patch('fs/namespace.c',
      '#include <linux/sched/task.h>\n#include <linux/fslog.h>\n',
      '#include <linux/sched/task.h>\n'
      '#if defined(CONFIG_KSU_SUSFS_SUS_MOUNT) || defined(CONFIG_KSU_SUSFS_TRY_UMOUNT)\n'
      '#include <linux/susfs_def.h>\n'
      '#endif\n'
      '#include <linux/fslog.h>\n',
      'include susfs_def.h di namespace.c')

# --- 3. fs/namespace.c hunk #1 (bagian deklarasi/IDA) ---
patch('fs/namespace.c',
      '#include "pnode.h"\n#include "internal.h"\n\n'
      '/* Maximum number of mounts in a mount namespace */\n',
      '#include "pnode.h"\n#include "internal.h"\n\n'
      '#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT\n'
      'extern bool susfs_is_current_ksu_domain(void);\n'
      'extern bool susfs_is_current_zygote_domain(void);\n'
      '\n'
      'static DEFINE_IDA(susfs_mnt_id_ida);\n'
      'static DEFINE_IDA(susfs_mnt_group_ida);\n'
      'static int susfs_mnt_id_start = DEFAULT_SUS_MNT_ID;\n'
      'static int susfs_mnt_group_start = DEFAULT_SUS_MNT_GROUP_ID;\n'
      '\n'
      '#define CL_ZYGOTE_COPY_MNT_NS BIT(24) /* used by copy_mnt_ns() */\n'
      '#define CL_COPY_MNT_NS BIT(25) /* used by copy_mnt_ns() */\n'
      '#endif\n'
      '\n'
      '#ifdef CONFIG_KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT\n'
      'extern void susfs_auto_add_sus_ksu_default_mount(const char __user *to_pathname);\n'
      'bool susfs_is_auto_add_sus_ksu_default_mount_enabled = true;\n'
      '#endif\n'
      '#ifdef CONFIG_KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT\n'
      'extern int susfs_auto_add_sus_bind_mount(const char *pathname, struct path *path_target);\n'
      'bool susfs_is_auto_add_sus_bind_mount_enabled = true;\n'
      '#endif\n'
      '#ifdef CONFIG_KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT\n'
      'extern void susfs_auto_add_try_umount_for_bind_mount(struct path *path);\n'
      'bool susfs_is_auto_add_try_umount_for_bind_mount_enabled = true;\n'
      '#endif\n'
      '\n'
      '/* Maximum number of mounts in a mount namespace */\n',
      'deklarasi susfs di namespace.c')

# --- 4. fs/namespace.c hunk #16: fungsi di akhir file ---
# AOSP: mntns_operations adalah akhir file. Samsung: ada path_umount
# (backport tree ini) + EXPORT_SYMBOL setelahnya. Tempel di akhir file.
p = Path('fs/namespace.c')
text = p.read_text()
tail_block = '''
#ifdef CONFIG_KSU_SUSFS_TRY_UMOUNT
extern void susfs_try_umount_all(uid_t uid);
void susfs_run_try_umount_for_current_mnt_ns(void) {
\tstruct mount *mnt;
\tstruct mnt_namespace *mnt_ns;

\tmnt_ns = current->nsproxy->mnt_ns;
\t// Lock the namespace
\tnamespace_lock();
\tlist_for_each_entry(mnt, &mnt_ns->list, mnt_list) {
\t\t// Change the sus mount to be private
\t\tif (mnt->mnt_id >= DEFAULT_SUS_MNT_ID) {
\t\t\tchange_mnt_propagation(mnt, MS_PRIVATE);
\t\t}
\t}
\t// Unlock the namespace
\tnamespace_unlock();
\tsusfs_try_umount_all(current_uid().val);
}
#endif
#ifdef CONFIG_KSU_SUSFS
bool susfs_is_mnt_devname_ksu(struct path *path) {
\tstruct mount *mnt;

\tif (path && path->mnt) {
\t\tmnt = real_mount(path->mnt);
\t\tif (mnt && mnt->mnt_devname && !strcmp(mnt->mnt_devname, "KSU")) {
\t\t\treturn true;
\t\t}
\t}
\treturn false;
}
#endif
'''
if 'susfs_is_mnt_devname_ksu' in text:
    print('fs/namespace.c: fungsi akhir sudah ada, skip')
else:
    if not text.endswith('EXPORT_SYMBOL(path_umount);\n'):
        raise SystemExit('fs/namespace.c: akhir file bukan EXPORT_SYMBOL(path_umount) — cek layout tree')
    p.write_text(text + tail_block)
    print('fs/namespace.c: fungsi akhir susfs dipasang')

# --- 5. fs/notify/fdinfo.c hunk #4: spoof inotify fdinfo ---
# Body Samsung beda dari AOSP (mask dihitung dulu, ignored_mask dari
# mark). Sisipkan blok spoof setelah `u32 mask = ...`, pakai format
# print Samsung (mask + mark->ignored_mask).
patch('fs/notify/fdinfo.c',
      '\t\tu32 mask = mark->mask & IN_ALL_EVENTS;\n'
      '\t\tseq_printf(m, "inotify wd:%x ino:%lx sdev:%x mask:%x ignored_mask:%x ",\n'
      '\t\t\t   inode_mark->wd, inode->i_ino, inode->i_sb->s_dev,\n'
      '\t\t\t   mask, mark->ignored_mask);\n',
      '\t\tu32 mask = mark->mask & IN_ALL_EVENTS;\n'
      '#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT\n'
      '\t\tif (likely(current->susfs_task_state & TASK_STRUCT_NON_ROOT_USER_APP_PROC) &&\n'
      '\t\t\t\tunlikely(inode->i_state & INODE_STATE_SUS_KSTAT)) {\n'
      '\t\t\tstruct path path;\n'
      '\t\t\tchar *pathname = kmalloc(PAGE_SIZE, GFP_KERNEL);\n'
      '\t\t\tchar *dpath;\n'
      '\t\t\tif (!pathname) {\n'
      '\t\t\t\tgoto out_seq_printf;\n'
      '\t\t\t}\n'
      '\t\t\tdpath = d_path(&file->f_path, pathname, PAGE_SIZE);\n'
      '\t\t\tif (!dpath) {\n'
      '\t\t\t\tgoto out_free_pathname;\n'
      '\t\t\t}\n'
      '\t\t\tif (kern_path(dpath, 0, &path)) {\n'
      '\t\t\t\tgoto out_free_pathname;\n'
      '\t\t\t}\n'
      '\t\t\tseq_printf(m, "inotify wd:%x ino:%lx sdev:%x mask:%x ignored_mask:%x ",\n'
      '\t\t\t   inode_mark->wd, path.dentry->d_inode->i_ino, path.dentry->d_inode->i_sb->s_dev,\n'
      '\t\t\t   mask, mark->ignored_mask);\n'
      '\t\t\tshow_mark_fhandle(m, path.dentry->d_inode);\n'
      '\t\t\tseq_putc(m, \'\\n\');\n'
      '\t\t\tiput(inode);\n'
      '\t\t\tpath_put(&path);\n'
      '\t\t\tkfree(pathname);\n'
      '\t\t\treturn;\n'
      'out_free_pathname:\n'
      '\t\t\tkfree(pathname);\n'
      '\t\t}\n'
      'out_seq_printf:\n'
      '#endif\n'
      '\t\tseq_printf(m, "inotify wd:%x ino:%lx sdev:%x mask:%x ignored_mask:%x ",\n'
      '\t\t\t   inode_mark->wd, inode->i_ino, inode->i_sb->s_dev,\n'
      '\t\t\t   mask, mark->ignored_mask);\n',
      'spoof inotify fdinfo')

# --- 5b. fs/notify/fdinfo.c: fanotify_fdinfo 3-arg (bug patch upstream) ---
# Patch SUSFS mengubah show_fdinfo jadi callback 3-arg (m, mark, file)
# kalau SUS_MOUNT nyala, dan inotify_fdinfo diubah jadi 3-arg — tapi
# fanotify_fdinfo TIDAK disentuh sama sekali oleh patch (tidak ada
# satupun kemunculan "fanotify_fdinfo" di 50_add_susfs...patch).
# Akibatnya build run #34 gagal: show_fdinfo(m, f, fanotify_fdinfo)
# mengoper fungsi 2-arg ke parameter 3-arg (-Werror). Perbaiki di sini,
# mirror gaya patch untuk inotify_fdinfo.
patch('fs/notify/fdinfo.c',
      'static void fanotify_fdinfo(struct seq_file *m, struct fsnotify_mark *mark)\n'
      '{\n'
      '\tunsigned int mflags = 0;\n'
      '\tstruct inode *inode;\n',
      '#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT\n'
      'static void fanotify_fdinfo(struct seq_file *m, struct fsnotify_mark *mark, struct file *file)\n'
      '#else\n'
      'static void fanotify_fdinfo(struct seq_file *m, struct fsnotify_mark *mark)\n'
      '#endif\n'
      '{\n'
      '\tunsigned int mflags = 0;\n'
      '\tstruct inode *inode;\n'
      '#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT\n'
      '\t(void)file;\n'
      '#endif\n',
      'fanotify_fdinfo 3-arg (fix bug patch SUSFS)')

# Verifikasi: fanotify_fdinfo harus 3-arg setelah fix di atas.
if 'static void fanotify_fdinfo(struct seq_file *m, struct fsnotify_mark *mark, struct file *file)' not in Path('fs/notify/fdinfo.c').read_text():
    raise SystemExit('fs/notify/fdinfo.c: fanotify_fdinfo 3-arg tidak terpasang')

# --- 6. fs/proc/cmdline.c hunk #1: spoof /proc/cmdline ---
# Samsung pakai seq_puts/seq_putc, bukan seq_printf("%s\\n").
patch('fs/proc/cmdline.c',
      'static int cmdline_proc_show(struct seq_file *m, void *v)\n'
      '{\n'
      '\tseq_puts(m, saved_command_line);\n',
      '#ifdef CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG\n'
      'extern int susfs_spoof_cmdline_or_bootconfig(struct seq_file *m);\n'
      '#endif\n'
      '\n'
      'static int cmdline_proc_show(struct seq_file *m, void *v)\n'
      '{\n'
      '#ifdef CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG\n'
      '\tif (!susfs_spoof_cmdline_or_bootconfig(m)) {\n'
      '\t\tseq_putc(m, \'\\n\');\n'
      '\t\treturn 0;\n'
      '\t}\n'
      '#endif\n'
      '\tseq_puts(m, saved_command_line);\n',
      'spoof cmdline')

# --- 7. fs/proc/task_mmu.c hunk #1: include susfs_def.h ---
# Samsung: mm_inline.h dobel + freezer.h/ctype.h tambahan, jadi
# context patch gagal. Sisipkan setelah ctype.h (include linux
# terakhir sebelum asm).
patch('fs/proc/task_mmu.c',
      '#include <linux/ctype.h>\n\n#include <asm/elf.h>\n',
      '#include <linux/ctype.h>\n'
      '#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT\n'
      '#include <linux/susfs_def.h>\n'
      '#endif\n'
      '\n'
      '#include <asm/elf.h>\n',
      'include susfs_def.h di task_mmu.c')

# --- 8. fs/readdir.c hunk #4: sus_path di compat_fillonedir ---
# compat_fillonedir Samsung beda total dari AOSP (tidak ada
# verify_dirent_name), tapi anchor `if (buf->result) return -EINVAL;`
# di awal fungsi sama. Sisipkan cek sus di sana.
p = Path('fs/readdir.c')
text = p.read_text()
fn = 'static int compat_fillonedir(struct dir_context *ctx, const char *name,'
idx = text.find(fn)
if idx < 0:
    raise SystemExit('fs/readdir.c: compat_fillonedir tidak ditemukan')
needle = '\tif (buf->result)\n\t\treturn -EINVAL;\n'
j = text.find(needle, idx)
if j < 0:
    raise SystemExit('fs/readdir.c: anchor buf->result tidak ditemukan di compat_fillonedir')
insert_at = j + len(needle)
block = ('#ifdef CONFIG_KSU_SUSFS_SUS_PATH\n'
         '\tif (likely(current->susfs_task_state & TASK_STRUCT_NON_ROOT_USER_APP_PROC) && susfs_sus_ino_for_filldir64(ino)) {\n'
         '\t\treturn 0;\n'
         '\t}\n'
         '#endif\n')
if 'susfs_sus_ino_for_filldir64(ino))' in text[idx:insert_at + 600]:
    print('fs/readdir.c: cek sus di compat_fillonedir sudah ada, skip')
else:
    text = text[:insert_at] + block + text[insert_at:]
    p.write_text(text)
    print('fs/readdir.c: cek sus di compat_fillonedir dipasang')

print('Semua fix reject selesai.')
PY
# `patch` meninggalkan file .rej untuk hunk yang gagal — harus tepat 6
# file (namei, namespace, fdinfo, cmdline, task_mmu, readdir); kalau
# jumlahnya beda, ada hunk gagal baru yang belum ada fix-nya.
REJ_COUNT=$(find . -name '*.rej' | wc -l)
if [ "$REJ_COUNT" != 6 ]; then
  echo "ERROR: jumlah .rej dari patch SUSFS = $REJ_COUNT (mau 6)" >&2
  find . -name '*.rej' >&2
  exit 1
fi
# Isi .rej sudah diperbaiki manual oleh python di atas — hapus file-nya.
# (Kalau ada fix yang gagal, python di atas sudah exit non-zero duluan.)
find . -name '*.rej' -delete
# Verifikasi marker patch harus ada.
grep -q '#include <linux/susfs_def.h>' fs/namei.c || { echo "ERROR: include susfs di namei.c hilang" >&2; exit 1; }
grep -q 'susfs_mnt_id_ida' fs/namespace.c || { echo "ERROR: deklarasi susfs di namespace.c hilang" >&2; exit 1; }
grep -q 'susfs_spoof_cmdline_or_bootconfig' fs/proc/cmdline.c || { echo "ERROR: spoof cmdline hilang" >&2; exit 1; }
[ "$(grep -c 'susfs_sus_ino_for_filldir64(ino)' fs/readdir.c)" = 4 ] || { echo "ERROR: cek sus di readdir.c tidak lengkap (mau 4)" >&2; exit 1; }
grep -q 'susfs_task_state' include/linux/sched.h || { echo "ERROR: susfs_task_state tidak ada di sched.h" >&2; exit 1; }
grep -q 'obj-$(CONFIG_KSU_SUSFS) += susfs.o' fs/Makefile || { echo "ERROR: susfs.o tidak ada di fs/Makefile" >&2; exit 1; }
grep -q 'static void fanotify_fdinfo(struct seq_file \*m, struct fsnotify_mark \*mark, struct file \*file)' fs/notify/fdinfo.c || { echo "ERROR: fanotify_fdinfo 3-arg tidak terpasang" >&2; exit 1; }
echo "[+] Patch SUSFS 1.5.5 OK (termasuk 7 hunk yang diperbaiki manual + fix fanotify_fdinfo 3-arg)."

# --- Perbaiki kode Nova untuk SUSFS 1.5.5 (stub + panggilan API) ---
cd "$KERNEL_ROOT/KernelSU"
python3 - <<'PY'
"""Nova-side SUSFS 1.5.5 compat fixes (test copy).
Applied by b.sh TAHAP 1a after cloning SukiSU Nova builtin.
Run from the KernelSU repo root (dir containing kernel/).
Fails loudly if an anchor is missing.
"""
from pathlib import Path


def patch(path, old, new, what, count=1):
    p = Path(path)
    text = p.read_text()
    if new.strip() in text:
        print(f'{path}: {what} sudah ada, skip')
        return
    if old not in text:
        raise SystemExit(f'{path}: anchor untuk {what} tidak ditemukan')
    p.write_text(text.replace(old, new, count) if count > 0
                 else text.replace(old, new))
    print(f'{path}: {what} dipasang')


# ============ 1. dispatch.c: stub block di awal file ============
# dispatch.c tidak punya #include sendiri (unity build via ksu_main.c,
# kernel_includes.h sudah ter-include duluan) — stub ini mengandalkan
# __user (compiler.h/uaccess.h), task_lock (sched.h), strlen/strcmp
# (string.h), TASK_STRUCT_NON_ROOT_USER_APP_PROC (susfs_def.h).
stub = '''#ifdef CONFIG_KSU_SUSFS
/* SUSFS 1.5.5 compat (2026-11-30): konstanta SUSFS 2.x yang tidak ada
 * di susfs_def.h v1.5.5 tapi dipakai dispatch.c Nova. Nilai disalin
 * dari susfs_def.h SUSFS 2.4.0 (skema penomoran sama dengan v1.5.5).
 * Tanpa ini build gagal: 'use of undeclared identifier' (run #35). */
#ifndef SUSFS_MAGIC
#define SUSFS_MAGIC 0xFAFAFAFA
#endif
#ifndef CMD_SUSFS_ADD_SUS_PATH_LOOP
#define CMD_SUSFS_ADD_SUS_PATH_LOOP 0x55553
#endif
#ifndef CMD_SUSFS_HIDE_SUS_MNTS_FOR_NON_SU_PROCS
#define CMD_SUSFS_HIDE_SUS_MNTS_FOR_NON_SU_PROCS 0x55561
#endif
#ifndef CMD_SUSFS_ENABLE_AVC_LOG_SPOOFING
#define CMD_SUSFS_ENABLE_AVC_LOG_SPOOFING 0x60010
#endif
/* SUSFS 1.5.5 compat (2026-11-30): Nova v3.0.0 memanggil fungsi SUSFS
 * yang baru ada di SUSFS > v1.5.5, sedangkan kernel 4.14 cuma ada
 * v1.5.5. Fungsi-fungsi di bawah ini tidak ada di v1.5.5:
 *  - susfs_add_sus_path_loop, susfs_set_avc_log_spoofing,
 *    susfs_get_enabled_features, susfs_show_variant,
 *    susfs_show_version, susfs_set_hide_sus_mnts_for_non_su_procs,
 *    susfs_start_sdcard_monitor_fn: stub no-op supaya link berhasil.
 *    Konsekuensi: AVC log spoofing, laporan fitur/versi/varian di
 *    manager, sus_path_loop, dan toggle hide-sus-mnts tidak jalan.
 *    (Hide sus-mount sendiri tetap jalan: di 1.5.5 penyembunyian
 *    mount dari /proc tidak pakai toggle, melainkan langsung dari
 *    mnt_id >= DEFAULT_SUS_MNT_ID.)
 *  - susfs_set_current_proc_no_su / _umounted /
 *    _umounted_for_zygote_next: di SUSFS 2.x ini static inline di
 *    susfs_def.h yang menandai TIF flag; di 1.5.5 kode fs mengecek
 *    current->susfs_task_state & TASK_STRUCT_NON_ROOT_USER_APP_PROC,
 *    jadi setter ini menandai flag itu — tanpa ini hiding tidak
 *    pernah aktif.
 *  - susfs_starts_with / susfs_ends_with: helper string dari
 *    susfs_def.h SUSFS 2.x, disalin ke sini.
 *  - susfs_extra_works: workqueue SUSFS 2.x; di 1.5.5 isinya cuma
 *    sus_path_loop (tidak ada), jadi work function-nya kosong.
 */
#include <linux/workqueue.h>

void susfs_add_sus_path_loop(void __user **user_info)
{
\t(void)user_info;
}

void susfs_set_avc_log_spoofing(void __user **user_info)
{
\t(void)user_info;
}

void susfs_get_enabled_features(void __user **user_info)
{
\t(void)user_info;
}

void susfs_show_variant(void __user **user_info)
{
\t(void)user_info;
}

void susfs_show_version(void __user **user_info)
{
\t(void)user_info;
}

void susfs_set_hide_sus_mnts_for_non_su_procs(void __user **user_info)
{
\t(void)user_info;
}

void susfs_start_sdcard_monitor_fn(void)
{
}

void susfs_set_current_proc_no_su(void)
{
\ttask_lock(current);
\tcurrent->susfs_task_state |= TASK_STRUCT_NON_ROOT_USER_APP_PROC;
\ttask_unlock(current);
}

void susfs_set_current_proc_umounted(void)
{
\ttask_lock(current);
\tcurrent->susfs_task_state |= TASK_STRUCT_NON_ROOT_USER_APP_PROC;
\ttask_unlock(current);
}

void susfs_set_current_proc_umounted_for_zygote_next(void)
{
\ttask_lock(current);
\tcurrent->susfs_task_state |= TASK_STRUCT_NON_ROOT_USER_APP_PROC;
\ttask_unlock(current);
}

static inline bool susfs_starts_with(const char *str, const char *prefix)
{
\twhile (*prefix) {
\t\tif (*str++ != *prefix++)
\t\t\treturn false;
\t}
\treturn true;
}

static inline bool susfs_ends_with(const char *str, const char *suffix)
{
\tsize_t str_len, suffix_len;

\tif (!str || !suffix)
\t\treturn false;

\tstr_len = strlen(str);
\tsuffix_len = strlen(suffix);

\tif (suffix_len > str_len)
\t\treturn false;

\treturn !strcmp(str + str_len - suffix_len, suffix);
}

static void susfs_run_extra_works(struct work_struct *work)
{
\t(void)work;
}

DECLARE_WORK(susfs_extra_works, susfs_run_extra_works);
#endif /* CONFIG_KSU_SUSFS */

'''
p = Path('kernel/supercall/dispatch.c')
text = p.read_text()
if 'susfs_add_sus_path_loop(void __user **user_info)' in text:
    print('kernel/supercall/dispatch.c: stub block sudah ada, skip')
else:
    anchor = 'static int do_grant_root(void __user *arg)\n'
    if anchor not in text:
        raise SystemExit('dispatch.c: anchor do_grant_root tidak ditemukan')
    p.write_text(text.replace(anchor, stub + anchor, 1))
    print('kernel/supercall/dispatch.c: stub block dipasang')

# ============ 2. dispatch.c: perbaiki panggilan API v1.x ============
# Nova (API SUSFS 2.x) mengoper `arg` (void __user ** = alamat slot
# arg syscall reboot). Fungsi v1.5.5 menerima pointer user langsung
# dan copy_from_user dari pointer itu — kalau dioper `arg`, fungsi
# membaca dari alamat kernel, gagal diam-diam (dispatch mengabaikan
# return value). Dereference sekali: *arg = pointer user.
patch('kernel/supercall/dispatch.c',
      'susfs_add_sus_path(arg);',
      'susfs_add_sus_path((struct st_susfs_sus_path __user *)*arg);',
      'fix susfs_add_sus_path call')
patch('kernel/supercall/dispatch.c',
      'susfs_add_sus_kstat(arg);',
      'susfs_add_sus_kstat((struct st_susfs_sus_kstat __user *)*arg);',
      'fix susfs_add_sus_kstat calls (2 sites)',
      count=0)
patch('kernel/supercall/dispatch.c',
      'susfs_update_sus_kstat(arg);',
      'susfs_update_sus_kstat((struct st_susfs_sus_kstat __user *)*arg);',
      'fix susfs_update_sus_kstat call')
patch('kernel/supercall/dispatch.c',
      'susfs_set_uname(arg);',
      'susfs_set_uname((struct st_susfs_uname __user *)*arg);',
      'fix susfs_set_uname call')
patch('kernel/supercall/dispatch.c',
      'susfs_set_cmdline_or_bootconfig(arg);',
      'susfs_set_cmdline_or_bootconfig((char __user *)*arg);',
      'fix susfs_set_cmdline_or_bootconfig call')
patch('kernel/supercall/dispatch.c',
      'susfs_add_open_redirect(arg);',
      'susfs_add_open_redirect((struct st_susfs_open_redirect __user *)*arg);',
      'fix susfs_add_open_redirect call')

# ============ 3. sepolicy.c: stub 2 fungsi ============
patch('kernel/selinux/sepolicy.c',
      '#ifdef CONFIG_KSU_SUSFS\n'
      'extern int susfs_add_sus_avd_allowed_by_type(u32 s_type, u32 t_type, u16 type, u32 orig_avd_allowed);\n'
      'extern int susfs_add_sus_type(const char *secctx, u32 type_value);\n'
      '#endif // #ifdef CONFIG_KSU_SUSFS\n',
      '#ifdef CONFIG_KSU_SUSFS\n'
      'extern int susfs_add_sus_avd_allowed_by_type(u32 s_type, u32 t_type, u16 type, u32 orig_avd_allowed);\n'
      'extern int susfs_add_sus_type(const char *secctx, u32 type_value);\n'
      '\n'
      '/* SUSFS 1.5.5 compat (2026-11-30): kedua fungsi ini tidak ada di\n'
      ' * v1.5.5 (baru ada di SUSFS 2.x). Stub no-op supaya link berhasil;\n'
      ' * konsekuensi: sus type / avd tracking untuk SUSFS tidak jalan. */\n'
      'int susfs_add_sus_avd_allowed_by_type(u32 s_type, u32 t_type, u16 type, u32 orig_avd_allowed)\n'
      '{\n'
      '\t(void)s_type;\n'
      '\t(void)t_type;\n'
      '\t(void)type;\n'
      '\t(void)orig_avd_allowed;\n'
      '\treturn 0;\n'
      '}\n'
      '\n'
      'int susfs_add_sus_type(const char *secctx, u32 type_value)\n'
      '{\n'
      '\t(void)secctx;\n'
      '\t(void)type_value;\n'
      '\treturn 0;\n'
      '}\n'
      '#endif // #ifdef CONFIG_KSU_SUSFS\n',
      'stub susfs di sepolicy.c')

# ============ 4. Kconfig: tambah opsi SUS_OVERLAYFS ============
# Opsi ini tidak ada di Kconfig stock Nova, tapi dipakai patch 1.5.5
# (hunk overlayfs). Tanpa opsi ini hunk overlayfs mati.
patch('kernel/Kconfig',
      'config KSU_SUSFS_SUS_KSTAT\n',
      'config KSU_SUSFS_SUS_OVERLAYFS\n'
      '\tbool "Enable to hide suspicious path in overlayfs"\n'
      '\tdepends on KSU_SUSFS\n'
      '\tdefault y\n'
      '\thelp\n'
      '\t  - Allow hiding the user-defined path in overlayfs.\n'
      '\t  - This option does not exist in SukiSU Nova stock Kconfig;\n'
      '\t    added for SUSFS 1.5.5 (susfs4ksu kernel-4.14).\n'
      '\n'
      'config KSU_SUSFS_SUS_KSTAT\n',
      'tambah opsi KSU_SUSFS_SUS_OVERLAYFS di Kconfig')

# ============ 5. sulog/event.c: strncpy_from_user_nofault tidak ada di 4.14 ============
# Fungsi ini baru ada di kernel 5.8+. Nova sudah punya wrapper compat
# ksu_strncpy_from_user_nofault (kernel_compat.h, dipakai event.c:81),
# tapi ksu_sulog_flatten_argv (di dalam #ifdef CONFIG_KSU_SUSFS, jadi
# baru ke-compile sekarang SUSFS nyala) memanggil fungsi aslinya —
# build run #35 gagal: implicit declaration. Pakai wrapper-nya.
patch('kernel/sulog/event.c',
      'strncpy_from_user_nofault(arg, (const void __user *)untagged_addr((unsigned long)arg_user), sizeof(arg));',
      'ksu_strncpy_from_user_nofault(arg, (const void __user *)untagged_addr((unsigned long)arg_user), sizeof(arg));',
      'fix strncpy_from_user_nofault di sulog/event.c')

# ============ 6. sucompat.c/h: ganti ksu_handle_stat/faccessat versi SUSFS ============
# REVISI 2026-11-30 13:20 — percobaan pertama (section 6 lama: matikan
# seluruh blok SUSFS di sucompat.c/h supaya blok #else yang ke-compile)
# GAGAL di run #37 dengan 3 error compile di sucompat.c:
#  1-2. ksu_sulog_capture_sucompat dipanggil dengan struct user_arg_ptr
#     (by value) di blok #else, tapi deklarasinya di event.h berubah
#     saat SUSFS=y jadi (const char *, struct user_arg_ptr *) [pointer].
#  3. ksu_adb_root_handle_execve_manual tidak ada saat SUSFS=y —
#     di adb_root.c fungsinya hanya ada di blok #else; blok SUSFS
#     memakai ksu_adb_root_handle_execveat.
# Pelajarannya: Nova punya DUA dunia API yang beralih bersama
# CONFIG_KSU_SUSFS (sulog, adb_root, sucompat). Blok #else ditulis
# untuk dunia SUSFS=n, jadi tidak bisa dipaksa compile di bawah SUSFS=y.
# Perbaikan yang benar (bedah): blok SUSFS TETAP dipakai, tapi HANYA
# dua fungsi ksu_handle_stat/faccessat di dalamnya diganti dengan versi
# user-pointer (disalin dari blok #else, beserta helper-nya), karena
# tree kernel_workspace memanggil keduanya dengan user-pointer
# (fs/stat.c:179, fs/open.c:384). Versi struct-filename-nya yang bikin
# panic run #36 (stat pertama saat unpack initramfs membaca string
# filename sebagai struct filename * -> pointer sampah 0x30000000766564).
# Yang lain tetap versi SUSFS: execveat (struct filename **, tree
# memanggilnya begitu), sulog + adb_root (versi SUSFS=y).
# Header sucompat.h juga diperbaiki: deklarasi stat/faccessat di blok
# SUSFS diganti ke user-pointer supaya cocok dengan definisinya
# (kalau tidak, ksu_main.c yang meng-include header + .c-nya akan
# error conflicting types).
import re
_sucompat = Path('kernel/feature/sucompat.c').read_text()
_susfs_stat_pat = re.compile(
    r'int ksu_handle_faccessat\(int \*dfd, struct filename \*\*filename, int \*mode,\s+int \*__unused_flags\)\s*\{.*?int ksu_handle_stat\(int \*dfd, struct filename \*\*filename, int \*flags\) \{.*?    return 0;\n\}',
    re.DOTALL)
_susfs_stat_new = (
    '/* 2026-11-30: versi user-pointer (disalin dari blok #else) — tree ini\n'
    ' * memanggil ksu_handle_stat/faccessat dengan user-pointer; versi\n'
    ' * struct filename ** di atas bikin panic saat unpack initramfs.\n'
    ' * Helper ikut disalin dari blok #else. */\n'
    '__attribute__((hot)) static __always_inline bool __is_su_allowed(const void **ptr_to_check)\n'
    '{\n'
    '    if (!ksu_su_compat_enabled)\n'
    '        return false;\n'
    '\n'
    '    if (likely(test_thread_flag(TIF_SECCOMP)))\n'
    '        return false;\n'
    '\n'
    '    if (!ksu_is_allow_uid_for_current(current_uid().val))\n'
    '        return false;\n'
    '\n'
    '    if (unlikely(!ptr_to_check))\n'
    '        return false;\n'
    '\n'
    '    if (unlikely(!*ptr_to_check))\n'
    '        return false;\n'
    '\n'
    '    return true;\n'
    '}\n'
    '#define is_su_allowed(ptr) (__is_su_allowed((const void **)ptr))\n'
    '\n'
    'static noinline int ksu_sucompat_user_common(const char __user **filename_user, const char *syscall_name,\n'
    '                                             const bool escalate)\n'
    '{\n'
    '    char path[sizeof(su_path)] = { 0 }; // sizeof includes nullterm already!\n'
    '    long len = ksu_strncpy_from_user_nofault(path, *filename_user, sizeof(path));\n'
    '    int ret = 0;\n'
    '\n'
    '    if (unlikely(len <= 0))\n'
    '        return -EFAULT;\n'
    '\n'
    '    if (likely(memcmp(path, su_path, sizeof(su_path))))\n'
    '        return 0;\n'
    '\n'
    '    if (!escalate)\n'
    '        goto no_escalate;\n'
    '\n'
    '    ret = escape_with_root_profile();\n'
    '    if (!!ret)\n'
    '        return ret;\n'
    '\n'
    '    // NOTE: we only check file existence, not exec success!\n'
    '    struct path kpath;\n'
    '    if (!!kern_path(ksud_path, 0, &kpath))\n'
    '        goto no_ksud;\n'
    '\n'
    '    path_put(&kpath);\n'
    '    pr_info("%s su->ksud!", syscall_name);\n'
    '    *filename_user = ksud_user_path();\n'
    '    return 0;\n'
    '\n'
    'no_ksud:\n'
    'no_escalate:\n'
    '    pr_info("%s su->sh!", syscall_name);\n'
    '    *filename_user = sh_user_path();\n'
    '    return 0;\n'
    '}\n'
    '\n'
    'int ksu_handle_faccessat(int *dfd, const char __user **filename_user, int *mode, int *__unused_flags)\n'
    '{\n'
    '    if (!is_su_allowed(filename_user))\n'
    '        return 0;\n'
    '\n'
    '    ksu_sucompat_user_common(filename_user, "faccessat", false);\n'
    '    return 0;\n'
    '}\n'
    '\n'
    'int ksu_handle_stat(int *dfd, const char __user **filename_user, int *flags)\n'
    '{\n'
    '    if (!is_su_allowed(filename_user))\n'
    '        return 0;\n'
    '\n'
    '    ksu_sucompat_user_common(filename_user, "newfstatat", false);\n'
    '    return 0;\n'
    '}')
if _susfs_stat_pat.search(_sucompat):
    _sucompat = _susfs_stat_pat.sub(lambda m: _susfs_stat_new, _sucompat, count=1)
    Path('kernel/feature/sucompat.c').write_text(_sucompat)
    print('kernel/feature/sucompat.c: ganti ksu_handle_stat/faccessat versi SUSFS ke user-pointer dipasang')
else:
    raise SystemExit('ERROR: pola ksu_handle_stat/faccessat versi SUSFS tidak ditemukan di sucompat.c')
# Header: deklarasi stat/faccessat di blok SUSFS -> user-pointer
patch('kernel/feature/sucompat.h',
      '#ifdef CONFIG_KSU_SUSFS\n'
      'int ksu_handle_faccessat(int *dfd, struct filename **filename, int *mode, int *__unused_flags);\n'
      'int ksu_handle_stat(int *dfd, struct filename **filename, int *flags);\n',
      '#ifdef CONFIG_KSU_SUSFS\n'
      '/* 2026-11-30: deklarasi disamakan dengan definisi user-pointer\n'
      ' * di sucompat.c (lihat fix-nova.py section 6). */\n'
      'int ksu_handle_faccessat(int *dfd, const char __user **filename_user, int *mode, int *__unused_flags);\n'
      'int ksu_handle_stat(int *dfd, const char __user **filename_user, int *flags);\n',
      'samakan deklarasi stat/faccessat di sucompat.h ke user-pointer')

print('Semua fix Nova selesai.')
PY
# Verifikasi stub + perbaikan panggilan + opsi Kconfig baru.
grep -q 'susfs_add_sus_path_loop(void __user \*\*user_info)' kernel/supercall/dispatch.c || { echo "ERROR: stub SUSFS tidak terpasang di dispatch.c" >&2; exit 1; }
grep -Fq 'susfs_add_sus_path((struct st_susfs_sus_path __user *)*arg);' kernel/supercall/dispatch.c || { echo "ERROR: fix panggilan susfs_add_sus_path tidak terpasang" >&2; exit 1; }
grep -q 'int susfs_add_sus_avd_allowed_by_type(u32 s_type' kernel/selinux/sepolicy.c || { echo "ERROR: stub susfs di sepolicy.c tidak terpasang" >&2; exit 1; }
grep -q 'config KSU_SUSFS_SUS_OVERLAYFS' kernel/Kconfig || { echo "ERROR: opsi SUS_OVERLAYFS tidak ada di Kconfig" >&2; exit 1; }
grep -q 'define SUSFS_MAGIC 0xFAFAFAFA' kernel/supercall/dispatch.c || { echo "ERROR: define SUSFS_MAGIC tidak ada di dispatch.c" >&2; exit 1; }
grep -Fq 'ksu_strncpy_from_user_nofault(arg, (const void __user *)untagged_addr((unsigned long)arg_user), sizeof(arg));' kernel/sulog/event.c || { echo "ERROR: fix strncpy di sulog/event.c tidak terpasang" >&2; exit 1; }
[ "$(grep -Fc 'int ksu_handle_stat(int *dfd, const char __user' kernel/feature/sucompat.c)" = "2" ] || { echo "ERROR: ksu_handle_stat user-pointer harus ada 2x (blok SUSFS + blok #else)" >&2; exit 1; }
[ "$(grep -Fc 'int ksu_handle_stat(int *dfd, struct filename' kernel/feature/sucompat.c)" = "0" ] || { echo "ERROR: ksu_handle_stat struct-filename masih ada" >&2; exit 1; }
[ "$(grep -Fc 'int ksu_handle_faccessat(int *dfd, const char __user' kernel/feature/sucompat.c)" = "2" ] || { echo "ERROR: ksu_handle_faccessat user-pointer harus ada 2x" >&2; exit 1; }
[ "$(grep -Fc 'int ksu_handle_faccessat(int *dfd, struct filename' kernel/feature/sucompat.c)" = "0" ] || { echo "ERROR: ksu_handle_faccessat struct-filename masih ada" >&2; exit 1; }
grep -Fq '#ifdef CONFIG_KSU_SUSFS' kernel/feature/sucompat.c || { echo "ERROR: guard SUSFS sucompat.c hilang" >&2; exit 1; }
grep -Fq '#ifdef CONFIG_KSU_SUSFS' kernel/feature/sucompat.h || { echo "ERROR: guard SUSFS sucompat.h hilang" >&2; exit 1; }
echo "[+] Compat Nova untuk SUSFS 1.5.5 OK"
cd "$KERNEL_ROOT"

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
# SUSFS 1.5.5 DINYALAKAN (TAHAP 1a): sub-fitur yang tidak ada di
# v1.5.5 dimatikan (ENABLE_LOG, SUS_MAP, PRIORITY_UID_FILTER).
echo "[+] Mengaktifkan SukiSU Nova + SUSFS 1.5.5..."
scripts/config --file "$CFG" \
    -e KSU \
    -e KALLSYMS \
    -e KALLSYMS_ALL \
    -d KPM \
    -e KSU_SUSFS \
    -e KSU_SUSFS_SUS_PATH \
    -e KSU_SUSFS_SUS_MOUNT \
    -e KSU_SUSFS_SUS_KSTAT \
    -e KSU_SUSFS_SPOOF_UNAME \
    -e KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
    -e KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
    -e KSU_SUSFS_OPEN_REDIRECT \
    -e KSU_SUSFS_SUS_OVERLAYFS \
    -d KSU_SUSFS_ENABLE_LOG \
    -d KSU_SUSFS_SUS_MAP \
    -d KSU_SUSFS_PRIORITY_UID_FILTER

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
# SUSFS 1.5.5 harus nyala; sub-fitur yang tidak ada di 1.5.5 harus mati.
grep -qx 'CONFIG_KSU_SUSFS=y' "$CFG" || { echo 'CONFIG_KSU_SUSFS=y hilang setelah olddefconfig' >&2; exit 1; }
for opt in SUS_PATH SUS_MOUNT SUS_KSTAT SPOOF_UNAME HIDE_KSU_SUSFS_SYMBOLS SPOOF_CMDLINE_OR_BOOTCONFIG OPEN_REDIRECT SUS_OVERLAYFS; do
  grep -qx "CONFIG_KSU_SUSFS_${opt}=y" "$CFG" || { echo "CONFIG_KSU_SUSFS_${opt}=y hilang" >&2; exit 1; }
done
for opt in ENABLE_LOG SUS_MAP PRIORITY_UID_FILTER; do
  if grep -qx "CONFIG_KSU_SUSFS_${opt}=y" "$CFG"; then
    echo "CONFIG_KSU_SUSFS_${opt}=y aktif — fitur ini tidak ada di SUSFS 1.5.5" >&2
    exit 1
  fi
done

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
