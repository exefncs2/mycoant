#!/usr/bin/env bash
set -euo pipefail

COUNT="${1:-10}"
DIST_DIR="$(cd "$(dirname "$0")" && pwd)/dist"

if [[ ! -f "$DIST_DIR/vmlinuz" || ! -f "$DIST_DIR/initramfs.cpio.gz" ]]; then
  echo "找不到 dist/vmlinuz 或 dist/initramfs.cpio.gz，請先執行 Containerfile 建置。"
  exit 1
fi

TMP_DIR="$(mktemp -d /tmp/mycoant-swarm-XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

START_NS=$(date +%s%N)
for i in $(seq 1 "$COUNT"); do
  flatpak run --filesystem="$DIST_DIR:ro" --device=kvm \
    --command=/app/lib/extensions/bin/qemu-system-x86_64 \
    org.virt_manager.virt-manager \
    -enable-kvm -m 64M -nographic -no-reboot \
    -kernel "$DIST_DIR/vmlinuz" \
    -initrd "$DIST_DIR/initramfs.cpio.gz" \
    -append "console=ttyS0 quiet mycoant.autotest=1 mycoant.id=$i" \
    > "$TMP_DIR/ant-$i.log" 2>&1 &
done
wait
END_NS=$(date +%s%N)
ELAPSED_MS=$(( (END_NS - START_NS) / 1000000 ))

echo "================================================================"
echo "🐜 MycoAnt Micro-OS 並行孵化完成（共 ${COUNT} 隻獨立 KVM 微型系統）"
echo "   總耗時（含全部開機 + 向量運算 + 0x00 歸零 + 關機）: ${ELAPSED_MS} ms"
echo "================================================================"
grep -h "ANT_RESULT" "$TMP_DIR"/ant-*.log | sort -t= -k2 -n || true
echo "----------------------------------------------------------------"
echo "🎯 全局最高分命中："
grep -h "ANT_RESULT" "$TMP_DIR"/ant-*.log | sort -t= -k5 -gr | head -n 1 || true
