# tcpfwd

超轻量 TCP / UDP 端口转发。支持 GitHub 云编译 + 一键安装。

## 云编译流程（推荐）

1. 把代码推到 GitHub 仓库（例如 `你的用户名/tcpfwd`）
2. 改 `tcpfwd.sh` 里的 `GITHUB_REPO`（或不改，打 tag 时 CI 会按当前仓库自动写入下载地址）
3. 打 tag 触发云编译并发布：

```bash
git add .
git commit -m "release tcpfwd"
git remote add origin https://github.com/你的用户名/tcpfwd.git
git push -u origin main

git tag v1.0.0
git push origin v1.0.0
```

也可在 GitHub → Actions → **Release** → Run workflow 手动发布。

CI 会交叉编译各架构二进制，上传到 **Releases**。

## 服务器一键安装

Release 发布成功后：

```bash
bash <(curl -sSL https://github.com/你的用户名/tcpfwd/releases/latest/download/tcpfwd.sh)
```

或：

```bash
curl -sSL https://github.com/你的用户名/tcpfwd/releases/latest/download/tcpfwd.sh | sudo bash
```

脚本会：按架构拉取二进制 → 交互设置端口/密码 → `systemctl enable` 并启动。

非交互：

```bash
bash <(curl -sSL https://github.com/你的用户名/tcpfwd/releases/latest/download/tcpfwd.sh) -p 8080 -P '密码' -y
```

卸载：

```bash
bash <(curl -sSL https://github.com/你的用户名/tcpfwd/releases/latest/download/tcpfwd.sh) --uninstall
```

## 本地编译

```bash
./build.sh          # 产物在 dist/
sudo ./tcpfwd.sh -u ./dist   # 用本地二进制安装
```

## 服务

```bash
systemctl status tcpfwd
systemctl restart tcpfwd
```
