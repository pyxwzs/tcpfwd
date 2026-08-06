# tcpfwd

超轻量 TCP / UDP 端口转发，带网页管理端。

仓库：https://github.com/pyxwzs/tcpfwd

## 一键部署

```bash
bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh)
```

或：

```bash
curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh | sudo bash
```

按提示设置：

1. 安装目录（默认 `/usr/local/tcpfwd`）
2. Web 管理端口（默认 `8080`）
3. 管理密码（至少 4 位）

安装完成后自动注册并启用服务：`systemctl enable tcpfwd`。

打开面板：`http://服务器IP:端口`，用设置的密码登录。

### 非交互部署

```bash
bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh) -p 8080 -P '你的密码' -y
```

## 服务管理

```bash
systemctl status tcpfwd
systemctl restart tcpfwd
systemctl stop tcpfwd
```

## 卸载

```bash
bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh) --uninstall
```

## 发版（维护者）

```bash
git tag v1.0.1
git push origin v1.0.1
```

推送 tag 后 GitHub Actions 会云编译并更新 [Releases](https://github.com/pyxwzs/tcpfwd/releases)。
