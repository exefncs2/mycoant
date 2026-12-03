#!/usr/bin/env bash
set -euo pipefail

# 優先使用本機安裝目錄，若無則退回 Repo 內的 dist/
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -f "$HOME/.local/share/mycoant/vmlinuz" ]]; then
  SHARE_DIR="$HOME/.local/share/mycoant"
elif [[ -f "$SCRIPT_DIR/dist/vmlinuz" ]]; then
  SHARE_DIR="$SCRIPT_DIR/dist"
else
  echo "❌ 找不到 vmlinuz 或 initramfs.cpio.gz。請先執行 Containerfile 建置映像檔。" >&2
  exit 1
fi

MEM="${MYCOANT_MEM:-128M}"
TIMEOUT_SEC="${MYCOANT_TIMEOUT:-30}"

# 自動偵測系統原生 QEMU 或 Flatpak virt-manager（跨發行版相容）
run_qemu() {
  local extra_fs="$1"
  shift
  local kvm_args=()
  if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    kvm_args=(-enable-kvm)
  else
    echo "⚠️  偵測不到 /dev/kvm 讀寫權限，自動降級為純軟體模擬（速度較慢）。" >&2
  fi

  if command -v qemu-system-x86_64 >/dev/null 2>&1; then
    nice -n 19 qemu-system-x86_64 "${kvm_args[@]}" -m "$MEM" -nographic -no-reboot "$@"
  elif command -v flatpak >/dev/null 2>&1 && flatpak info org.virt_manager.virt-manager >/dev/null 2>&1; then
    local fs_args=(--filesystem="$SHARE_DIR:ro")
    [[ -n "$extra_fs" ]] && fs_args+=(--filesystem="$extra_fs:ro")
    nice -n 19 flatpak run "${fs_args[@]}" --device=kvm \
      --command=/app/lib/extensions/bin/qemu-system-x86_64 \
      org.virt_manager.virt-manager \
      "${kvm_args[@]}" -m "$MEM" -nographic -no-reboot "$@"
  else
    echo "❌ 找不到 qemu-system-x86_64（請安裝 qemu-system-x86 或 Flatpak virt-manager）。" >&2
    exit 127
  fi
}

case "${1:-}" in
  -h|--help|help)
    cat << 'HELP'
🐜 MycoAnt Micro-OS 統一入口
用法：
  mycoant run <腳本檔>   於 KVM 純記憶體隔離環境執行外部腳本，跑完自動 0x00 歸零關機
  mycoant <數量>         並行孵化 N 隻菌蟻執行 128D 向量分片算力實測（預設 1 隻）
  mycoant -i             進入單隻互動式指令台（mycoant#）

環境變數（選用）：
  MYCOANT_MEM=128M       單隻分配記憶體大小（預設 128M）
  MYCOANT_TIMEOUT=30     單次任務最大秒數，逾時強制終止防卡死（預設 30 秒）
HELP
    exit 0
    ;;

  interactive|-i)
    run_qemu "" \
      -kernel "$SHARE_DIR/vmlinuz" \
      -initrd "$SHARE_DIR/initramfs.cpio.gz" \
      -append "console=ttyS0 quiet"
    ;;

  run)
    SCRIPT="${2:-}"
    if [[ -z "$SCRIPT" || ! -f "$SCRIPT" ]]; then
      echo "❌ 用法: mycoant run <要隔離執行的腳本檔路徑>" >&2
      exit 1
    fi
    TMP_DIR="$(mktemp -d /tmp/mycoant-task-XXXXXX)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    mkdir -p "$TMP_DIR/root/task"
    cp "$SCRIPT" "$TMP_DIR/root/task/run.sh"
    chmod +x "$TMP_DIR/root/task/run.sh"
    (cd "$TMP_DIR/root" && printf "task\ntask/run.sh\n" | cpio -o -H newc --quiet > "$TMP_DIR/task.cpio")
    gzip -dc "$SHARE_DIR/initramfs.cpio.gz" > "$TMP_DIR/combined.cpio"
    cat "$TMP_DIR/task.cpio" >> "$TMP_DIR/combined.cpio"

    set +e
    timeout -k 2 "$TIMEOUT_SEC" bash -c "$(declare -f run_qemu); SHARE_DIR='$SHARE_DIR' MEM='$MEM' run_qemu '$TMP_DIR' -kernel '$SHARE_DIR/vmlinuz' -initrd '$TMP_DIR/combined.cpio' -append 'console=ttyS0 quiet'" </dev/null
    RC=$?
    set -e
    # 無論是否超時，強制回收該次 TMP_DIR 對應的 bwrap/QEMU 孤兒行程，杜絕背景殘留
    pkill -9 -f "$TMP_DIR/combined.cpio" 2>/dev/null || true
    if [[ $RC -eq 124 ]]; then
      echo "⏱️  [異常中止] 任務超過 ${TIMEOUT_SEC} 秒仍未結束，已強制銷毀 KVM 實例（請檢查是否無窮迴圈，或調高 MYCOANT_TIMEOUT）。" >&2
      exit 124
    fi
    exit $RC
    ;;

  *)
    COUNT="${1:-1}"
    TMP_DIR="$(mktemp -d /tmp/mycoant-run-XXXXXX)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    START_NS=$(date +%s%N)
    for i in $(seq 1 "$COUNT"); do
      timeout "$TIMEOUT_SEC" bash -c "$(declare -f run_qemu); SHARE_DIR='$SHARE_DIR' MEM='$MEM' run_qemu '' -kernel '$SHARE_DIR/vmlinuz' -initrd '$SHARE_DIR/initramfs.cpio.gz' -append 'console=ttyS0 quiet mycoant.autotest=1 mycoant.id=$i'" \
        </dev/null > "$TMP_DIR/ant-$i.log" 2>&1 &
    done
    wait || true
    END_NS=$(date +%s%N)
    ELAPSED_MS=$(( (END_NS - START_NS) / 1000000 ))
    echo "🐜 MycoAnt 調遣完成：${COUNT} 隻獨立 KVM 微型系統（記憶體 ${MEM}/隻、總耗時 ${ELAPSED_MS} ms，已全數 0x00 歸零離線）"
    grep -h "ANT_RESULT" "$TMP_DIR"/ant-*.log | sort -t= -k2 -n || true
    ;;
esac
