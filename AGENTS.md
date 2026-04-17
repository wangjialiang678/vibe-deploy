# vibe-deploy — Vibe Coding 一键部署工具

把你用 AI 写的项目一键部署到云服务器。支持腾讯云、阿里云、AWS 等任意 Ubuntu VPS。

## 技能列表

### 1. server-init — 首次设置服务器

用户说"设置服务器"时触发。交互式引导：询问 IP、SSH 密钥、云平台，自动安装 nginx/Node.js/PM2，创建部署用户，保存配置。每台服务器只需跑一次。

完整流程见 [skills/server-init.md](skills/server-init.md)

### 2. deploy — 部署项目

用户说"部署"或"上线"时触发。自动检测项目类型（静态站 / React / Node.js / Python / Go / 单文件），构建、上传、配置 nginx，返回公网 URL。

完整流程见 [skills/deploy.md](skills/deploy.md)

## 快速开始

1. 准备一台云服务器（Ubuntu 20.04+）和 SSH 密钥文件
2. 对 AI 说：**"设置服务器"** → 按提示输入 IP 和密钥路径
3. 进入你的项目目录，对 AI 说：**"部署"**
4. 拿到公网 URL，完成

## 关键文件

| 文件 | 作用 |
|------|------|
| `skills/server-init.md` | 服务器初始化流程（AI 指令） |
| `skills/deploy.md` | 项目部署流程（AI 指令） |
| `scripts/bootstrap.sh` | 服务器初始化脚本（在 VPS 上执行） |

## 配置文件

运行 server-init 后，服务器信息保存在本地：
- 默认位置：`~/.config/vibe-deploy/config.json`
- 配置包含：服务器 IP、端口、SSH 密钥路径、域名等
- 所有凭证只存本地，不上传第三方

## 兼容性

本工具的 AI 指令为纯 Markdown 格式，兼容所有主流 AI 编程工具：
- Claude Code / CodeBuddy — 复制到 skills 目录或通过 AGENTS.md 自动加载
- Cursor — 复制到 `.cursor/rules/`
- Codex CLI / Antigravity / Trae — 通过本 AGENTS.md 自动加载
- 其他工具 — 把 skills/*.md 内容作为项目规则导入
