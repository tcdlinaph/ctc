#!/usr/bin/env bash
set -euo pipefail

[ "$(id -u)" = "0" ] || { echo "Error: Please run as root (sudo bash install-xc-quota.sh)"; exit 1; }

if ! command -v iptables >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -y >/dev/null 2>&1 && apt-get install -y iptables >/dev/null 2>&1
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y iptables >/dev/null 2>&1
  elif command -v yum >/dev/null 2>&1; then
    yum install -y iptables >/dev/null 2>&1
  fi
fi

mkdir -p /etc/xiaocha && chmod 700 /etc/xiaocha

cat << 'EOF' > /usr/local/bin/xc-quota.sh
#!/usr/bin/env bash
set -uo pipefail

STATE_FILE="/etc/xiaocha/state.env"
QUOTA_FILE="/etc/xiaocha/quota.env"
SIG_FILE="/run/xiaocha-quota.sig"
ALL_PROTOS="hy2 tuic vless vmess anytls ss naive sudoku"

proto_name() {
  case "$1" in
    hy2) echo "Hysteria2";; tuic) echo "TUIC";; vless) echo "VLESS-Reality";;
    vmess) echo "VMess-WS";; anytls) echo "AnyTLS";; ss) echo "Shadowsocks2022";;
    naive) echo "NaiveProxy";; sudoku) echo "Sudoku v2";; *) echo "$1";;
  esac
}

proto_port() {
  case "$1" in
    hy2) echo "${PORT_HY2:-}";; tuic) echo "${PORT_TUIC:-}";; vless) echo "${PORT_VLESS:-}";;
    vmess) echo "${PORT_VMESS:-}";; anytls) echo "${PORT_ANYTLS:-}";; ss) echo "${PORT_SS:-}";;
    naive) echo "${PORT_NAIVE:-}";; sudoku) echo "${PORT_SUDOKU:-}";;
  esac
}

proto_l4() {
  case "$1" in
    hy2|tuic) echo "udp" ;;
    vless|vmess|anytls) echo "tcp" ;;
    ss|naive|sudoku) echo "tcp udp" ;;
  esac
}

has_proto() { case ",${PROTOCOLS:-}," in *",$1,"*) return 0;; *) return 1;; esac; }

load_all() {
  [ -f "$STATE_FILE" ] && . "$STATE_FILE"
  local p
  for p in $ALL_PROTOS; do
    eval "LIMIT_${p}=0; USED_${p}=0; BLOCKED_${p}=0"
  done
  [ -f "$QUOTA_FILE" ] && . "$QUOTA_FILE"
}

save_quota() {
  {
    local p l u b
    for p in $ALL_PROTOS; do
      eval "l=\${LIMIT_${p}:-0}; u=\${USED_${p}:-0}; b=\${BLOCKED_${p}:-0}"
      echo "LIMIT_${p}="$l""
      echo "USED_${p}="$u""
      echo "BLOCKED_${p}="$b""
    done
  } > "$QUOTA_FILE"
  chmod 600 "$QUOTA_FILE"
}

collect_counters() {
  iptables -L XIAOCHA_IN -n >/dev/null 2>&1 || return 0
  local raw p delta cur new_val
  raw=$(iptables -L XIAOCHA_IN -Z -vxn 2>/dev/null; iptables -L XIAOCHA_OUT -Z -vxn 2>/dev/null)
  for p in $ALL_PROTOS; do
    delta=$(printf "%s
" "$raw" | awk -v tag="xc_${p}" '$0 ~ tag {sum += $2} END {printf "%.0f", sum}')
    if [ "${delta:-0}" -gt 0 ]; then
      eval "cur=\${USED_${p}:-0}"
      new_val=$(awk -v c="$cur" -v d="$delta" 'BEGIN {printf "%.0f", c + d}')
      eval "USED_${p}="$new_val""
    fi
  done
}

current_sig() {
  local s="${PROTOCOLS:-}" p blk
  for p in $ALL_PROTOS; do
    eval "blk=\${BLOCKED_${p}:-0}"
    s="${s}|${p}:$(proto_port "$p"):${blk}"
  done
  echo "$s"
}

sync_iptables() {
  [ -f "$STATE_FILE" ] || return 0
  iptables -N XIAOCHA_BLOCK 2>/dev/null || true
  iptables -N XIAOCHA_IN 2>/dev/null || true
  iptables -N XIAOCHA_OUT 2>/dev/null || true

  iptables -C INPUT -j XIAOCHA_IN 2>/dev/null || iptables -I INPUT 1 -j XIAOCHA_IN
  iptables -C INPUT -j XIAOCHA_BLOCK 2>/dev/null || iptables -I INPUT 1 -j XIAOCHA_BLOCK
  iptables -C OUTPUT -j XIAOCHA_OUT 2>/dev/null || iptables -I OUTPUT 1 -j XIAOCHA_OUT

  collect_counters
  iptables -F XIAOCHA_BLOCK
  iptables -F XIAOCHA_IN
  iptables -F XIAOCHA_OUT

  local p port l4 blk
  for p in $ALL_PROTOS; do
    has_proto "$p" || continue
    port=$(proto_port "$p")
    [ -n "$port" ] || continue
    eval "blk=\${BLOCKED_${p}:-0}"
    for l4 in $(proto_l4 "$p"); do
      iptables -A XIAOCHA_IN -p "$l4" --dport "$port" -m comment --comment "xc_${p}"
      iptables -A XIAOCHA_OUT -p "$l4" --sport "$port" -m comment --comment "xc_${p}"
      [ "$blk" = "1" ] && iptables -A XIAOCHA_BLOCK -p "$l4" --dport "$port" -j DROP
    done
  done
  current_sig > "$SIG_FILE"
}

check_once() {
  [ -f "$STATE_FILE" ] || return 0
  load_all
  local sig old_sig=""
  sig=$(current_sig)
  [ -f "$SIG_FILE" ] && old_sig=$(cat "$SIG_FILE" 2>/dev/null || true)

  if ! iptables -L XIAOCHA_IN -n >/dev/null 2>&1 || [ "$sig" != "$old_sig" ]; then
    sync_iptables
  else
    collect_counters
  fi

  local p lim used blk over changed=0
  for p in $ALL_PROTOS; do
    has_proto "$p" || continue
    eval "lim=\${LIMIT_${p}:-0}; used=\${USED_${p}:-0}; blk=\${BLOCKED_${p}:-0}"
    if [ "$lim" != "0" ] && [ -n "$lim" ]; then
      over=$(awk -v u="$used" -v l="$lim" 'BEGIN {print (u >= l * 1073741824) ? 1 : 0}')
      if [ "$over" = "1" ] && [ "$blk" != "1" ]; then
        eval "BLOCKED_${p}=1"; changed=1
      elif [ "$over" = "0" ] && [ "$blk" = "1" ]; then
        eval "BLOCKED_${p}=0"; changed=1
      fi
    elif [ "$blk" = "1" ]; then
      eval "BLOCKED_${p}=0"; changed=1
    fi
  done
  save_quota
  [ "$changed" = "1" ] && sync_iptables
}

show_table() {
  check_once
  load_all
  echo
  printf " %-3s %-16s %-7s %-12s %-12s %-10s
" "No." "Protocol" "Port" "Used (GB)" "Limit (GB)" "Status"
  echo " --------------------------------------------------------------------"
  local i=0 p port ub ugb lim ldisp blk st
  for p in $ALL_PROTOS; do
    i=$((i+1))
    port=$(proto_port "$p")
    eval "ub=\${USED_${p}:-0}; lim=\${LIMIT_${p}:-0}; blk=\${BLOCKED_${p}:-0}"
    ugb=$(awk -v b="$ub" 'BEGIN {printf "%.2f", b / 1073741824}')
    [ "$lim" = "0" ] && ldisp="Unlimited" || ldisp="${lim} GB"
    if ! has_proto "$p"; then st="Disabled"
    elif [ "$blk" = "1" ]; then st="BLOCKED"
    else st="Active"; fi
    printf " %-3d %-16s %-7s %-12s %-12s %-10s
" "$i" "$(proto_name "$p")" "${port:--}" "${ugb} GB" "$ldisp" "$st"
  done
}

pick_proto() {
  local n i=0 p
  printf "Select protocol number [1-8] (0 to go back): "
  read -r n || return 1
  case "$n" in ""|*[!0-9]*) echo "Invalid option"; return 1;; esac
  [ "$n" = "0" ] && return 1
  for p in $ALL_PROTOS; do
    i=$((i+1))
    [ "$i" = "$n" ] && { PICKED="$p"; return 0; }
  done
  echo "Invalid option"; return 1
}

menu() {
  [ -f "$STATE_FILE" ] || { echo "XiaoCha is not installed yet. Please install it first."; exit 1; }
  while :; do
    echo
    echo "========== 14) Traffic Limit (Per-Protocol GB) =========="
    show_table
    echo
    echo " 1) Set GB Limit for a Protocol (0 = Unlimited)"
    echo " 2) Reset Usage to 0 GB for a Protocol (Unblock)"
    echo " 3) Reset All Protocols Usage to 0 GB"
    echo " 4) Refresh Usage Now"
    echo " 0) Back to Main Menu"
    printf "Select an option: "
    read -r opt || exit 0
    case "$opt" in
      1)
        pick_proto || continue
        local p="$PICKED" name new_lim
        name=$(proto_name "$p")
        printf "Enter GB limit for %s (0 = Unlimited): " "$name"
        read -r new_lim || continue
        case "$new_lim" in ""|*[!0-9.]*) echo "Please enter a valid number"; continue;; esac
        awk -v v="$new_lim" 'BEGIN {exit !(v == 0)}' && new_lim="0"
        check_once; load_all
        eval "LIMIT_${p}="$new_lim""
        save_quota; check_once
        echo "Done: $name limit set to ${new_lim} GB."
        ;;
      2)
        pick_proto || continue
        local p="$PICKED" name
        name=$(proto_name "$p")
        check_once; load_all
        eval "USED_${p}=0; BLOCKED_${p}=0"
        save_quota; sync_iptables
        echo "Done: $name reset to 0.00 GB and port unblocked."
        ;;
      3)
        printf "Reset usage for ALL protocols to 0 GB? [y/N]: "
        read -r ans || continue
        case "${ans:-}" in y|Y) ;; *) continue;; esac
        check_once; load_all
        for p in $ALL_PROTOS; do eval "USED_${p}=0; BLOCKED_${p}=0"; done
        save_quota; sync_iptables
        echo "Done: All protocols reset to 0.00 GB."
        ;;
      4) check_once; echo "Done: Usage refreshed." ;;
      0) exit 0 ;;
      *) echo "Invalid option." ;;
    esac
  done
}

case "${1:-menu}" in
  daemon)
    while :; do check_once; sleep 15; done
    ;;
  *)
    menu
    ;;
esac
EOF
chmod +x /usr/local/bin/xc-quota.sh

cat << 'EOF' > /etc/systemd/system/xiaocha-quota.service
[Unit]
Description=XiaoCha Per-Protocol Traffic Limit Monitor
After=network-online.target xiaocha.service

[Service]
Type=simple
ExecStart=/usr/local/bin/xc-quota.sh daemon
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now xiaocha-quota.service >/dev/null 2>&1

for f in /usr/local/bin/xc ./xiaocha.sh; do
  if [ -f "$f" ] && ! grep -q "xc-quota.sh" "$f"; then
    sed -i 's|echo "13) Change Single Protocol Port"|echo "13) Change Single Protocol Port"
    echo "14) Traffic Limit (Per-Protocol GB)"|' "$f"
    sed -i 's|13) proto_port_menu ;;|13) proto_port_menu ;;
      14) /usr/local/bin/xc-quota.sh ;;|' "$f"
  fi
done

printf '[32mInstallation complete! Type "xc" and select option 14 to manage per-protocol GB limits.[0m
'
