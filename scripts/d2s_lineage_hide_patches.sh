#!/usr/bin/env bash
# d2s LineageOS 23.2 (Linux 4.14 + BakaSU + SUSFS v2.4.0):
# apply Lineage_Hide's two kernel patches and fail loudly if anything does not apply.
# Run from the kernel source root (device_kernel). Needs:
#   $GITHUB_WORKSPACE/scripts/add_sus_lineage_hide.sh
#   $GITHUB_WORKSPACE/scripts/selinux_hide_expand.sh
set -euo pipefail
S="${GITHUB_WORKSPACE:?}/scripts"
K="$(pwd)"
DEF="arch/arm64/configs/${DEFCONFIG_NAME:?}"

for f in add_sus_lineage_hide.sh selinux_hide_expand.sh; do
  [ -f "$S/$f" ] || { echo "::error::missing $S/$f (upload it from Lineage_Hide/scripts/kernel_patch/)"; exit 1; }
done

# 1) 4.14's scripts/setlocalversion uses the old 'git diff-index' dirty check.
#    add_sus_lineage_hide.sh only recognises the newer form, so convert it first.
python3 - <<'PY'
import re, sys
p = "scripts/setlocalversion"
t = open(p, encoding="utf-8", errors="surrogateescape").read()
new_marker = "\t\t} | grep -qvE '^(.. )?scripts/package'; then\n"
if new_marker in t:
    print("[=] setlocalversion already uses the newer dirty check")
    sys.exit(0)
old = re.compile(r"^\t\tif git diff-index --name-only HEAD \| grep -qv \"\^scripts/package\"; then\n(\t\t\tprintf '%s' -dirty\n\t\tfi\n)", re.M)
m = old.search(t)
if not m:
    print("::error::unknown setlocalversion dirty-check layout:")
    for i, l in enumerate(t.splitlines(), 1):
        if "dirty" in l or "diff-index" in l or "scripts/package" in l:
            print(f"{i}: {l}")
    sys.exit(1)
repl = ("\t\tif {\n"
        "\t\t\tgit --no-optional-locks status -uno --porcelain 2>/dev/null ||\n"
        "\t\t\tgit diff-index --name-only HEAD\n"
        + new_marker + m.group(1))
t = t[:m.start()] + repl + t[m.end():]
open(p, "w", encoding="utf-8", errors="surrogateescape").write(t)
print("[+] setlocalversion dirty check normalised for add_sus_lineage_hide.sh")
PY

# 2) Apply both upstream patchers (unmodified), then verify with their own --check.
echo "== add_sus_lineage_hide.sh =="
bash "$S/add_sus_lineage_hide.sh" "$K"
bash "$S/add_sus_lineage_hide.sh" --check "$K"

echo "== selinux_hide_expand.sh =="
bash "$S/selinux_hide_expand.sh" "$K"
bash "$S/selinux_hide_expand.sh" --check "$K"

# 3) Make the options explicit, and expose /proc/config.gz so the module installer can detect them.
for opt in CONFIG_KSU_SUSFS_LINEAGE_HIDE CONFIG_KSU_SELINUX_HIDE_EXPAND CONFIG_IKCONFIG CONFIG_IKCONFIG_PROC; do
  sed -i "/^${opt}=/d; /^# ${opt} is not set/d" "$DEF"
  echo "${opt}=y" >> "$DEF"
done
echo "[+] Lineage_Hide kernel patches applied; options added to $DEF"
