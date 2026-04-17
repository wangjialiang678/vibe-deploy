# deploy — 一句话部署到 VPS

> **触发词**：部署、部署项目、deploy、上线、发布项目、部署到服务器、上传文件到服务器
> **频率**：每次部署时使用

将 Vibe Coding 项目部署到已初始化的 VPS。自动检测项目类型，自动构建、上传、配置 nginx。

## 前提

- 已运行 `server-init` 完成服务器初始化
- 配置文件存在且有效

## Step 0：加载配置

读取 vibe-deploy 配置文件（按优先级查找）：
1. `~/.config/vibe-deploy/config.json`
2. `~/.claude/deploy.json`（Claude Code 用户）
3. 项目根目录 `.vibe-deploy.json`

读取 `servers.default` 指向的服务器配置。如果找不到配置文件：
→ "还没有设置服务器。说「设置服务器」来初始化你的 VPS。"

从配置中提取变量：
- `{HOST}` — 服务器 IP
- `{PORT}` — SSH 端口
- `{DEPLOY_USER}` — deploy（受限用户，用于静态站和文件上传）
- `{DEPLOY_KEY}` — 部署专用密钥
- `{ADMIN_USER}` — 管理员用户（ubuntu/root，用于反向代理等需要 sudo 的操作）
- `{ADMIN_KEY}` — 管理员密钥
- `{DOMAIN}` — 域名（可能为 null）
- `{CAPABILITIES}` — 服务器能力列表

如果用户有多台服务器，支持指定：
- "部署到 server-2" → 使用 `servers.server-2`
- "部署" → 使用 `servers.default`

## Step 1：检测项目类型

检查当前目录或用户指定的目录：

```
优先级检测规则：

1. 单文件（用户指定了一个文件路径）
   → 场景 E: 文件上传

2. index.html 存在 && 无 package.json
   → 场景 A: 纯静态站

3. package.json 存在
   3a. 有 build/dist/out 脚本 → 场景 B: 前端构建 → 静态站
   3b. 有 start 脚本 → 场景 C: Node.js 后端
   3c. 只有 build → 先构建再检查产物

4. requirements.txt / app.py / main.py
   → 场景 C: Python 后端

5. go.mod
   → 场景 C: Go 后端

6. 无法识别
   → 询问用户
```

## Step 2：确认部署方案

展示检测结果，等用户确认：

```
部署方案：

📦 项目: <project-name>（从目录名推导）
📂 类型: <React 前端 / Node.js 后端 / 纯静态 / 文件上传>
🖥️ 服务器: <HOST>
🌐 地址: <预期 URL>

确认部署吗？（说"好"继续，或告诉我要改什么）
```

**URL 生成规则：**
- 有域名: `https://<project>.{DOMAIN}`
- 无域名 + 静态站: `http://{HOST}`（如果是第一个项目）或 `http://{HOST}/<project>/`
- 无域名 + 后端: `http://{HOST}:<port>`

## 场景 A：纯静态站

```bash
# 上传（通过 deploy 受限用户）
rsync -avz --delete \
  -e "ssh -i {DEPLOY_KEY} -p {PORT} -o StrictHostKeyChecking=no" \
  <本地目录>/ deploy@{HOST}:/var/www/<project>/

# 配置 nginx + SSL（通过 deploy 受限用户）
ssh -i {DEPLOY_KEY} -p {PORT} -o StrictHostKeyChecking=no \
  deploy@{HOST} "deploy <project>"
```

## 场景 B：前端构建 → 静态站

```bash
# 1. 本地构建
npm install
npm run build   # 或 yarn build / pnpm build

# 2. 找到构建产物目录（dist/ build/ out/ .next/out/）
BUILD_DIR=$(ls -d dist build out .next/out 2>/dev/null | head -1)

# 3. 上传构建产物（同场景 A）
rsync -avz --delete \
  -e "ssh -i {DEPLOY_KEY} -p {PORT} -o StrictHostKeyChecking=no" \
  "$BUILD_DIR/" deploy@{HOST}:/var/www/<project>/

# 4. 配置 nginx
ssh -i {DEPLOY_KEY} -p {PORT} -o StrictHostKeyChecking=no \
  deploy@{HOST} "deploy <project>"
```

## 场景 C：后端应用（需要 reverse-proxy + pm2 能力）

先检查 `{CAPABILITIES}` 是否包含 `reverse-proxy` 和 `pm2`。如果服务器是受限 shell（如只有 `static` 能力），提示用户这个项目需要用管理员账号部署。

```bash
# 需要管理员权限
SSH_CMD="ssh -i {ADMIN_KEY} -p {PORT} -o StrictHostKeyChecking=no {ADMIN_USER}@{HOST}"

# 1. 上传源码（排除不需要的目录）
rsync -avz --delete \
  --exclude node_modules --exclude .git --exclude __pycache__ \
  --exclude .venv --exclude .env --exclude dist --exclude build \
  -e "ssh -i {ADMIN_KEY} -p {PORT} -o StrictHostKeyChecking=no" \
  <本地目录>/ {ADMIN_USER}@{HOST}:~/projects/<project>/

# 2. 安装依赖
# Node.js
$SSH_CMD "cd ~/projects/<project> && npm install --production"
# Python
$SSH_CMD "cd ~/projects/<project> && python3 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt"
# Go
$SSH_CMD "cd ~/projects/<project> && go build -o server ."

# 3. 启动/重启服务
$SSH_CMD "cd ~/projects/<project> && pm2 delete <project> 2>/dev/null; pm2 start <entry> --name <project>"
$SSH_CMD "pm2 save"

# 4. 配置反向代理
$SSH_CMD "sudo deploy-site <project> <port>"
```

**端口选择：** 从 3000 开始，检查哪个空闲：
```bash
$SSH_CMD "pm2 jlist" | 解析已用端口 → 选第一个空闲端口
```

**入口文件检测：**
1. `package.json` → `scripts.start` → `pm2 start npm --name <project> -- start`
2. `server.js` / `app.js` / `index.js` / `main.js`
3. `app.py` / `main.py` / `server.py`
4. `go.mod` → `go build -o server .` → `pm2 start ./server`

## 场景 D：更新已部署的项目

如果项目名已存在于服务器上：

```
检测到这个项目已经部署过了。

🔄 更新模式：重新上传 + 重启
📦 项目: <project>
🌐 当前地址: <url>

确认更新吗？
```

静态站 → 重新 rsync（场景 A/B 流程）
后端 → rsync + `pm2 restart <project>`

## 场景 E：上传单文件

用户指定一个文件（不是目录）时触发。

```bash
# 通过 deploy 用户上传到 downloads 目录
rsync -avz \
  -e "ssh -i {DEPLOY_KEY} -p {PORT} -o StrictHostKeyChecking=no" \
  <file> deploy@{HOST}:/var/www/downloads/

# 输出下载链接
```

URL 规则：
- 有域名: `https://downloads.{DOMAIN}/<filename>`
- 无域名: `http://{HOST}/downloads/<filename>`（默认站 autoindex）

## Step 3：验证

```bash
# 静态站 / 后端
curl -sI <URL> | head -5

# 文件上传
curl -sI <FILE_URL> | head -3
```

验证通过后输出：

```
✅ 部署完成！

🌐 地址: <URL>
📦 项目: <project>
📂 类型: <type>
🖥️ 服务器: <HOST>
```

## 常用运维命令

当用户问"项目状态"、"有哪些项目"、"查看日志"时：

```bash
# 列出已部署项目
ssh -i {DEPLOY_KEY} -p {PORT} -o StrictHostKeyChecking=no deploy@{HOST} "list"

# 查看后端服务状态（需管理员）
ssh -i {ADMIN_KEY} -p {PORT} -o StrictHostKeyChecking=no {ADMIN_USER}@{HOST} "pm2 list"

# 查看日志
ssh -i {ADMIN_KEY} ... "pm2 logs <project> --lines 50"

# 重启服务
ssh -i {ADMIN_KEY} ... "pm2 restart <project>"

# 停止服务
ssh -i {ADMIN_KEY} ... "pm2 stop <project>"

# 删除项目
ssh -i {ADMIN_KEY} ... "pm2 delete <project>; sudo rm -rf /var/www/<project> /etc/nginx/sites-enabled/<project> /etc/nginx/sites-available/<project>; sudo nginx -s reload"
```

## 错误处理

| 场景 | 处理 |
|------|------|
| deploy.json 不存在 | "请先运行 server-init 设置服务器" |
| SSH 连接失败 | 提示检查服务器是否在运行、IP 是否正确 |
| 构建失败 | 显示错误日志，引导用户修复代码 |
| 端口被占 | 自动选下一个空闲端口 |
| 域名未解析 | "DNS 还没生效，先用 IP 访问。通常等 1-5 分钟。" |
| SSL 申请失败 | "HTTP 可以正常用，HTTPS 稍后重试：sudo certbot --nginx -d <domain>" |
| 磁盘空间不足 | `df -h` 检查并提示清理 |
