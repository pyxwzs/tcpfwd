#!/usr/bin/env bash
# tcpfwd 一键安装脚本
#
#   bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh)
#   curl -sSL https://.../tcpfwd.sh | sudo bash
#
set -euo pipefail

APP_NAME="tcpfwd"
VERSION="1.0.2"

# ========== 发布配置 ==========
GITHUB_REPO="${TCPFWD_REPO:-pyxwzs/tcpfwd}"
DEFAULT_DOWNLOAD_BASE="${TCPFWD_URL:-https://github.com/${GITHUB_REPO}/releases/latest/download}"
DOWNLOAD_BASE="$DEFAULT_DOWNLOAD_BASE"
# ==============================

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
DO_UPDATE=0
START_NOW=1
SKIP_MENU=0

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${GREEN}[+]${NC} $*"; }
warn()  { echo -e "${YELLOW}[!]${NC} $*"; }
error() { echo -e "${RED}[x]${NC} $*" >&2; }

# 提示与输入同一行，光标在冒号后
ask_input() {
  local prompt="$1" default="${2:-}" var
  if [[ -n "$default" ]]; then
    read -r -p "$(echo -e "${CYAN}[?]${NC} ${prompt} [${default}]: ")" var || true
    echo "${var:-$default}"
  else
    read -r -p "$(echo -e "${CYAN}[?]${NC} ${prompt}: ")" var || true
    echo "${var:-}"
  fi
}

ask_secret() {
  local prompt="$1" var
  read -r -s -p "$(echo -e "${CYAN}[?]${NC} ${prompt}: ")" var || true
  echo "" >&2
  echo "${var:-}"
}

usage() {
  cat <<EOF
tcpfwd 一键脚本 v${VERSION}

  bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh)

选项:
  -d, --dir DIR       安装目录 (默认: /usr/local/tcpfwd)
  -p, --port PORT     Web 管理端口 (默认: 8080)
  -P, --pass PASS     管理密码 (≥4 位)
  -u, --url BASE      二进制下载根地址
  -y, --yes           非交互直接安装
      --update        更新到最新版（保留配置）
      --uninstall     直接卸载
      --no-start      只 enable 不 start
  -h, --help          帮助
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--dir) INSTALL_DIR="$2"; shift 2 ;;
    -p|--port) WEB_PORT="$2"; shift 2 ;;
    -P|--pass) PASSWORD="$2"; shift 2 ;;
    -u|--url) DOWNLOAD_BASE="$2"; shift 2 ;;
    -y|--yes) NONINTERACTIVE=1; SKIP_MENU=1; shift ;;
    --no-start) START_NOW=0; shift ;;
    --update) DO_UPDATE=1; SKIP_MENU=1; shift ;;
    --uninstall) DO_UNINSTALL=1; SKIP_MENU=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) error "未知参数: $1"; usage; exit 1 ;;
  esac
done

need_root() {
  if [[ "$(id -u)" -ne 0 ]]; then
    error "请使用 root 执行:"
    error "  bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh)"
    exit 1
  fi
}

have_cmd() { command -v "$1" >/dev/null 2>&1; }

is_installed() {
  [[ -x "${INSTALL_DIR}/${APP_NAME}" ]] || [[ -f /etc/systemd/system/tcpfwd.service ]]
}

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

# 获取本机可访问 IP（优先公网/主网卡）
detect_ips() {
  local ips=()
  local ip
  # 默认路由出口 IP
  if have_cmd ip; then
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
    [[ -n "${ip:-}" ]] && ips+=("$ip")
  fi
  # hostname -I
  if have_cmd hostname; then
    for ip in $(hostname -I 2>/dev/null || true); do
      [[ "$ip" == 127.* ]] && continue
      [[ " ${ips[*]} " == *" $ip "* ]] && continue
      ips+=("$ip")
    done
  fi
  # ifconfig 兜底
  if [[ ${#ips[@]} -eq 0 ]] && have_cmd ifconfig; then
    while read -r ip; do
      [[ "$ip" == 127.* ]] && continue
      ips+=("$ip")
    done < <(ifconfig 2>/dev/null | awk '/inet /{print $2}' | sed 's/addr://')
  fi
  if [[ ${#ips[@]} -eq 0 ]]; then
    ips+=("服务器IP")
  fi
  printf '%s\n' "${ips[@]}"
}

load_installed_port() {
  if [[ -f "${INSTALL_DIR}/tcpfwd.env" ]]; then
    # shellcheck disable=SC1090
    source "${INSTALL_DIR}/tcpfwd.env" || true
    if [[ -n "${TCPFWD_WEB:-}" ]]; then
      WEB_PORT="${TCPFWD_WEB#:}"
    fi
  fi
}

show_access() {
  local port="$1"
  local ip
  echo ""
  echo "======================================"
  info "访问地址"
  while read -r ip; do
    echo -e "  ${GREEN}http://${ip}:${port}${NC}"
  done < <(detect_ips)
  echo "======================================"
}

prompt_config() {
  if [[ "$NONINTERACTIVE" -eq 1 ]]; then
    [[ -n "$PASSWORD" ]] || { error "非交互必须用 -P 指定密码"; exit 1; }
    return 0
  fi

  echo ""
  INSTALL_DIR="$(ask_input "安装目录" "$INSTALL_DIR")"

  while true; do
    WEB_PORT="$(ask_input "Web 管理端口" "$WEB_PORT")"
    if ! validate_port "$WEB_PORT"; then
      warn "端口无效，请输入 1-65535"; continue
    fi
    if port_in_use "$WEB_PORT"; then
      warn "端口 ${WEB_PORT} 可能已被占用"
      local yn
      yn="$(ask_input "仍使用该端口？(y/N)" "N")"
      [[ "$yn" =~ ^[Yy]$ ]] || continue
    fi
    break
  done

  while true; do
    PASSWORD="$(ask_secret "设置管理密码 (≥4 位，输入不可见)")"
    [[ ${#PASSWORD} -ge 4 ]] || { warn "密码太短"; continue; }
    local pass2
    pass2="$(ask_secret "再次确认密码")"
    [[ "$PASSWORD" == "$pass2" ]] || { warn "两次不一致"; continue; }
    break
  done

  echo ""
  info "目录=${INSTALL_DIR}  端口=${WEB_PORT}  密码=****"
  local yn
  yn="$(ask_input "确认安装并 systemctl enable？(Y/n)" "Y")"
  if [[ "$yn" =~ ^[Nn]$ ]]; then
    warn "已取消"
    exit 0
  fi
  return 0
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
    error "需要 curl 或 wget"; exit 1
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
  error "请确认 Release 中已有对应架构二进制"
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

  echo ""
  echo "======================================"
  echo "   tcpfwd 安装向导  v${VERSION}"
  echo "======================================"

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
  echo "  目录 : ${INSTALL_DIR}"
  echo "  端口 : ${WEB_PORT}"
  echo "  服务 : systemctl status|restart tcpfwd"
  echo "======================================"
  show_access "$WEB_PORT"
}

do_uninstall() {
  need_root
  if [[ "$NONINTERACTIVE" -ne 1 ]]; then
    local yn
    yn="$(ask_input "确认卸载 tcpfwd？(y/N)" "N")"
    if [[ ! "$yn" =~ ^[Yy]$ ]]; then
      warn "已取消"
      return 0
    fi
  fi
  if have_cmd systemctl; then
    systemctl stop tcpfwd 2>/dev/null || true
    systemctl disable tcpfwd 2>/dev/null || true
    rm -f /etc/systemd/system/tcpfwd.service
    systemctl daemon-reload 2>/dev/null || true
  fi
  pkill -f "${INSTALL_DIR}/${APP_NAME}" 2>/dev/null || true
  rm -f "/usr/local/bin/${APP_NAME}"
  if [[ -d "$INSTALL_DIR" ]]; then
    rm -rf "$INSTALL_DIR"
  fi
  info "卸载完成"
}

do_restart() {
  need_root
  if have_cmd systemctl && systemctl list-unit-files 2>/dev/null | grep -q '^tcpfwd\.service'; then
    systemctl restart tcpfwd
    info "已重启"
    systemctl --no-pager --full status tcpfwd || true
  else
    error "未安装 tcpfwd 服务"
    return 1
  fi
  load_installed_port
  show_access "$WEB_PORT"
}

current_version() {
  local bin="${INSTALL_DIR}/${APP_NAME}"
  if [[ -x "$bin" ]]; then
    "$bin" -version 2>/dev/null | awk '{print $NF; exit}' || echo "未知"
  else
    echo "未安装"
  fi
}

do_update() {
  need_root
  detect_platform

  if ! is_installed; then
    error "尚未安装 tcpfwd，请先安装"
    return 1
  fi

  local old_ver new_ver
  old_ver="$(current_version)"
  load_installed_port

  echo ""
  echo "======================================"
  echo "   tcpfwd 更新"
  echo "======================================"
  info "当前版本: ${old_ver}"
  info "目标版本: ${VERSION}（latest）"
  info "保留配置: 端口 / 密码 / 转发规则不变"
  echo ""

  if [[ "$NONINTERACTIVE" -ne 1 ]]; then
    local yn
    yn="$(ask_input "确认下载并更新？(Y/n)" "Y")"
    if [[ "$yn" =~ ^[Nn]$ ]]; then
      warn "已取消"
      return 0
    fi
  fi

  local tmp_bin
  tmp_bin="$(mktemp)"

  # 更新时强制走远程 latest，避免用到本地旧二进制
  local saved_pipe="$PIPE_MODE"
  PIPE_MODE=1
  if ! download_binary "$tmp_bin"; then
    rm -f "$tmp_bin"
    PIPE_MODE="$saved_pipe"
    error "下载失败"
    return 1
  fi
  PIPE_MODE="$saved_pipe"

  if have_cmd systemctl && systemctl list-unit-files 2>/dev/null | grep -q '^tcpfwd\.service'; then
    info "停止服务..."
    systemctl stop tcpfwd 2>/dev/null || true
  else
    pkill -f "${INSTALL_DIR}/${APP_NAME}" 2>/dev/null || true
  fi

  install -m 755 "$tmp_bin" "${INSTALL_DIR}/${APP_NAME}"
  rm -f "$tmp_bin"
  mkdir -p /usr/local/bin
  ln -sfn "${INSTALL_DIR}/${APP_NAME}" "/usr/local/bin/${APP_NAME}"

  new_ver="$(current_version)"
  info "已更新: ${old_ver} → ${new_ver}"

  if have_cmd systemctl && systemctl list-unit-files 2>/dev/null | grep -q '^tcpfwd\.service'; then
    info "启动服务..."
    systemctl start tcpfwd
    sleep 1
    systemctl --no-pager --full status tcpfwd.service || true
  else
    nohup "${INSTALL_DIR}/start.sh" >>"${INSTALL_DIR}/tcpfwd.log" 2>&1 &
    info "已后台启动"
  fi

  echo ""
  echo "======================================"
  info "更新完成"
  echo "  版本 : ${new_ver}"
  echo "  目录 : ${INSTALL_DIR}"
  echo "  端口 : ${WEB_PORT}"
  echo "======================================"
  show_access "$WEB_PORT"
}

do_status() {
  if have_cmd systemctl && systemctl list-unit-files 2>/dev/null | grep -q '^tcpfwd\.service'; then
    systemctl --no-pager --full status tcpfwd || true
  else
    warn "未安装 tcpfwd 服务"
    return 0
  fi
  load_installed_port
  show_access "$WEB_PORT"
}

do_show_url() {
  if ! is_installed; then
    error "尚未安装 tcpfwd"
    return 1
  fi
  load_installed_port
  show_access "$WEB_PORT"
}

# 已安装时显示菜单；首次安装不进菜单
show_menu() {
  echo ""
  echo "======================================"
  echo "   tcpfwd 管理菜单  v${VERSION}"
  echo "======================================"
  echo "  1) 更新到最新版（保留配置）"
  echo "  2) 重新安装 / 覆盖安装"
  echo "  3) 启动 / 重启服务"
  echo "  4) 停止服务"
  echo "  5) 查看状态"
  echo "  6) 显示访问地址"
  echo "  7) 卸载"
  echo "  0) 退出"
  echo "======================================"
  info "当前版本: $(current_version)"
  local choice
  choice="$(ask_input "请选择" "0")"
  case "$choice" in
    1) do_update ;;
    2) do_install ;;
    3) do_restart ;;
    4)
      need_root
      systemctl stop tcpfwd 2>/dev/null || true
      info "已停止"
      ;;
    5) do_status ;;
    6) do_show_url ;;
    7) do_uninstall ;;
    0|"") info "已退出"; exit 0 ;;
    *) error "无效选项"; exit 1 ;;
  esac
}

main() {
  need_root

  if [[ "$DO_UNINSTALL" -eq 1 ]]; then
    do_uninstall
    return 0
  fi

  if [[ "$DO_UPDATE" -eq 1 ]]; then
    NONINTERACTIVE=1
    do_update
    return 0
  fi

  # -y 非交互：直接安装
  if [[ "$NONINTERACTIVE" -eq 1 || "$SKIP_MENU" -eq 1 ]]; then
    do_install
    return 0
  fi

  # 首次未安装：不显示菜单，直接安装
  if ! is_installed; then
    do_install
    return 0
  fi

  # 已安装：显示管理菜单
  show_menu
}

main
