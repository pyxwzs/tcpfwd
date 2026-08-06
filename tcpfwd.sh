#!/usr/bin/env bash
# tcpfwd 一键安装脚本
#
# 用法（与 linuxmirrors 同类）:
#   bash <(curl -sSL https://你的域名/tcpfwd.sh)
#   curl -sSL https://你的域名/tcpfwd.sh | sudo bash
#
# 本地:
#   sudo ./tcpfwd.sh
#   sudo ./tcpfwd.sh -p 8080 -P 'pass' -y
#   sudo ./tcpfwd.sh --uninstall
#
set -euo pipefail

APP_NAME="tcpfwd"
VERSION="1.0.0"

# ========== 发布配置 ==========
# 上传到 GitHub 后改成你的仓库（owner/repo），或靠 CI 自动替换
# 一键安装:
#   bash <(curl -sSL https://github.com/你的用户名/tcpfwd/releases/latest/download/tcpfwd.sh)
GITHUB_REPO="${TCPFWD_REPO:-fly-tcpfwd/tcpfwd}"
DEFAULT_DOWNLOAD_BASE="${TCPFWD_URL:-https://github.com/${GITHUB_REPO}/releases/latest/download}"
DOWNLOAD_BASE="$DEFAULT_DOWNLOAD_BASE"
# ==============================

# 检测 curl | bash / bash <(curl) 管道模式
PIPE_MODE=0
_SRC="${BASH_SOURCE[0]:-}"
if [[ -z "$_SRC" || "$_SRC" == "bash" || "$_SRC" == "-" || "$_SRC" == "/dev/fd/"* || "$_SRC" == "/proc/self/fd/"* ]]; then
  PIPE_MODE=1
  SCRIPT_DIR=""
else
  SCRIPT_DIR="$(cd "$(dirname "$_SRC")" && pwd)"
fi

INSTALL_DIR="/usr/local/tcpfwd"
WEB_PORT="8080"
PASSWORD=""
NONINTERACTIVE=0
DO_UNINSTALL=0
START_NOW=1

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${GREEN}[+]${NC} $*"; }
warn()  { echo -e "${YELLOW}[!]${NC} $*"; }
error() { echo -e "${RED}[x]${NC} $*" >&2; }
ask()   { echo -e "${CYAN}[?]${NC} $*"; }

usage() {
  cat <<EOF
tcpfwd 一键安装 v${VERSION}

推荐:
  bash <(curl -sSL https://你的域名/tcpfwd.sh)
  curl -sSL https://你的域名/tcpfwd.sh | sudo bash

选项:
  -d, --dir DIR       安装目录 (默认: /usr/local/tcpfwd)
  -p, --port PORT     Web 管理端口 (默认: 8080)
  -P, --pass PASS     管理密码 (≥4 位)
  -u, --url BASE      二进制下载根地址
  -y, --yes           非交互
      --no-start      只 enable 不 start
      --uninstall     卸载
  -h, --help          帮助

环境变量:
  TCPFWD_URL          二进制下载根（同 -u）
EOF
}

# 管道模式下参数在 "$@"，正常解析即可
while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--dir) INSTALL_DIR="$2"; shift 2 ;;
    -p|--port) WEB_PORT="$2"; shift 2 ;;
    -P|--pass) PASSWORD="$2"; shift 2 ;;
    -u|--url) DOWNLOAD_BASE="$2"; shift 2 ;;
    -y|--yes) NONINTERACTIVE=1; shift ;;
    --no-start) START_NOW=0; shift ;;
    --uninstall) DO_UNINSTALL=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) error "未知参数: $1"; usage; exit 1 ;;
  esac
done

need_root() {
  if [[ "$(id -u)" -ne 0 ]]; then
    error "请使用 root 执行，例如:"
    error "  bash <(curl -sSL <url>/tcpfwd.sh)"
    error "  curl -sSL <url>/tcpfwd.sh | sudo bash"
    exit 1
  fi
}

have_cmd() { command -v "$1" >/dev/null 2>&1; }

detect_platform() {
  case "$(uname -s)" in
    Linux)  OS=linux ;;
    Darwin) OS=darwin ;;
    *) error "仅支持 Linux / macOS"; exit 1 ;;
  esac
  case "$(uname -m)" in
    x86_64|amd64) ARCH=amd64 ;;
    aarch64|arm64) ARCH=arm64 ;;
    armv7*|armhf) ARCH=arm ;;
    i386|i686) ARCH=386 ;;
    *) error "不支持的架构: $(uname -m)"; exit 1 ;;
  esac
  BIN_NAME="${APP_NAME}_${OS}_${ARCH}"
}

validate_port() {
  [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 65535 ))
}

port_in_use() {
  local p="$1"
  if have_cmd ss; then ss -lnt 2>/dev/null | grep -qE ":${p}\\s" && return 0
  elif have_cmd lsof; then lsof -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1 && return 0
  fi
  return 1
}

prompt_config() {
  if [[ "$NONINTERACTIVE" -eq 1 ]]; then
    [[ -n "$PASSWORD" ]] || { error "非交互必须用 -P 指定密码"; exit 1; }
    return
  fi

  echo ""
  echo "======================================"
  echo "   tcpfwd 一键安装  v${VERSION}"
  echo "======================================"
  echo ""

  ask "安装目录 [${INSTALL_DIR}]:"
  read -r input || true
  [[ -n "${input:-}" ]] && INSTALL_DIR="$input"

  while true; do
    ask "Web 管理端口 [${WEB_PORT}]:"
    read -r input || true
    [[ -n "${input:-}" ]] && WEB_PORT="$input"
    if ! validate_port "$WEB_PORT"; then
      warn "端口无效"; continue
    fi
    if port_in_use "$WEB_PORT"; then
      warn "端口 ${WEB_PORT} 可能已被占用"
      ask "仍使用？(y/N):"
      read -r yn || true
      [[ "${yn:-}" =~ ^[Yy]$ ]] || continue
    fi
    break
  done

  while true; do
    ask "设置管理密码 (≥4 位，输入不可见):"
    read -rs PASSWORD || true
    echo ""
    [[ ${#PASSWORD} -ge 4 ]] || { warn "密码太短"; continue; }
    ask "再次确认密码:"
    read -rs pass2 || true
    echo ""
    [[ "$PASSWORD" == "$pass2" ]] || { warn "两次不一致"; continue; }
    break
  done

  echo ""
  info "目录=${INSTALL_DIR}  端口=${WEB_PORT}  密码=****"
  ask "确认安装并 systemctl enable？(Y/n):"
  read -r yn || true
  if [[ "${yn:-Y}" =~ ^[Nn]$ ]]; then
    warn "已取消"
    exit 0
  fi
}

json_escape() {
  if have_cmd python3; then
    python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"
  else
    local s="$1"
    s="${s//\\/\\\\}"; s="${s//\"/\\\"}"
    printf '"%s"' "$s"
  fi
}

write_rules_json() {
  local pj
  pj="$(json_escape "$PASSWORD")"
  if [[ -f "${INSTALL_DIR}/rules.json" ]] && have_cmd python3; then
    PASS_JSON="$pj" python3 - "${INSTALL_DIR}/rules.json" <<'PY'
import json, os, sys
path = sys.argv[1]
password = json.loads(os.environ["PASS_JSON"])
try:
    data = json.load(open(path))
except Exception:
    data = {"rules": []}
data["password"] = password
data.setdefault("rules", [])
json.dump(data, open(path, "w"), indent=2, ensure_ascii=False)
open(path, "a").write("\n")
PY
  else
    cat > "${INSTALL_DIR}/rules.json" <<EOF
{
  "password": ${pj},
  "rules": []
}
EOF
  fi
  chmod 600 "${INSTALL_DIR}/rules.json"
}

fetch_url() {
  local url="$1" out="$2"
  if have_cmd curl; then
    curl -fsSL --connect-timeout 20 -o "$out" "$url"
  elif have_cmd wget; then
    wget -q -O "$out" "$url"
  else
    return 1
  fi
}

download_binary() {
  local dest="$1"
  local tmp
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" RETURN

  # 本地候选（非管道模式）
  if [[ "$PIPE_MODE" -eq 0 ]]; then
    local candidates=(
      "${SCRIPT_DIR}/${BIN_NAME}"
      "${SCRIPT_DIR}/${APP_NAME}"
      "${SCRIPT_DIR}/dist/${BIN_NAME}"
      "./${BIN_NAME}"
      "./dist/${BIN_NAME}"
    )
    if [[ -d "$DOWNLOAD_BASE" ]]; then
      candidates+=("${DOWNLOAD_BASE}/${BIN_NAME}" "${DOWNLOAD_BASE}/${BIN_NAME}.tar.gz")
    fi
    for c in "${candidates[@]}"; do
      [[ -f "$c" && -s "$c" ]] || continue
      info "使用本地二进制: $c"
      if [[ "$c" == *.tar.gz ]]; then
        tar -xzf "$c" -C "$tmp"
        local found
        found="$(find "$tmp" -type f -name "${APP_NAME}*" ! -name '*.tar.gz' | head -1)"
        cp "$found" "$dest"
      else
        cp "$c" "$dest"
      fi
      chmod 755 "$dest"
      return 0
    done
  fi

  if [[ -d "$DOWNLOAD_BASE" ]]; then
    error "本地目录未找到 ${BIN_NAME}: ${DOWNLOAD_BASE}"
    exit 1
  fi

  if ! have_cmd curl && ! have_cmd wget; then
    error "需要 curl 或 wget"
    exit 1
  fi

  info "平台: ${OS}/${ARCH}"
  info "下载: ${DOWNLOAD_BASE}/${BIN_NAME}"

  local urls=(
    "${DOWNLOAD_BASE}/${BIN_NAME}.tar.gz"
    "${DOWNLOAD_BASE}/${BIN_NAME}"
  )

  for url in "${urls[@]}"; do
    info "尝试 ${url}"
    local file="${tmp}/pkg"
    fetch_url "$url" "$file" || continue
    if [[ "$url" == *.tar.gz ]]; then
      tar -xzf "$file" -C "$tmp" || continue
      local found
      found="$(find "$tmp" -type f -name "${APP_NAME}*" ! -name '*.tar.gz' | head -1)"
      [[ -n "$found" ]] || continue
      cp "$found" "$dest"
    else
      cp "$file" "$dest"
    fi
    chmod 755 "$dest"
    local sz
    sz="$(wc -c < "$dest" | tr -d ' ')"
    if (( sz < 1000000 )); then
      warn "文件过小，继续尝试..."
      continue
    fi
    info "下载成功"
    return 0
  done

  error "无法下载 ${BIN_NAME}"
  error "请确认 ${DOWNLOAD_BASE} 下已上传对应架构二进制"
  error "或: TCPFWD_URL=https://你的域名 sudo bash <(curl -sSL https://你的域名/tcpfwd.sh)"
  exit 1
}

install_systemd() {
  if [[ "$OS" != "linux" ]]; then
    warn "非 Linux，跳过 systemd"
    return 1
  fi
  if ! have_cmd systemctl; then
    error "未找到 systemctl"
    return 1
  fi

  info "写入 /etc/systemd/system/tcpfwd.service"
  cat > /etc/systemd/system/tcpfwd.service <<EOF
[Unit]
Description=tcpfwd TCP/UDP forwarder
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
EnvironmentFile=-${INSTALL_DIR}/tcpfwd.env
ExecStart=${INSTALL_DIR}/${APP_NAME} -web \${TCPFWD_WEB} -data \${TCPFWD_DATA}
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  info "systemctl enable tcpfwd"
  systemctl enable tcpfwd.service

  if [[ "$START_NOW" -eq 1 ]]; then
    info "systemctl restart tcpfwd"
    systemctl restart tcpfwd.service
    sleep 1
    systemctl --no-pager --full status tcpfwd.service || true
  fi
  return 0
}

write_env_and_scripts() {
  cat > "${INSTALL_DIR}/tcpfwd.env" <<EOF
TCPFWD_WEB=:${WEB_PORT}
TCPFWD_DATA=${INSTALL_DIR}/rules.json
EOF
  chmod 644 "${INSTALL_DIR}/tcpfwd.env"

  cat > "${INSTALL_DIR}/start.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
DIR="\$(cd "\$(dirname "\$0")" && pwd)"
# shellcheck disable=SC1091
source "\${DIR}/tcpfwd.env"
exec "\${DIR}/${APP_NAME}" -web "\$TCPFWD_WEB" -data "\$TCPFWD_DATA"
EOF
  cat > "${INSTALL_DIR}/stop.sh" <<'EOF'
#!/usr/bin/env bash
if command -v systemctl >/dev/null 2>&1; then
  systemctl stop tcpfwd 2>/dev/null || true
fi
pkill -f "/usr/local/tcpfwd/tcpfwd" 2>/dev/null || true
EOF
  chmod 755 "${INSTALL_DIR}/start.sh" "${INSTALL_DIR}/stop.sh"
}

do_install() {
  need_root
  detect_platform

  if [[ "$PIPE_MODE" -eq 1 ]]; then
    info "管道安装模式 (curl | bash)"
  fi

  prompt_config
  validate_port "$WEB_PORT" || { error "端口无效"; exit 1; }
  [[ ${#PASSWORD} -ge 4 ]] || { error "密码至少 4 位"; exit 1; }

  info "开始安装..."
  mkdir -p "$INSTALL_DIR"
  download_binary "${INSTALL_DIR}/${APP_NAME}"
  write_env_and_scripts
  write_rules_json

  mkdir -p /usr/local/bin
  ln -sfn "${INSTALL_DIR}/${APP_NAME}" "/usr/local/bin/${APP_NAME}"

  if ! install_systemd; then
    if [[ "$START_NOW" -eq 1 ]]; then
      nohup "${INSTALL_DIR}/start.sh" >>"${INSTALL_DIR}/tcpfwd.log" 2>&1 &
      info "已后台启动"
    fi
  fi

  echo ""
  echo "======================================"
  info "tcpfwd 安装完成"
  echo "  面板 : http://服务器IP:${WEB_PORT}"
  echo "  服务 : systemctl status|restart tcpfwd"
  echo "  开机 : 已 enable"
  echo "  卸载 : bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh) --uninstall"
  echo "======================================"
}

do_uninstall() {
  need_root
  if [[ "$NONINTERACTIVE" -ne 1 ]]; then
    ask "确认卸载 tcpfwd？(y/N):"
    read -r yn || true
    [[ "${yn:-}" =~ ^[Yy]$ ]] || { warn "已取消"; exit 0; }
  fi
  if have_cmd systemctl; then
    systemctl stop tcpfwd 2>/dev/null || true
    systemctl disable tcpfwd 2>/dev/null || true
    rm -f /etc/systemd/system/tcpfwd.service
    systemctl daemon-reload 2>/dev/null || true
  fi
  pkill -f "${INSTALL_DIR}/${APP_NAME}" 2>/dev/null || true
  rm -f "/usr/local/bin/${APP_NAME}"
  [[ -d "$INSTALL_DIR" ]] && rm -rf "$INSTALL_DIR"
  info "卸载完成"
}

if [[ "$DO_UNINSTALL" -eq 1 ]]; then
  do_uninstall
else
  do_install
fi
