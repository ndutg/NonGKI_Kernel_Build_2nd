#!/usr/bin/env bash
# d2s LineageOS 23.2: re-apply the 5 SUSFS v2.2.00 hunks that reject on the Lineage exynos9820 tree.
# Run from the kernel source root (device_kernel). Idempotent; fails loudly if an anchor is missing.
set -euo pipefail
# insert FILE REGEX MODE(before|after) TEXTFILE  -- first match only
ins() {
  awk -v re="$2" -v mode="$3" -v tf="$4" '
    BEGIN{ while ((getline l < tf) > 0) txt = txt l "\n" }
    !done && $0 ~ re { if (mode=="before") printf "%s", txt; print; if (mode=="after") printf "%s", txt; done=1; next }
    { print }
    END{ if(!done) exit 3 }' "$1" > "$1.new" || { echo "::error::anchor not found in $1: $2"; rm -f "$1.new"; exit 1; }
  mv "$1.new" "$1"
}
T=$(mktemp)

# 1) fs/namespace.c - header block
if ! grep -q "susfs_is_current_ksu_domain(void);" fs/namespace.c; then
cat > "$T" <<'X'
#ifdef CONFIG_KSU_SUSFS
#include <linux/susfs_def.h>
#endif // #ifdef CONFIG_KSU_SUSFS

#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT
extern bool susfs_is_current_ksu_domain(void);
extern struct static_key_true susfs_is_sdcard_android_data_not_decrypted;

#define CL_COPY_MNT_NS BIT(25) /* used by copy_mnt_ns() */

#endif // #ifdef CONFIG_KSU_SUSFS_SUS_MOUNT
X
ins fs/namespace.c '^#include "internal.h"' after "$T"
fi

# 2) fs/namespace.c - copy_mnt_ns flag (insert before copy_tree inside copy_mnt_ns)
if ! grep -q "copy_flags |= CL_COPY_MNT_NS;" fs/namespace.c; then
awk '
  /^struct mnt_namespace \*copy_mnt_ns\(/ { infn=1 }
  infn && /new = copy_tree\(old, old->mnt\.mnt_root, copy_flags\);/ {
    print "#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT"; print "\tcopy_flags |= CL_COPY_MNT_NS;"; print "#endif"; infn=0; done=1 }
  { print }
  END{ if(!done) exit 3 }' fs/namespace.c > fs/namespace.c.new || { echo "::error::copy_mnt_ns anchor not found"; exit 1; }
mv fs/namespace.c.new fs/namespace.c
fi

# 3) fs/proc/task_mmu.c
if ! grep -q "susfs_def.h" fs/proc/task_mmu.c; then
cat > "$T" <<'X'
#if defined(CONFIG_KSU_SUSFS_SUS_KSTAT) || defined(CONFIG_KSU_SUSFS_SUS_MAP) || defined(CONFIG_KSU_SUSFS_OPEN_REDIRECT)
#include <linux/susfs_def.h>
#endif
X
ins fs/proc/task_mmu.c '^#include <asm/' before "$T"
fi

# 4) fs/proc/base.c
if ! grep -q "susfs_def.h" fs/proc/base.c; then
cat > "$T" <<'X'
#if defined(CONFIG_KSU_SUSFS_SUS_MAP) || defined(CONFIG_KSU_SUSFS_OPEN_REDIRECT)
#include <linux/susfs_def.h>
#endif
X
ins fs/proc/base.c '^#include "internal.h"' before "$T"
fi

# 5) kernel/sys.c - uname spoof
if ! grep -q "susfs_spoof_uname(&tmp)" kernel/sys.c; then
awk '
  /^SYSCALL_DEFINE1\(newuname,/ {
    print "#ifdef CONFIG_KSU_SUSFS_SPOOF_UNAME"
    print "extern struct static_key_false susfs_is_uname_spoof_buffer_set;"
    print "extern void susfs_spoof_uname(struct new_utsname* tmp);"
    print "#endif"; infn=1 }
  { print }
  infn && /memcpy\(&tmp, utsname\(\), sizeof\(tmp\)\);/ {
    print "#ifdef CONFIG_KSU_SUSFS_SPOOF_UNAME"
    print "\tif (static_branch_likely(&susfs_is_uname_spoof_buffer_set))"
    print "\t\tsusfs_spoof_uname(&tmp);"
    print "#endif"; infn=0; done=1 }
  END{ if(!done) exit 3 }' kernel/sys.c > kernel/sys.c.new || { echo "::error::newuname anchor not found"; exit 1; }
mv kernel/sys.c.new kernel/sys.c
fi
rm -f "$T"

echo "[+] Verification:"
grep -c "susfs_is_current_ksu_domain(void);" fs/namespace.c
grep -c "copy_flags |= CL_COPY_MNT_NS;" fs/namespace.c
grep -c "susfs_def.h" fs/proc/task_mmu.c fs/proc/base.c
grep -c "susfs_spoof_uname(&tmp)" kernel/sys.c
echo "[+] SUSFS d2s Lineage fixups applied."
