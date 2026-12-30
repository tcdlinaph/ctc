#!/usr/bin/env bash
# XiaoCha 8-in-1 — Multi-Protocol Proxy Server One-Click Installer
# Core: Mihomo (Clash.Meta) single core, 8 inbound protocols
# Protocols: Hysteria2 / TUIC / VLESS-Reality / VMess-WS / AnyTLS / Shadowsocks-2022 / NaiveProxy / Sudoku v2
# Usage: bash xiaocha.sh            Open interactive menu
#        bash xiaocha.sh install    Non-interactive install (customizable via env vars, see README)
# Original implementation; protocol configs follow open standards and official Mihomo formats.
set -uo pipefail

XC_VERSION="1.3.0"
CORE_VERSION="${XC_CORE_VERSION:-v1.19.36}"   # Mihomo version; Naive/Sudoku v2 require >= v1.19.36
BASE_DIR="/etc/xiaocha"
BIN_DIR="/usr/local/bin"
CORE_BIN="$BIN_DIR/mihomo"
STATE_FILE="$BASE_DIR/state.env"
SERVER_YAML="$BASE_DIR/server.yaml"
CLIENT_YAML="$BASE_DIR/client.yaml"
LINKS_FILE="$BASE_DIR/links.txt"
SERVICE="xiaocha"
ARGO_SERVICE="xiaocha-argo"
SUB_SERVICE="xiaocha-sub"
SUB_ROOT="$BASE_DIR/subroot"
REALITY_SNI="${XC_REALITY_SNI:-www.microsoft.com}"
CERT_CN="${XC_CERT_CN:-www.bing.com}"

red()   { printf '\033[31m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[33m%s\033[0m\n' "$*"; }
info()  { printf '%s\n' "$*"; }
die()   { red "Error: $*"; exit 1; }

need_root() { [ "$(id -u)" = "0" ] || die "Please run as root (sudo bash xiaocha.sh)"; }

rand_port() { # Random port 10000-60000, avoiding ports already in use
  local p
  while :; do
    p=$(( (RANDOM % 50000) + 10000 ))
    ss -tuln 2>/dev/null | grep -q ":$p " || { echo "$p"; return; }
  done
}
rand_pass() { head -c 18 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 16; }
gen_uuid() {
  if [ -r /proc/sys/kernel/random/uuid ]; then cat /proc/sys/kernel/random/uuid;
  else python3 -c 'import uuid;print(uuid.uuid4())'; fi
}
b64() { printf '%s' "$1" | base64 -w0; }
urlenc() { printf '%s' "$1" | sed 's/:/%3A/g; s/@/%40/g; s/\//%2F/g; s/ /%20/g'; }

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *) die "Unsupported architecture: $(uname -m) (only x86_64 / arm64 supported)" ;;
  esac
}

install_deps() {
  local miss=""
  for c in curl openssl ss systemctl; do command -v "$c" >/dev/null 2>&1 || miss="$miss $c"; done
  [ -z "$miss" ] && return 0
  info "Installing dependencies:$miss"
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -y >/dev/null 2>&1 && apt-get install -y curl openssl iproute2 ca-certificates >/dev/null 2>&1
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y curl openssl iproute ca-certificates >/dev/null 2>&1
  elif command -v yum >/dev/null 2>&1; then
    yum install -y curl openssl iproute ca-certificates >/dev/null 2>&1
  fi
  for c in curl openssl; do command -v "$c" >/dev/null 2>&1 || die "Missing $c and automatic installation failed; please install manually and retry"; done
}

download_core() {
  local arch asset url tmp ver
  arch=$(detect_arch)
  asset="mihomo-linux-${arch}-${CORE_VERSION}.gz"
  url="https://github.com/MetaCubeX/mihomo/releases/download/${CORE_VERSION}/${asset}"
  tmp=$(mktemp -d)
  info "Downloading Mihomo core ${CORE_VERSION} (${arch}) ..."
  curl -fL --retry 3 -o "$tmp/core.gz" "$url" || die "Core download failed: $url"
  gzip -dc "$tmp/core.gz" > "$tmp/mihomo" || die "Core extraction failed"
  chmod +x "$tmp/mihomo"
  ver=$("$tmp/mihomo" -v 2>/dev/null | head -1)
  case "$ver" in
    *"${CORE_VERSION#v}"*) : ;;
    *) rm -rf "$tmp"; die "Core version check failed; expected ${CORE_VERSION}, got: $ver" ;;
  esac
  install -m 755 "$tmp/mihomo" "$CORE_BIN"
  rm -rf "$tmp"
  green "Core ready: $ver"
}

# ---------- State ----------
# state.env stores all credentials and ports (chmod 600, local only)
load_state() { [ -f "$STATE_FILE" ] && . "$STATE_FILE"; }
save_state() {
  mkdir -p "$BASE_DIR"; chmod 700 "$BASE_DIR"
  cat > "$STATE_FILE" <<EOF
UUID="$UUID"
PASSWORD="$PASSWORD"
SS_PASSWORD="$SS_PASSWORD"
REALITY_PRIVATE="$REALITY_PRIVATE"
REALITY_PUBLIC="$REALITY_PUBLIC"
SHORT_ID="$SHORT_ID"
SUDOKU_SERVER_KEY="$SUDOKU_SERVER_KEY"
SUDOKU_SERVER_PUB="$SUDOKU_SERVER_PUB"
SUDOKU_USER_CRED="$SUDOKU_USER_CRED"
SUDOKU_CLIENT_KEY="$SUDOKU_CLIENT_KEY"
WS_PATH="$WS_PATH"
DOMAIN="${DOMAIN:-}"
ARGO="${ARGO:-0}"
ARGO_DOMAIN="${ARGO_DOMAIN:-}"
PROTOCOLS="$PROTOCOLS"
PORT_HY2="$PORT_HY2"
PORT_TUIC="$PORT_TUIC"
PORT_VLESS="$PORT_VLESS"
PORT_VMESS="$PORT_VMESS"
PORT_ANYTLS="$PORT_ANYTLS"
PORT_SS="$PORT_SS"
PORT_NAIVE="$PORT_NAIVE"
PORT_SUDOKU="$PORT_SUDOKU"
SUB_PORT="${SUB_PORT:-}"
SUB_TOKEN="${SUB_TOKEN:-}"
EOF
  chmod 600 "$STATE_FILE"
}
has_proto() { case ",$PROTOCOLS," in *",$1,"*) return 0;; *) return 1;; esac; }

gen_secrets() {
  UUID=$(gen_uuid)
  PASSWORD=$(rand_pass)
  SS_PASSWORD=$(head -c 16 /dev/urandom | base64 -w0)
  WS_PATH="/xc-$(rand_pass | head -c 8)"
  SHORT_ID=$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')
  local out
  out=$("$CORE_BIN" generate reality-keypair)
  REALITY_PRIVATE=$(printf '%s\n' "$out" | awk -F': ' '/PrivateKey/{print $2}')
  REALITY_PUBLIC=$(printf '%s\n' "$out" | awk -F': ' '/PublicKey/{print $2}')
  out=$("$CORE_BIN" generate sudoku-v2-keypair)
  SUDOKU_SERVER_KEY=$(printf '%s\n' "$out" | awk -F': ' '/^PrivateKey/{print $2}')
  SUDOKU_SERVER_PUB=$(printf '%s\n' "$out" | awk -F': ' '/^PublicKey/{print $2}')
  out=$("$CORE_BIN" generate sudoku-v2-user)
  SUDOKU_CLIENT_KEY=$(printf '%s\n' "$out" | awk -F': ' '/^PrivateKey/{print $2}')
  SUDOKU_USER_CRED=$(printf '%s\n' "$out" | awk -F': ' '/^Credential/{print $2}')
  [ -n "$REALITY_PRIVATE" ] && [ -n "$SUDOKU_SERVER_KEY" ] || die "Key generation failed; core version may be too old (requires >= v1.19.36)"
}

gen_ports() {
  PORT_HY2=$(rand_port); PORT_TUIC=$(rand_port); PORT_VLESS=$(rand_port)
  PORT_VMESS=$(rand_port); PORT_ANYTLS=$(rand_port); PORT_SS=$(rand_port)
  PORT_NAIVE=$(rand_port); PORT_SUDOKU=$(rand_port)
}

# ---------- Certificates ----------
# No domain: Self-signed cert (CN=CERT_CN, 365 days; >398 days is rejected by Chromium-based clients)
# With domain: certbot issues a valid Let's Encrypt cert (required for NaiveProxy)
setup_cert() {
  CERT_FILE="$BASE_DIR/cert.pem"; KEY_FILE="$BASE_DIR/key.pem"; CERT_SNI="$CERT_CN"; SKIP_VERIFY="true"
  if [ -n "${DOMAIN:-}" ]; then
    if request_acme_cert "$DOMAIN"; then
      CERT_SNI="$DOMAIN"; SKIP_VERIFY="false"
      green "Domain certificate ready: $DOMAIN"
      return 0
    fi
    yellow "Domain certificate request failed, falling back to self-signed cert; NaiveProxy will be disabled (requires valid cert)"
    DOMAIN=""
  fi
  if [ ! -f "$CERT_FILE" ]; then
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
      -keyout "$KEY_FILE" -out "$CERT_FILE" -days 365 -nodes \
      -subj "/CN=$CERT_CN" >/dev/null 2>&1 || die "Self-signed certificate generation failed"
    chmod 600 "$KEY_FILE"
  fi
}

request_acme_cert() {
  local domain="$1"
  command -v certbot >/dev/null 2>&1 || {
    if command -v apt-get >/dev/null 2>&1; then apt-get install -y certbot >/dev/null 2>&1;
    elif command -v dnf >/dev/null 2>&1; then dnf install -y certbot >/dev/null 2>&1; fi
  }
  command -v certbot >/dev/null 2>&1 || { yellow "certbot not found, cannot auto-request certificate"; return 1; }
  info "Requesting Let's Encrypt certificate for $domain (domain must point to this server, port 80 must be free)..."
  certbot certonly --standalone --non-interactive --agree-tos \
    --register-unsafely-without-email -d "$domain" >/dev/null 2>&1 || return 1
  cp "/etc/letsencrypt/live/$domain/fullchain.pem" "$BASE_DIR/cert.pem"
  cp "/etc/letsencrypt/live/$domain/privkey.pem" "$BASE_DIR/key.pem"
  chmod 600 "$BASE_DIR/key.pem"
  # Auto-sync and restart service after renewal
  mkdir -p /etc/letsencrypt/renewal-hooks/deploy
  cat > /etc/letsencrypt/renewal-hooks/deploy/xiaocha.sh <<EOF
#!/bin/sh
cp "/etc/letsencrypt/live/$domain/fullchain.pem" "$BASE_DIR/cert.pem"
cp "/etc/letsencrypt/live/$domain/privkey.pem" "$BASE_DIR/key.pem"
chmod 600 "$BASE_DIR/key.pem"
systemctl restart $SERVICE 2>/dev/null || true
EOF
  chmod +x /etc/letsencrypt/renewal-hooks/deploy/xiaocha.sh
  return 0
}

# ---------- Config Generation ----------
gen_server_yaml() {
  {
    echo "mode: rule"
    echo "log-level: info"
    echo "listeners:"
    if has_proto hy2; then cat <<EOF
  - name: hy2-in
    type: hysteria2
    listen: 0.0.0.0
    port: $PORT_HY2
    users:
      xiaocha: $PASSWORD
    certificate: $BASE_DIR/cert.pem
    private-key: $BASE_DIR/key.pem
EOF
    fi
    if has_proto tuic; then cat <<EOF
  - name: tuic-in
    type: tuic
    listen: 0.0.0.0
    port: $PORT_TUIC
    users:
      $UUID: $PASSWORD
    certificate: $BASE_DIR/cert.pem
    private-key: $BASE_DIR/key.pem
    congestion-controller: bbr
EOF
    fi
    if has_proto vless; then cat <<EOF
  - name: vless-in
    type: vless
    listen: 0.0.0.0
    port: $PORT_VLESS
    users:
      - uuid: $UUID
        flow: xtls-rprx-vision
    reality-config:
      dest: $REALITY_SNI:443
      private-key: $REALITY_PRIVATE
      short-id: ["$SHORT_ID"]
      server-names: [$REALITY_SNI]
EOF
    fi
    if has_proto vmess; then cat <<EOF
  - name: vmess-in
    type: vmess
    listen: 0.0.0.0
    port: $PORT_VMESS
    users:
      - uuid: $UUID
    ws-path: $WS_PATH
EOF
    fi
    if has_proto anytls; then cat <<EOF
  - name: anytls-in
    type: anytls
    listen: 0.0.0.0
    port: $PORT_ANYTLS
    users:
      xiaocha: $PASSWORD
    certificate: $BASE_DIR/cert.pem
    private-key: $BASE_DIR/key.pem
EOF
    fi
    if has_proto ss; then cat <<EOF
  - name: ss-in
    type: shadowsocks
    listen: 0.0.0.0
    port: $PORT_SS
    cipher: 2022-blake3-aes-128-gcm
    password: "$SS_PASSWORD"
    udp: true
EOF
    fi
    if has_proto naive; then cat <<EOF
  - name: naive-in
    type: naive
    listen: 0.0.0.0
    port: $PORT_NAIVE
    users:
      - username: xiaocha
        password: $PASSWORD
    network: [tcp, udp]
    certificate: $BASE_DIR/cert.pem
    private-key: $BASE_DIR/key.pem
EOF
    fi
    if has_proto sudoku; then cat <<EOF
  - name: sudoku-in
    type: sudoku
    listen: 0.0.0.0
    port: $PORT_SUDOKU
    key: "$SUDOKU_SERVER_KEY"
    users:
      - key: "$SUDOKU_USER_CRED"
EOF
    fi
    echo "proxies: []"
    echo "proxy-groups: []"
    echo "rules:"
    echo "  - MATCH,DIRECT"
  } > "$SERVER_YAML"
  chmod 600 "$SERVER_YAML"
}

public_ip() {
  local ip
  ip=$(curl -s4 --max-time 5 https://api.ipify.org 2>/dev/null)
  [ -n "$ip" ] || ip=$(curl -s4 --max-time 5 https://ifconfig.me 2>/dev/null)
  [ -n "$ip" ] || ip=$(hostname -I 2>/dev/null | awk '{print $1}')
  echo "${ip:-YOUR_SERVER_IP}"
}

gen_client_yaml() {
  local ip="$1" names=""
  {
    echo "# XiaoCha 8-in-1 Client Config (Mihomo / Clash.Meta core >= v1.19.36)"
    echo "mixed-port: 7890"
    echo "mode: rule"
    echo "proxies:"
    if has_proto hy2; then names="$names, Hysteria2"; cat <<EOF
  - {name: Hysteria2, type: hysteria2, server: $ip, port: $PORT_HY2, password: "$PASSWORD", sni: $CERT_SNI, skip-cert-verify: $SKIP_VERIFY, alpn: [h3]}
EOF
    fi
    if has_proto tuic; then names="$names, TUIC"; cat <<EOF
  - {name: TUIC, type: tuic, server: $ip, port: $PORT_TUIC, uuid: $UUID, password: $PASSWORD, sni: $CERT_SNI, skip-cert-verify: $SKIP_VERIFY, congestion-controller: bbr, udp-relay-mode: native, alpn: [h3]}
EOF
    fi
    if has_proto vless; then names="$names, VLESS-Reality"; cat <<EOF
  - {name: VLESS-Reality, type: vless, server: $ip, port: $PORT_VLESS, uuid: $UUID, network: tcp, tls: true, udp: true, flow: xtls-rprx-vision, servername: $REALITY_SNI, reality-opts: {public-key: $REALITY_PUBLIC, short-id: "$SHORT_ID"}, client-fingerprint: chrome}
EOF
    fi
    if has_proto vmess; then names="$names, VMess-WS"; cat <<EOF
  - {name: VMess-WS, type: vmess, server: $ip, port: $PORT_VMESS, uuid: $UUID, alterId: 0, cipher: auto, network: ws, ws-opts: {path: $WS_PATH}}
EOF
    fi
    if [ "${ARGO:-0}" = "1" ] && [ -n "${ARGO_DOMAIN:-}" ] && has_proto vmess; then names="$names, Argo-Tunnel"; cat <<EOF
  - {name: Argo-Tunnel, type: vmess, server: $ARGO_DOMAIN, port: 443, uuid: $UUID, alterId: 0, cipher: auto, tls: true, servername: $ARGO_DOMAIN, network: ws, ws-opts: {path: $WS_PATH, headers: {Host: $ARGO_DOMAIN}}}
EOF
    fi
    if has_proto anytls; then names="$names, AnyTLS"; cat <<EOF
  - {name: AnyTLS, type: anytls, server: $ip, port: $PORT_ANYTLS, password: $PASSWORD, sni: $CERT_SNI, skip-cert-verify: $SKIP_VERIFY}
EOF
    fi
    if has_proto ss; then names="$names, Shadowsocks2022"; cat <<EOF
  - {name: Shadowsocks2022, type: ss, server: $ip, port: $PORT_SS, cipher: 2022-blake3-aes-128-gcm, password: "$SS_PASSWORD", udp: true}
EOF
    fi
    if has_proto naive; then names="$names, Naive"; cat <<EOF
  - {name: Naive, type: naive, server: $DOMAIN, port: $PORT_NAIVE, username: xiaocha, password: $PASSWORD, sni: $DOMAIN, network: tcp}
  - {name: Naive-H3, type: naive, server: $DOMAIN, port: $PORT_NAIVE, username: xiaocha, password: $PASSWORD, sni: $DOMAIN, network: udp}
EOF
      names="$names, Naive-H3"
    fi
    if has_proto sudoku; then names="$names, SudokuV2"; cat <<EOF
  - name: SudokuV2
    type: sudoku
    server: $ip
    port: $PORT_SUDOKU
    key: "$SUDOKU_CLIENT_KEY"
    server-key: "$SUDOKU_SERVER_PUB"
EOF
    fi
    echo "proxy-groups:"
    echo "  - {name: XiaoCha, type: select, proxies: [${names#, }]}"
    echo "rules:"
    echo "  - MATCH,XiaoCha"
  } > "$CLIENT_YAML"
  chmod 600 "$CLIENT_YAML"
}

gen_links() {
  local ip="$1" insecure=0
  [ "$SKIP_VERIFY" = "true" ] && insecure=1
  : > "$LINKS_FILE"
  if has_proto hy2; then
    echo "hysteria2://$PASSWORD@$ip:$PORT_HY2?sni=$CERT_SNI&insecure=$insecure&alpn=h3#Hysteria2" >> "$LINKS_FILE"
  fi
  if has_proto tuic; then
    echo "tuic://$UUID:$PASSWORD@$ip:$PORT_TUIC?sni=$CERT_SNI&congestion_control=bbr&udp_relay_mode=native&allow_insecure=$insecure&alpn=h3#TUIC" >> "$LINKS_FILE"
  fi
  if has_proto vless; then
    echo "vless://$UUID@$ip:$PORT_VLESS?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$REALITY_SNI&fp=chrome&pbk=$REALITY_PUBLIC&sid=$SHORT_ID&type=tcp#VLESS-Reality" >> "$LINKS_FILE"
  fi
  if has_proto vmess; then
    local vmess_json="{\"v\":\"2\",\"ps\":\"VMess-WS\",\"add\":\"$ip\",\"port\":\"$PORT_VMESS\",\"id\":\"$UUID\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"\",\"path\":\"$WS_PATH\",\"tls\":\"\"}"
    echo "vmess://$(b64 "$vmess_json")" >> "$LINKS_FILE"
    if [ "${ARGO:-0}" = "1" ] && [ -n "${ARGO_DOMAIN:-}" ]; then
      vmess_json="{\"v\":\"2\",\"ps\":\"Argo-Tunnel\",\"add\":\"$ARGO_DOMAIN\",\"port\":\"443\",\"id\":\"$UUID\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"$ARGO_DOMAIN\",\"path\":\"$WS_PATH\",\"tls\":\"tls\",\"sni\":\"$ARGO_DOMAIN\"}"
      echo "vmess://$(b64 "$vmess_json")" >> "$LINKS_FILE"
    fi
  fi
  if has_proto anytls; then
    echo "anytls://$PASSWORD@$ip:$PORT_ANYTLS?sni=$CERT_SNI&insecure=$insecure#AnyTLS" >> "$LINKS_FILE"
  fi
  if has_proto ss; then
    echo "ss://$(b64 "2022-blake3-aes-128-gcm:$SS_PASSWORD")@$ip:$PORT_SS#Shadowsocks2022" >> "$LINKS_FILE"
  fi
  # Naive / Sudoku v2 have no universal share URI standard; provided in client.yaml only
  chmod 600 "$LINKS_FILE"
}

setup_sub() {
  # HTTP subscription server: random port + UUID path, serving aggregated txt & Clash YAML
  [ -n "${SUB_TOKEN:-}" ] || SUB_TOKEN=$(gen_uuid)
  [ -n "${SUB_PORT:-}" ] || SUB_PORT=$(rand_port)
  mkdir -p "$SUB_ROOT/$SUB_TOKEN"
  b64 "$(cat "$LINKS_FILE")" > "$SUB_ROOT/$SUB_TOKEN/xcsub.txt"
  cp "$CLIENT_YAML" "$SUB_ROOT/$SUB_TOKEN/clash.yaml"
  chmod -R 700 "$SUB_ROOT"
  save_state
  cat > "/etc/systemd/system/$SUB_SERVICE.service" <<EOF
[Unit]
Description=XiaoCha subscription server
After=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 -m http.server $SUB_PORT --directory $SUB_ROOT --bind 0.0.0.0
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable "$SUB_SERVICE" >/dev/null 2>&1
  systemctl restart "$SUB_SERVICE" >/dev/null 2>&1 || true
}

show_nodes() {
  load_state
  [ -f "$STATE_FILE" ] || die "Not installed yet; please run installation first"
  # Derive certificate state
  CERT_SNI="$CERT_CN"; SKIP_VERIFY="true"
  if [ -n "${DOMAIN:-}" ]; then CERT_SNI="$DOMAIN"; SKIP_VERIFY="false"; fi
  local ip; ip=$(public_ip)
  gen_client_yaml "$ip"; gen_links "$ip"; setup_sub
  echo "=================================================="
  green "XiaoCha 8-in-1 Node Info (Server: $ip)"
  echo "=================================================="
  info "[Share Links] (Naive / Sudoku v2 have no universal URI format; see YAML below)"
  cat "$LINKS_FILE"
  echo
  info "[Subscription URLs] (Paste into your client's subscription URL field for auto-updates)"
  green "Aggregated Sub: http://$ip:$SUB_PORT/$SUB_TOKEN/xcsub.txt"
  green "Clash Sub:      http://$ip:$SUB_PORT/$SUB_TOKEN/clash.yaml"
  echo
  info "[Aggregated Sub Base64] (Copy the entire string to import into supported clients)"
  b64 "$(cat "$LINKS_FILE")"; echo
  echo
  info "[Clash/Mihomo Client Config] Saved to: $CLIENT_YAML"
  info "  Includes all protocols (including Naive / Sudoku v2), requires core >= v1.19.36"
  echo
  yellow "Warning: These links contain all credentials—do not share publicly! Remember to open the ports in your cloud provider's security group (see Menu -> Firewall)."
}

# ---------- Service ----------
write_service() {
  cat > "/etc/systemd/system/$SERVICE.service" <<EOF
[Unit]
Description=XiaoCha 8-in-1 proxy (Mihomo core)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=$CORE_BIN -d $BASE_DIR -f $SERVER_YAML
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable "$SERVICE" >/dev/null 2>&1
}

apply_config() {
  gen_server_yaml
  if ! "$CORE_BIN" -t -d "$BASE_DIR" -f "$SERVER_YAML" >/dev/null 2>&1; then
    "$CORE_BIN" -t -d "$BASE_DIR" -f "$SERVER_YAML"
    die "Config validation failed, aborted (service not restarted)"
  fi
  write_service
  systemctl restart "$SERVICE"
  sleep 1
  systemctl is-active --quiet "$SERVICE" || { journalctl -u "$SERVICE" -n 20 --no-pager; die "Service failed to start, see logs above"; }
}

# ---------- Argo Quick Tunnel ----------
setup_argo() {
  local arch url
  arch=$(detect_arch)
  if [ ! -x "$BIN_DIR/cloudflared" ]; then
    url="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${arch}"
    info "Downloading cloudflared ..."
    curl -fL --retry 3 -o "$BIN_DIR/cloudflared" "$url" || { yellow "cloudflared download failed, skipping Argo"; ARGO=0; return; }
    chmod +x "$BIN_DIR/cloudflared"
  fi
  cat > "/etc/systemd/system/$ARGO_SERVICE.service" <<EOF
[Unit]
Description=XiaoCha Argo quick tunnel
After=network-online.target $SERVICE.service
Wants=network-online.target

[Service]
Type=simple
ExecStart=$BIN_DIR/cloudflared tunnel --no-autoupdate --url http://127.0.0.1:$PORT_VMESS
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable "$ARGO_SERVICE" >/dev/null 2>&1
  systemctl restart "$ARGO_SERVICE"
  info "Waiting for Argo temporary domain assignment (up to 30 seconds)..."
  local i
  for i in $(seq 1 15); do
    sleep 2
    ARGO_DOMAIN=$(journalctl -u "$ARGO_SERVICE" -n 50 --no-pager 2>/dev/null \
      | grep -oE '[a-z0-9-]+\.trycloudflare\.com' | tail -1)
    [ -n "$ARGO_DOMAIN" ] && break
  done
  if [ -n "$ARGO_DOMAIN" ]; then green "Argo temporary domain: $ARGO_DOMAIN";
  else yellow "Argo domain not obtained yet; it will auto-refresh later when viewing nodes in the menu"; fi
}

refresh_argo_domain() {
  [ "${ARGO:-0}" = "1" ] || return 0
  local d
  d=$(journalctl -u "$ARGO_SERVICE" -n 100 --no-pager 2>/dev/null \
    | grep -oE '[a-z0-9-]+\.trycloudflare\.com' | tail -1)
  if [ -n "$d" ] && [ "$d" != "${ARGO_DOMAIN:-}" ]; then
    ARGO_DOMAIN="$d"; save_state
  fi
}

# ---------- Firewall (Hint/Optional, never disables firewall automatically) ----------
firewall_hint() {
  load_state
  echo "Ports to allow (Cloud Provider Security Group + OS Firewall):"
  has_proto hy2    && echo "  UDP $PORT_HY2  Hysteria2"
  has_proto tuic   && echo "  UDP $PORT_TUIC  TUIC"
  has_proto vless  && echo "  TCP $PORT_VLESS  VLESS-Reality"
  has_proto vmess  && echo "  TCP $PORT_VMESS  VMess-WS"
  has_proto anytls && echo "  TCP $PORT_ANYTLS  AnyTLS"
  has_proto ss     && echo "  TCP+UDP $PORT_SS  Shadowsocks-2022"
  has_proto naive  && echo "  TCP+UDP $PORT_NAIVE  NaiveProxy"
  has_proto sudoku && echo "  TCP+UDP $PORT_SUDOKU  Sudoku v2"
  [ -n "${SUB_PORT:-}" ] && echo "  TCP $SUB_PORT  Subscription Server"
  echo "Argo Tunnel does not require open inbound ports (uses outbound connection)."
}

firewall_open() {
  load_state
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
    has_proto hy2    && ufw allow "$PORT_HY2/udp" >/dev/null
    has_proto tuic   && ufw allow "$PORT_TUIC/udp" >/dev/null
    has_proto vless  && ufw allow "$PORT_VLESS/tcp" >/dev/null
    has_proto vmess  && ufw allow "$PORT_VMESS/tcp" >/dev/null
    has_proto anytls && ufw allow "$PORT_ANYTLS/tcp" >/dev/null
    has_proto ss     && { ufw allow "$PORT_SS/tcp" >/dev/null; ufw allow "$PORT_SS/udp" >/dev/null; }
    has_proto naive  && { ufw allow "$PORT_NAIVE/tcp" >/dev/null; ufw allow "$PORT_NAIVE/udp" >/dev/null; }
    has_proto sudoku && { ufw allow "$PORT_SUDOKU/tcp" >/dev/null; ufw allow "$PORT_SUDOKU/udp" >/dev/null; }
    green "ufw allowed the ports above (still need to open them in your cloud provider's security group)"
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    has_proto hy2    && firewall-cmd --permanent --add-port="$PORT_HY2/udp" >/dev/null
    has_proto tuic   && firewall-cmd --permanent --add-port="$PORT_TUIC/udp" >/dev/null
    has_proto vless  && firewall-cmd --permanent --add-port="$PORT_VLESS/tcp" >/dev/null
    has_proto vmess  && firewall-cmd --permanent --add-port="$PORT_VMESS/tcp" >/dev/null
    has_proto anytls && firewall-cmd --permanent --add-port="$PORT_ANYTLS/tcp" >/dev/null
    has_proto ss     && { firewall-cmd --permanent --add-port="$PORT_SS/tcp" >/dev/null; firewall-cmd --permanent --add-port="$PORT_SS/udp" >/dev/null; }
    has_proto naive  && { firewall-cmd --permanent --add-port="$PORT_NAIVE/tcp" >/dev/null; firewall-cmd --permanent --add-port="$PORT_NAIVE/udp" >/dev/null; }
    has_proto sudoku && { firewall-cmd --permanent --add-port="$PORT_SUDOKU/tcp" >/dev/null; firewall-cmd --permanent --add-port="$PORT_SUDOKU/udp" >/dev/null; }
    firewall-cmd --reload >/dev/null
    green "firewalld allowed the ports above (still need to open them in your cloud provider's security group)"
  else
    yellow "No active ufw/firewalld detected; OS firewall needs no changes. Don't forget your cloud provider's security group!"
  fi
}

# ---------- Installation ----------
do_install() {
  need_root
  install_deps
  # Protocol selection: comma-separated XC_PROTOCOLS env var, defaults to all (naive auto-skipped without domain)
  PROTOCOLS="${XC_PROTOCOLS:-hy2,tuic,vless,vmess,anytls,ss,naive,sudoku}"
  DOMAIN="${XC_DOMAIN:-}"
  ARGO="${XC_ARGO:-0}"
  if [ -t 0 ] && [ -z "${XC_NONINTERACTIVE:-}" ]; then
    echo "XiaoCha 8-in-1 v$XC_VERSION — Press Enter for default installation (all 8 protocols)"
    printf 'Domain (optional, required for Naive; press Enter to skip Naive): '
    read -r input_domain || true
    [ -n "${input_domain:-}" ] && DOMAIN="$input_domain"
    printf 'Enable Argo Quick Tunnel? Backup option if IP gets blocked [y/N]: '
    read -r input_argo || true
    case "${input_argo:-}" in y|Y) ARGO=1;; esac
  fi
  mkdir -p "$BASE_DIR"; chmod 700 "$BASE_DIR"
  download_core
  gen_secrets
  gen_ports
  setup_cert
  if has_proto naive && [ -z "${DOMAIN:-}" ]; then
    yellow "No domain/valid cert provided; skipping NaiveProxy (remaining 7 protocols active)"
    PROTOCOLS=$(echo "$PROTOCOLS" | sed 's/naive,//; s/,naive//; s/^naive$//')
  fi
  ARGO_DOMAIN=""
  save_state
  apply_config
  [ "$ARGO" = "1" ] && { setup_argo; save_state; }
  # Install shortcut command 'xc' (if run via curl pipe, $0 is not a real file, so fetch from GitHub)
  if [ -f "$0" ] && head -1 "$0" 2>/dev/null | grep -q '^#!'; then
    install -m 755 "$0" "$BIN_DIR/xc" 2>/dev/null || true
  fi
  if [ ! -s "$BIN_DIR/xc" ]; then
    curl -fsSL "https://raw.githubusercontent.com/salvager2019/xiaocha-sbx/main/xiaocha.sh" -o "$BIN_DIR/xc" 2>/dev/null && chmod 755 "$BIN_DIR/xc" || true
  fi
  green "Installation complete! Type 'xc' anytime to open the management menu."
  firewall_hint
  echo
  show_nodes
}

do_uninstall() {
  need_root
  printf 'Confirm uninstalling XiaoCha 8-in-1? This will remove all services, configs, and credentials [y/N]: '
  read -r ans || true
  case "${ans:-}" in y|Y) ;; *) echo "Cancelled"; return;; esac
  systemctl disable --now "$SERVICE" "$ARGO_SERVICE" "$SUB_SERVICE" >/dev/null 2>&1
  rm -f "/etc/systemd/system/$SERVICE.service" "/etc/systemd/system/$ARGO_SERVICE.service" "/etc/systemd/system/$SUB_SERVICE.service"
  systemctl daemon-reload
  rm -rf "$BASE_DIR"
  rm -f "$BIN_DIR/xc"
  yellow "Uninstalled. Core $CORE_BIN and cloudflared were kept; to remove them run: rm $CORE_BIN $BIN_DIR/cloudflared"
}

# ---------- BBR Acceleration ----------
bbr_status() {
  echo "Current congestion control: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)"
  echo "Current qdisc algorithm:    $(sysctl -n net.core.default_qdisc 2>/dev/null)"
  echo "Available algorithms:       $(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null)"
  echo "Kernel version:             $(uname -r)"
}
bbr_apply() { # $1=algorithm name
  local algo="$1"
  modprobe tcp_bbr 2>/dev/null || true
  if ! sysctl -n net.ipv4.tcp_available_congestion_control | grep -qw "$algo"; then
    yellow "Current kernel does not support $algo (Available: $(sysctl -n net.ipv4.tcp_available_congestion_control))"
    return 1
  fi
  cat > /etc/sysctl.d/99-xiaocha-bbr.conf <<EOF
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=$algo
net.ipv4.tcp_fastopen=3
EOF
  sysctl --system >/dev/null 2>&1
  if [ "$(sysctl -n net.ipv4.tcp_congestion_control)" = "$algo" ]; then
    green "Enabled $algo + fq acceleration (persists after reboot)"
  else
    yellow "Setting did not take effect, current: $(sysctl -n net.ipv4.tcp_congestion_control)"
  fi
}
bbr_menu() {
  while :; do
    echo
    echo "----- BBR Acceleration -----"
    bbr_status
    echo " 1) Enable BBR (Recommended, kernel 4.9+)"
    echo " 2) Enable BBR2 (Requires kernel support)"
    echo " 3) Disable acceleration (Restore cubic)"
    echo " 0) Back"
    printf 'Select an option: '; read -r c || return
    case "$c" in
      1) bbr_apply bbr ;;
      2) bbr_apply bbr2 ;;
      3) rm -f /etc/sysctl.d/99-xiaocha-bbr.conf
         sysctl -w net.ipv4.tcp_congestion_control=cubic >/dev/null 2>&1
         sysctl -w net.core.default_qdisc=fq_codel >/dev/null 2>&1
         green "Restored cubic" ;;
      0) return ;;
      *) yellow "Invalid option" ;;
    esac
  done
}

# ---------- Protocol Management (Remove/Restore/Change Single Port, added in v1.3.0) ----------
ALL_PROTOS="hy2 tuic vless vmess anytls ss naive sudoku"
proto_name() {
  case "$1" in
    hy2) echo "Hysteria2";; tuic) echo "TUIC";; vless) echo "VLESS-Reality";;
    vmess) echo "VMess-WS";; anytls) echo "AnyTLS";; ss) echo "Shadowsocks2022";;
    naive) echo "NaiveProxy";; sudoku) echo "Sudoku v2";; *) echo "$1";;
  esac
}
proto_port_var() {
  case "$1" in
    hy2) echo PORT_HY2;; tuic) echo PORT_TUIC;; vless) echo PORT_VLESS;;
    vmess) echo PORT_VMESS;; anytls) echo PORT_ANYTLS;; ss) echo PORT_SS;;
    naive) echo PORT_NAIVE;; sudoku) echo PORT_SUDOKU;;
  esac
}
proto_port() { local v; v=$(proto_port_var "$1"); echo "${!v:-}"; }
set_proto_port() { local v; v=$(proto_port_var "$1"); printf -v "$v" '%s' "$2"; }
proto_count() { local n=0 p; for p in $ALL_PROTOS; do has_proto "$p" && n=$((n+1)); done; echo "$n"; }
remove_proto() { # Remove from PROTOCOLS (ports/credentials stay in state for easy restoration)
  local out="" p
  for p in $ALL_PROTOS; do
    [ "$p" = "$1" ] && continue
    has_proto "$p" && out="${out:+$out,}$p"
  done
  PROTOCOLS="$out"
}
add_proto() { # Re-insert in fixed order
  local out="" p
  for p in $ALL_PROTOS; do
    if [ "$p" = "$1" ] || has_proto "$p"; then out="${out:+$out,}$p"; fi
  done
  PROTOCOLS="$out"
}
# Soft apply: returns 1 on validation failure instead of exiting, allowing rollback
apply_config_soft() {
  gen_server_yaml
  "$CORE_BIN" -t -d "$BASE_DIR" -f "$SERVER_YAML" >/dev/null 2>&1 || return 1
  write_service
  systemctl restart "$SERVICE" >/dev/null 2>&1
  sleep 1
  systemctl is-active --quiet "$SERVICE"
}
# Snapshot/Rollback: protocol list + all ports + Argo status
snapshot_state() {
  SNAP_PROTOCOLS="$PROTOCOLS"; SNAP_ARGO="${ARGO:-0}"; SNAP_ARGO_DOMAIN="${ARGO_DOMAIN:-}"
  local p; for p in $ALL_PROTOS; do printf -v "SNAP_PORT_$p" '%s' "$(proto_port "$p")"; done
}
rollback_state() {
  PROTOCOLS="$SNAP_PROTOCOLS"; ARGO="$SNAP_ARGO"; ARGO_DOMAIN="$SNAP_ARGO_DOMAIN"
  local p v; for p in $ALL_PROTOS; do v="SNAP_PORT_$p"; set_proto_port "$p" "${!v}"; done
  save_state; gen_server_yaml
  systemctl restart "$SERVICE" >/dev/null 2>&1 || true
  [ "${ARGO:-0}" = "1" ] && setup_argo >/dev/null 2>&1
  save_state
}
list_protos() { # $1=all shows both enabled and disabled; otherwise only enabled
  local i=0 p mark
  for p in $ALL_PROTOS; do
    i=$((i+1))
    if has_proto "$p"; then mark="Enabled"
    elif [ "${1:-}" = "all" ]; then mark="Disabled"
    else continue; fi
    printf ' %d) %-16s %-8s  Port %s\n' "$i" "$(proto_name "$p")" "$mark" "$(proto_port "$p")"
  done
}
pick_proto() { # $1=all|enabled; sets PICKED, returns 1 on cancel
  local n i=0 p
  printf 'Select protocol number (0 to go back): '; read -r n || return 1
  case "$n" in ''|*[!0-9]*) yellow "Invalid option"; return 1;; esac
  [ "$n" = "0" ] && return 1
  for p in $ALL_PROTOS; do
    i=$((i+1))
    if [ "$i" = "$n" ]; then
      if [ "${1:-}" != "all" ] && ! has_proto "$p"; then yellow "$(proto_name "$p") is not enabled"; return 1; fi
      PICKED="$p"; return 0
    fi
  done
  yellow "Invalid option"; return 1
}
proto_manage_menu() {
  load_state
  [ -f "$STATE_FILE" ] || { yellow "Not installed yet; please run installation first"; return; }
  while :; do
    echo
    echo "----- Protocol Management (Disable / Restore) -----"
    echo "Disabling keeps ports & credentials saved; restore anytime and subscriptions update automatically."
    list_protos all
    pick_proto all || return
    local p="$PICKED" name; name=$(proto_name "$p")
    if has_proto "$p"; then
      if [ "$(proto_count)" -le 1 ]; then yellow "Cannot disable the last active protocol (use Uninstall to stop all)"; continue; fi
      printf 'Confirm disabling %s? Node will be removed upon client subscription update [y/N]: ' "$name"
      read -r ans || continue
      case "${ans:-}" in y|Y) ;; *) echo "Cancelled"; continue;; esac
      snapshot_state
      remove_proto "$p"
      if [ "$p" = "vmess" ] && [ "${ARGO:-0}" = "1" ]; then
        yellow "Argo Tunnel depends on VMess-WS; disabling Argo as well"
        ARGO=0; ARGO_DOMAIN=""
        systemctl disable --now "$ARGO_SERVICE" >/dev/null 2>&1
      fi
      save_state
      if apply_config_soft; then green "$name disabled"; show_nodes
      else red "Config validation/startup failed; rolled back to previous state"; rollback_state; fi
    else
      if [ "$p" = "naive" ] && [ -z "${DOMAIN:-}" ]; then
        yellow "NaiveProxy requires a real domain + valid cert; cannot restore without domain (reinstall with a domain to enable)"
        continue
      fi
      printf 'Restore %s (Port %s)? [y/N]: ' "$name" "$(proto_port "$p")"
      read -r ans || continue
      case "${ans:-}" in y|Y) ;; *) echo "Cancelled"; continue;; esac
      snapshot_state
      add_proto "$p"; save_state
      if apply_config_soft; then green "$name restored"; show_nodes
      else red "Config validation/startup failed; rolled back to previous state"; rollback_state; fi
    fi
    load_state
  done
}
valid_new_port() { # $1=protocol $2=new port; validates range, conflicts, and system usage
  local p="$1" port="$2" q
  case "$port" in ''|*[!0-9]*) yellow "Port must be a number"; return 1;; esac
  if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then yellow "Port must be between 1 and 65535"; return 1; fi
  if [ "$port" = "$(proto_port "$p")" ]; then yellow "Same as current port; no change needed"; return 1; fi
  for q in $ALL_PROTOS; do
    if [ "$q" != "$p" ] && has_proto "$q" && [ "$port" = "$(proto_port "$q")" ]; then
      yellow "Port $port is already used by $(proto_name "$q")"; return 1
    fi
  done
  if [ -n "${SUB_PORT:-}" ] && [ "$port" = "$SUB_PORT" ]; then
    yellow "Port $port is used by the subscription server"; return 1
  fi
  if ss -tuln 2>/dev/null | grep -q ":$port "; then
    yellow "Port $port is already in use by another program on this server"; return 1
  fi
  return 0
}
proto_port_menu() {
  load_state
  [ -f "$STATE_FILE" ] || { yellow "Not installed yet; please run installation first"; return; }
  while :; do
    echo
    echo "----- Change Single Protocol Port -----"
    echo "Configs, subscriptions, and share links auto-update; remember to open the new port in your cloud security group."
    list_protos
    pick_proto enabled || return
    local p="$PICKED" name old newport
    name=$(proto_name "$p"); old=$(proto_port "$p")
    printf '%s current port is %s; enter new port (Enter to cancel): ' "$name" "$old"
    read -r newport || continue
    [ -n "${newport:-}" ] || { echo "Cancelled"; continue; }
    valid_new_port "$p" "$newport" || continue
    snapshot_state
    set_proto_port "$p" "$newport"; save_state
    if apply_config_soft; then
      # Sync Argo tunnel target port if VMess port changed
      if [ "$p" = "vmess" ] && [ "${ARGO:-0}" = "1" ]; then setup_argo; save_state; fi
      green "$name port changed: $old -> $newport"
      show_nodes
    else
      red "Config validation/startup failed; rolled back to previous state"; rollback_state
    fi
    load_state
  done
}

# ---------- Menu ----------
menu() {
  need_root
  while :; do
    echo
    echo "========== XiaoCha 8-in-1 v$XC_VERSION =========="
    if [ -f "$STATE_FILE" ]; then
      load_state
      echo "Status: $(systemctl is-active "$SERVICE" 2>/dev/null)  Protocols: $PROTOCOLS"
    else
      echo "Status: Not installed"
    fi
    echo " 1) Install / Reinstall (regenerate all credentials)"
    echo " 2) View Nodes (Share links + Subscriptions + YAML)"
    echo " 3) Change All Ports"
    echo " 4) Regenerate UUID & Passwords"
    echo " 5) Update Core"
    echo " 6) Restart Service"
    echo " 7) View Service Logs"
    echo " 8) Firewall Ports (View / Allow)"
    echo " 9) Toggle Argo Quick Tunnel (On / Off)"
    echo "10) BBR Acceleration (Enable / Disable / Status)"
    echo "11) Uninstall"
    echo "12) Protocol Management (Disable / Restore a protocol)"
    echo "13) Change Single Protocol Port"
    echo " 0) Exit"
    printf 'Select an option: '
    read -r choice || exit 0
    case "$choice" in
      1) do_install ;;
      2) load_state; refresh_argo_domain; show_nodes ;;
      3) load_state; gen_ports; save_state; apply_config
         [ "${ARGO:-0}" = "1" ] && setup_argo && save_state
         green "All ports updated"; show_nodes ;;
      4) load_state; gen_secrets; save_state; apply_config
         green "UUID and passwords regenerated (old nodes invalidated)"; show_nodes ;;
      5) download_core; systemctl restart "$SERVICE"; green "Core updated: $($CORE_BIN -v | head -1)" ;;
      6) systemctl restart "$SERVICE"; [ "${ARGO:-0}" = "1" ] && systemctl restart "$ARGO_SERVICE"
         green "Services restarted" ;;
      7) journalctl -u "$SERVICE" -n 50 --no-pager ;;
      8) firewall_hint; printf 'Allow these ports in OS firewall now? [y/N]: '; read -r a || true
         case "${a:-}" in y|Y) firewall_open;; esac ;;
      9) load_state
         if [ "${ARGO:-0}" = "1" ]; then
           ARGO=0; ARGO_DOMAIN=""; systemctl disable --now "$ARGO_SERVICE" >/dev/null 2>&1
           save_state; green "Argo disabled"
         else
           ARGO=1; setup_argo; save_state; show_nodes
         fi ;;
      10) bbr_menu ;;
      11) do_uninstall ;;
      12) proto_manage_menu ;;
      13) proto_port_menu ;;
      0) exit 0 ;;
      *) yellow "Invalid option" ;;
    esac
  done
}

case "${1:-menu}" in
  install)   do_install ;;
  nodes)     load_state; refresh_argo_domain; show_nodes ;;
  uninstall) do_uninstall ;;
  bbr)       bbr_menu ;;
  menu)      menu ;;
  *) echo "Usage: bash xiaocha.sh [install|nodes|uninstall|bbr|menu]"; exit 1 ;;
esac
