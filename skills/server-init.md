# server-init — VPS 首次设置

> **触发词**：设置服务器、初始化服务器、server init、配置 VPS、第一次部署
> **频率**：每台服务器跑一次

交互式引导用户完成云服务器初始化，使其可以用于 Vibe Coding 项目部署。跑一次即可，之后用 `deploy` skill 日常部署。

## 前提条件

- 用户已购买云服务器（Ubuntu 20.04+），有公网 IP
- 有 SSH 密钥文件（.pem），能登录服务器
- 本地有 `ssh`、`scp`、`rsync` 命令（macOS/Linux 默认有）

## 工作流

### Step 1：收集信息（对话式）

逐步询问，每次一个问题，小白友好。语气轻松但准确。

**必填信息：**

```
Q1: 服务器 IP 地址
    → 提示："在云平台控制台 > 实例详情 > 公网 IP 可以找到"
    → 验证：格式像 IP 地址

Q2: SSH 密钥文件路径
    → 提示："购买服务器时下载的 .pem 文件，通常在 ~/Downloads/ 下"
    → 帮助查找：ls ~/Downloads/*.pem 2>/dev/null
    → 验证：文件存在，自动 chmod 600

Q3: 云平台（选择题）
    → 1. 腾讯云  2. 阿里云  3. AWS  4. 其他
    → 根据选择设置默认 SSH 用户：
      腾讯云 → ubuntu
      阿里云 → root（或 ecs-user）
      AWS → ec2-user
      其他 → root
    → 用户可覆盖默认值
```

**可选信息：**

```
Q4: 域名（可选）
    → "有域名吗？没有的话用 IP 访问也行，以后再配域名也可以。"
    → 有 → 记录，后续配 DNS + SSL
    → 没有 → 跳过，用 IP 访问模式

Q5: SSH 端口（可选）
    → 默认 22，用户可改
```

### Step 2：安全组提醒

根据 Q3 选择的云平台，给出对应的安全组/防火墙指引：

```
腾讯云:
  → "请在腾讯云控制台 → 安全组 → 入站规则，确保已开放：
     端口 80（HTTP）和 443（HTTPS），来源 0.0.0.0/0
     控制台地址：https://console.cloud.tencent.com/cvm/securitygroup"

阿里云:
  → "请在阿里云控制台 → ECS → 安全组 → 配置规则，开放 80 和 443 端口
     控制台地址：https://ecs.console.aliyun.com/#/securityGroup"

AWS:
  → "请在 AWS 控制台 → EC2 → Security Groups → Inbound Rules，
     添加 HTTP(80) 和 HTTPS(443)，来源 0.0.0.0/0"

其他:
  → "请确保服务器的 80（HTTP）和 443（HTTPS）端口对外开放"
```

等用户确认"开好了"再继续。如果用户不确定，提供简要图文指引。

### Step 3：验证 SSH 连接

```bash
# 修复密钥权限
chmod 600 <KEY_PATH>

# 测试连接
ssh -p <PORT> -i <KEY_PATH> -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o BatchMode=yes \
  <USER>@<IP> "echo 'vibe-deploy-ok' && cat /etc/os-release | head -2"
```

**连接失败排查引导：**

| 错误 | 引导 |
|------|------|
| Permission denied | "密钥文件可能不对，或者用户名不对。确认一下密钥是这台服务器的吗？" |
| Connection refused | "端口可能不对。试试改成 22？或者确认安全组有没有开放 SSH 端口。" |
| Connection timed out | "IP 可能不对，或者安全组没开放 SSH。请检查 IP 和安全组配置。" |
| Host key verification | 自动处理（StrictHostKeyChecking=no） |

### Step 4：上传并执行 bootstrap.sh

bootstrap.sh 位于本 skill 所在的 repo 中：`scripts/bootstrap.sh`（相对于 repo 根目录）。

请根据当前工具环境定位此文件。常见位置：
- Claude Code: `~/.claude/skills/vibe-deploy/scripts/bootstrap.sh`
- 项目内安装: `./vibe-deploy/scripts/bootstrap.sh`
- 找不到时用 `find ~ -name "bootstrap.sh" -path "*/vibe-deploy/*" 2>/dev/null`

```bash
SCRIPT_DIR="<bootstrap.sh 所在目录>"

# 上传
scp -P <PORT> -i <KEY_PATH> -o StrictHostKeyChecking=no \
  "$SCRIPT_DIR/bootstrap.sh" <USER>@<IP>:/tmp/vibe-deploy-bootstrap.sh

# 执行（需要 sudo）
ssh -p <PORT> -i <KEY_PATH> -o StrictHostKeyChecking=no \
  <USER>@<IP> "sudo bash /tmp/vibe-deploy-bootstrap.sh --domain <DOMAIN> --ssh-port <PORT>"
```

bootstrap.sh 会安装：nginx, certbot, Node.js 22, PM2, deploy-static, deploy-site，并创建受限 deploy 用户。

执行过程中实时反馈进度给用户（读取 stdout 输出）。

### Step 5：生成部署密钥

在用户本地生成专用密钥对，注入到服务器 deploy 用户：

```bash
# 生成密钥（不覆盖已有的）
KEY_NAME="vibe-deploy-$(echo <IP> | tr '.' '-')"
KEY_PATH="$HOME/.ssh/$KEY_NAME"
if [[ ! -f "$KEY_PATH" ]]; then
  ssh-keygen -t ed25519 -f "$KEY_PATH" -N "" -C "vibe-deploy"
fi

# 注入公钥到服务器 deploy 用户
PUBKEY=$(cat "${KEY_PATH}.pub")
ssh -p <PORT> -i <ADMIN_KEY_PATH> -o StrictHostKeyChecking=no \
  <USER>@<IP> "sudo bash -c 'echo \"$PUBKEY\" >> /home/deploy/.ssh/authorized_keys'"
```

### Step 6：验证 deploy 用户

```bash
# 用新密钥以 deploy 用户连接
ssh -p <PORT> -i "$KEY_PATH" -o StrictHostKeyChecking=no \
  deploy@<IP> "list"
```

应返回 "Deployed projects:" + hello 测试项目。

### Step 7：保存配置

写入配置文件。默认路径 `~/.config/vibe-deploy/config.json`，如果当前工具有标准配置目录也可以放在那里（如 Claude Code 的 `~/.claude/deploy.json`）：

```json
{
  "version": "1.0",
  "created": "<today>",
  "servers": {
    "default": "main",
    "main": {
      "host": "<IP>",
      "port": <PORT>,
      "admin_user": "<USER>",
      "admin_key": "<ADMIN_KEY_PATH>",
      "deploy_user": "deploy",
      "deploy_key": "<KEY_PATH>",
      "domain": "<DOMAIN or null>",
      "downloads_host": "<DOMAIN ? 'downloads.<DOMAIN>' : null>",
      "provider": "<tencent|aliyun|aws|other>",
      "capabilities": ["static", "reverse-proxy", "downloads", "pm2"],
      "initialized": "<today>"
    }
  }
}
```

如果配置文件已存在（用户有多台服务器），则追加到 `servers` 对象中，key 自动编号（main, server-2, server-3...）。

### Step 8：完成输出

```
✅ 服务器设置完成！

🖥️  服务器: <IP> (<provider>)
👤  部署用户: deploy
🔑  部署密钥: ~/.ssh/<KEY_NAME>
🌐  测试页面: http://<IP>
📁  配置文件: ~/.config/vibe-deploy/config.json

现在你可以说"部署项目"来上线你的第一个项目了！

如果以后想配域名，告诉我域名就行，我帮你设置 DNS 和 HTTPS。
```

### 后续：添加域名（可随时执行）

用户后续说"配域名"时：

1. 询问域名
2. 引导用户在 DNS 管理后台添加通配符 A 记录：`* → <IP>`
3. 等用户确认 DNS 已配
4. SSH 到服务器更新 `/etc/vibe-deploy/config`
5. 更新 `~/.claude/deploy.json` 中的 domain 字段
6. 为现有项目申请 SSL 证书

## 错误处理

| 场景 | 处理 |
|------|------|
| 密钥文件找不到 | 帮忙搜索：`find ~ -name "*.pem" -maxdepth 3 2>/dev/null` |
| 密钥权限错误 | 自动 `chmod 600` |
| 服务器不是 Ubuntu | 报错提示，当前版本只支持 Ubuntu/Debian |
| nginx 端口冲突 | 检查 `ss -tlnp :80`，提示用户处理 |
| deploy.json 已存在 | 追加新服务器，不覆盖已有配置 |
| bootstrap 中途失败 | 显示错误日志，引导用户排查 |

## 注意事项

- 不修改用户的管理员 SSH 配置（不改 sshd_config）
- 不删除已有 nginx 站点（只新增）
- bootstrap.sh 是幂等的，重复执行不会破坏已有配置
- 所有密码/密钥只存本地 `~/.claude/deploy.json`，不上传到任何第三方
