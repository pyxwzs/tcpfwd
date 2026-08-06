# tcpfwd

超轻量 TCP / UDP 端口转发，带网页管理端。

仓库：https://github.com/pyxwzs/tcpfwd

## 一键部署

```bash
bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh)
```

- **首次安装**：无菜单，直接问答安装（输入在冒号后）
- **再次运行**：弹出管理菜单（重装 / 重启 / 状态 / 卸载等）
- 安装完成后会打印 `http://IP:端口`

按提示设置安装目录、Web 端口、管理密码。完成后自动 `systemctl enable tcpfwd`。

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

或再次执行一键脚本，用菜单操作。

## 卸载

```bash
bash <(curl -sSL https://github.com/pyxwzs/tcpfwd/releases/latest/download/tcpfwd.sh) --uninstall
```

## 发版（维护者）

```bash
git tag v1.0.3
git push origin v1.0.3
```

推送 tag 后 GitHub Actions 会云编译并更新 [Releases](https://github.com/pyxwzs/tcpfwd/releases)。
