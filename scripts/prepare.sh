#!/usr/bin/env bash
# Prepare ZWRT tree for ZTE G7615+G7615V2 ImageBuilder production.
# Env: OPENWRT_DIR CONFIG_SEED OVERLAY_DIR META_DIR DISABLE_FLOW_OFFLOAD
set -euo pipefail
: "${OPENWRT_DIR:?}" "${CONFIG_SEED:?}" "${OVERLAY_DIR:?}"
META_DIR="${META_DIR:-$OPENWRT_DIR/../artifacts-meta}"; mkdir -p "$META_DIR"
export GIT_TERMINAL_PROMPT=0
cd "$OPENWRT_DIR"
for dev in zte_g7615 zte_g7615v2; do
  grep -Rqs "define Device/${dev}$" target/linux/zte/image/ || {
    echo "::error::Device/${dev} not found (wrong repo/branch?)"
    grep -rhoE 'define Device/[A-Za-z0-9_-]*g7615[A-Za-z0-9_-]*' target/linux/zte/image/ | sort -u || true
    exit 1; }
done
# PON 包定义必须存在（DEVICE_PACKAGES 引用，缺了 defconfig 会静默丢）
for p in zte-pon-tools luci-app-zte-pon zte-fttrd luci-app-zte-fttr; do
  grep -Rqs "Package/${p}\b\|define Package/${p}$" package/ target/ 2>/dev/null || \
    echo "::warning::package def $p not found in tree (may come from feed)"
done
# IB standalone 会为 subtarget 全部 profile 生成 kernel FIT；star_sg659hz
# kernel slot 仅 0x600000（可用 5.5MiB），带 BTF 的 kernel lzma 6.89MiB
# 装不下，target/linux install 硬失败（run #1 实测）。我们只打包
# g7615/g7615v2，从 IB 树里去掉这个 community profile（auto-include，
# 删文件不影响 Config.in）。
rm -f target/linux/zte/image/boards/community/star_sg659hz.mk
test ! -e target/linux/zte/image/boards/community/star_sg659hz.mk
./scripts/feeds update -a
./scripts/feeds install -a
# kernel fragment 双写 BTF（ZWRT 默认无 DEBUG_INFO_BTF）
set_kernel_symbol() {
  local file="$1" sym="$2" val="$3"
  if grep -qE "^(# )?${sym}(=| is not set)" "$file"; then
    if [ "$val" = "n" ]; then sed -i -E "s@^(# )?${sym}(=.*| is not set)@# ${sym} is not set@" "$file"
    else sed -i -E "s@^(# )?${sym}(=.*| is not set)@${sym}=${val}@" "$file"; fi
  elif [ "$val" = "n" ]; then echo "# ${sym} is not set" >> "$file"
  else echo "${sym}=${val}" >> "$file"; fi
}
shopt -s nullglob
kernel_configs=(target/linux/zte/config-* target/linux/zte/*/config-*)
for f in "${kernel_configs[@]}"; do
  [ -f "$f" ] || continue
  for sym in CONFIG_BPF CONFIG_BPF_SYSCALL CONFIG_BPF_JIT CONFIG_CGROUP_BPF \
             CONFIG_DEBUG_INFO CONFIG_DEBUG_INFO_BTF CONFIG_FUNCTION_TRACER CONFIG_DYNAMIC_FTRACE; do
    set_kernel_symbol "$f" "$sym" y
  done
  set_kernel_symbol "$f" CONFIG_DEBUG_INFO_REDUCED n
done
grep -qsx 'CONFIG_DEBUG_INFO_BTF=y' "${kernel_configs[@]}" || { echo "::error::BTF fragment edit failed"; exit 1; }
mkdir -p files; cp -a "$OVERLAY_DIR/." files/
if [ "${DISABLE_FLOW_OFFLOAD:-true}" = "true" ]; then
  chmod +x files/etc/uci-defaults/99-nikki-flow-offload
else rm -f files/etc/uci-defaults/99-nikki-flow-offload; fi
cp "$CONFIG_SEED" .config
make defconfig
fail=0
for sym in CONFIG_TARGET_zte CONFIG_TARGET_zte_zx279133 CONFIG_TARGET_MULTI_PROFILE \
  CONFIG_TARGET_PER_DEVICE_ROOTFS \
  CONFIG_TARGET_DEVICE_zte_zx279133_DEVICE_zte_g7615 \
  CONFIG_TARGET_DEVICE_zte_zx279133_DEVICE_zte_g7615v2 \
  CONFIG_IB CONFIG_IB_STANDALONE CONFIG_DEVEL CONFIG_CCACHE \
  CONFIG_KERNEL_DEBUG_INFO_BTF CONFIG_PACKAGE_dnsmasq-full \
  CONFIG_PACKAGE_firewall4 CONFIG_PACKAGE_ip-full; do
  grep -qx "${sym}=y" .config || { echo "::error::${sym}=y dropped by defconfig"; grep -E "^#? ?${sym}(=| is not set)" .config || true; fail=1; }
done
# nikki 依赖至少 =m 进 IB 包仓库
for sym in CONFIG_PACKAGE_rpcd-mod-ucode CONFIG_PACKAGE_ucode-mod-uci CONFIG_PACKAGE_yq \
  CONFIG_PACKAGE_nftables-json CONFIG_PACKAGE_kmod-nft-tproxy CONFIG_PACKAGE_kmod-nft-socket \
  CONFIG_PACKAGE_kmod-tun CONFIG_PACKAGE_kmod-dummy CONFIG_PACKAGE_kmod-inet-diag; do
  grep -qE "^${sym}=[ym]$" .config || { echo "::error::${sym} not selected (nikki dep missing from IB)"; fail=1; }
done
# PON/FTTR 是 DEVICE_PACKAGES 的 =m 包：不在 generic manifest 里，
# 但必须进 IB 包仓库供 package-image 选入。defconfig 后就断言，
# 缺了几分钟内失败，不要等全编完 Verify 才发现（run #3 教训）。
for sym in CONFIG_PACKAGE_zte-pon-tools CONFIG_PACKAGE_luci-app-zte-pon \
  CONFIG_PACKAGE_zte-fttrd CONFIG_PACKAGE_luci-app-zte-fttr; do
  grep -qE "^${sym}=[ym]$" .config || { echo "::error::${sym} not selected (pon/fttr missing from IB repo)"; grep -E "^#? ?${sym}(=| is not set)" .config || true; fail=1; }
done
for sym in CONFIG_PACKAGE_dnsmasq CONFIG_PACKAGE_firewall CONFIG_PACKAGE_ip-tiny \
  CONFIG_PACKAGE_honk CONFIG_PACKAGE_dae CONFIG_PACKAGE_daed CONFIG_PACKAGE_mihomo; do
  if grep -qx "${sym}=y" .config; then echo "::error::${sym}=y conflict/unwanted"; fail=1; fi
done
[ "$fail" -eq 0 ] || exit 1
./scripts/diffconfig.sh > "$META_DIR/diffconfig.txt" || true
cp .config "$META_DIR/defconfig.config"
echo "prepare OK: dual profile + IB + nikki deps + BTF"
