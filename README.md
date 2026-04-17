# vibe-deploy

**Give your Vibe Coding projects a home on the internet.**

Buy a cloud server, run two commands, and your AI-built projects get a public URL. No DevOps knowledge required.

## What it does

| You say | What happens |
|---------|-------------|
| "设置服务器" | Installs nginx, Node.js, PM2 on your VPS. Creates deploy user. Saves config locally. **(run once)** |
| "部署项目" | Detects project type, builds, uploads, configures nginx, returns a URL. **(run every time)** |
| "上传文件到服务器" | Uploads a file and returns a direct download link. |

Supports: static sites, React/Vue/Next.js, Node.js/Python/Go backends, single file uploads.

## Quick Start

### 1. Install

```bash
# Option A: Clone into your project (works with any AI tool via AGENTS.md)
git clone https://github.com/<user>/vibe-deploy.git

# Option B: Clone as Claude Code global skill
git clone https://github.com/<user>/vibe-deploy.git ~/.claude/skills/vibe-deploy
```

### 2. Set up your server (one time)

Buy a VPS from any cloud provider (Tencent Cloud, Alibaba Cloud, AWS, DigitalOcean, etc.) with Ubuntu 20.04+.

Then tell Claude:

> 帮我设置服务器

Claude will ask for your server IP and SSH key, then automatically:
- Install nginx + HTTPS + Node.js + PM2
- Create a restricted deploy user
- Generate a deploy SSH key
- Save everything to `~/.claude/deploy.json`

### 3. Deploy your projects

```
cd my-cool-project
```

> 部署

That's it. Claude detects the project type, builds it, uploads it, and gives you a URL.

## Supported project types

| Type | Detection | Deploy method |
|------|-----------|---------------|
| Static HTML | `index.html` exists | rsync → nginx |
| React / Vue / Next.js | `package.json` + build script | `npm run build` → rsync dist → nginx |
| Node.js backend | `package.json` + start script | rsync → `npm install` → PM2 → nginx reverse proxy |
| Python backend | `requirements.txt` / `app.py` | rsync → venv → PM2 → nginx reverse proxy |
| Go backend | `go.mod` | rsync → `go build` → PM2 → nginx reverse proxy |
| Single file | User specifies a file | rsync → downloads directory → direct link |

## Domain setup (optional)

Works without a domain (IP-based access). When you're ready:

> 我有一个域名 example.com

Claude will guide you through DNS setup and auto-configure HTTPS for all your projects.

## Architecture

```
Your Mac/PC                          Your VPS (Ubuntu)
┌─────────────┐                      ┌─────────────────────┐
│ Claude Code  │──── SSH ───────────→│ deploy user          │
│ + skills     │                      │   (restricted shell) │
│ + deploy.json│                      │   rsync / deploy cmd │
│              │                      │                      │
│              │──── SSH (admin) ───→│ admin user (ubuntu)  │
│              │                      │   pm2 / sudo         │
└─────────────┘                      │                      │
                                     │ nginx (80/443)       │
                                     │ PM2 (app processes)  │
                                     │ certbot (SSL)        │
                                     └─────────────────────┘
```

Two SSH identities by design:
- **deploy** — restricted shell, can only upload files and configure static sites. Safe to share.
- **admin** — full shell, needed for backend apps (PM2, reverse proxy). Your private key.

## Multi-server support

`deploy.json` supports multiple servers:

```json
{
  "servers": {
    "default": "production",
    "production": { "host": "1.2.3.4", ... },
    "staging": { "host": "5.6.7.8", ... }
  }
}
```

Deploy to a specific server:

> 部署到 staging

## Cloud provider compatibility

Tested on:
- Tencent Cloud (腾讯云)
- Alibaba Cloud (阿里云)

Should work on any provider that gives you an Ubuntu VPS with SSH access:
- AWS EC2
- DigitalOcean
- Vultr
- Hetzner
- Linode

The only provider-specific step is opening ports 80/443 in the cloud console's security group/firewall — the skill guides you through this.

## Files

```
vibe-deploy/
├── AGENTS.md                  # Entry point (auto-read by most AI tools)
├── skills/
│   ├── server-init.md         # VPS bootstrap instructions (run once)
│   └── deploy.md              # Project deployment instructions (every time)
├── scripts/
│   └── bootstrap.sh           # Server initialization script
└── README.md                  # This file
```

## AI Tool Compatibility

The skill files are plain Markdown — compatible with any AI coding tool:

| Tool | How it reads vibe-deploy |
|------|------------------------|
| **Codex CLI** | Auto-reads `AGENTS.md` |
| **Antigravity** | Auto-reads `AGENTS.md` |
| **Trae** | Auto-reads `AGENTS.md` |
| **CodeBuddy** | Auto-reads `AGENTS.md` (fallback) |
| **Claude Code** | Copy to `~/.claude/skills/` or reference via `CLAUDE.md` |
| **Cursor** | Copy skills to `.cursor/rules/` as `.mdc` files |

Or just tell your AI: **"Read the AGENTS.md file and set up the deploy tools"** — it will figure out the rest.

## Requirements

- Any AI coding tool with shell access (Claude Code, Cursor, Codex, Trae, Antigravity, etc.)
- macOS or Linux (for SSH/rsync)
- A cloud VPS running Ubuntu 20.04+

## License

MIT
