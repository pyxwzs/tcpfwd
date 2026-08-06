#!/usr/bin/env bash
# 交叉编译 tcpfwd 二进制到 dist/
set -euo pipefail

VERSION="${VERSION:-1.0.0}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST="${ROOT}/dist"
APP="tcpfwd"

TARGETS=(
  "linux/amd64"
  "linux/arm64"
  "linux/arm"
  "linux/386"
  "darwin/amd64"
  "darwin/arm64"
)

echo "==> 清理 ${DIST}"
rm -rf "${DIST}"
mkdir -p "${DIST}"

if ! command -v go >/dev/null 2>&1; then
  echo "需要安装 Go"; exit 1
fi

cd "${ROOT}"

for t in "${TARGETS[@]}"; do
  os="${t%/*}"
  arch="${t#*/}"
  out="${DIST}/${APP}_${os}_${arch}"
  echo "==> 编译 ${os}/${arch} -> $(basename "$out")"
  CGO_ENABLED=0 GOOS="$os" GOARCH="$arch" \
    go build -trimpath -ldflags "-s -w -X main.version=${VERSION}" \
    -o "$out" .
  # 额外打包方便分发
  (
    cd "${DIST}"
    tar -czf "${APP}_${os}_${arch}.tar.gz" "$(basename "$out")"
  )
done

# 把一键安装脚本拷进 dist
cp "${ROOT}/tcpfwd.sh" "${DIST}/tcpfwd.sh"
chmod +x "${DIST}/tcpfwd.sh"

# checksums
(
  cd "${DIST}"
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 ${APP}_* tcpfwd.sh 2>/dev/null > checksums.txt || shasum -a 256 ${APP}_* > checksums.txt
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum ${APP}_* tcpfwd.sh 2>/dev/null > checksums.txt || sha256sum ${APP}_* > checksums.txt
  fi
)

echo ""
echo "==> 完成，产物："
ls -lh "${DIST}"
echo ""
echo "一键安装（把 dist 上传到同一目录后）:"
echo "  bash <(curl -sSL https://你的域名/tcpfwd.sh)"
echo "  curl -sSL https://你的域名/tcpfwd.sh | sudo bash"
