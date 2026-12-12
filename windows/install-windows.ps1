# Windows 一键部署脚本：四侠协同中枢（Antigravity × Codex × Gemini × DeepSeek）
$ErrorActionPreference = "Stop"

Write-Host "⚡ 开始在 Windows 部署「四侠协同中枢」..." -ForegroundColor Cyan

$RepoDir = Split-Path -Parent $PSScriptRoot
$NodeExe = (Get-Command node -ErrorAction SilentlyContinue).Source
if (-not $NodeExe) {
    Write-Host "❌ 未检测到 Node.js，请先安装 Node.js 18+ (https://nodejs.org) 后重新运行。" -ForegroundColor Red
    exit 1
}

$GeminiCfg = Join-Path $env:USERPROFILE ".gemini\config"
$McpDst    = Join-Path $GeminiCfg "mcp-servers"
$SkillsDst = Join-Path $GeminiCfg "skills"

New-Item -ItemType Directory -Force -Path $McpDst, $SkillsDst | Out-Null

# 1. 复制 MCP 桥接与协同技能
Copy-Item -Recurse -Force (Join-Path $RepoDir "mcp-servers\*") $McpDst
Copy-Item -Recurse -Force (Join-Path $RepoDir "skills\*") $SkillsDst

# 2. 自动生成 Windows 路径版 mcp_config.json（保留已有其他 server）
$McpJsonPath = Join-Path $GeminiCfg "mcp_config.json"
$cfg = @{ mcpServers = @{} }
if (Test-Path $McpJsonPath) {
    try {
        $existing = Get-Content $McpJsonPath -Raw | ConvertFrom-Json
        if ($existing.mcpServers) {
            foreach ($prop in $existing.mcpServers.PSObject.Properties) {
                $cfg.mcpServers[$prop.Name] = $prop.Value
            }
        }
    } catch {}
}

$CodexScript = Join-Path $McpDst "codex-bridge\codex-mcp-bridge.mjs"
$DsScript    = Join-Path $McpDst "deepseek-bridge\deepseek-mcp-bridge.mjs"
$CodexCmd    = (Get-Command codex.cmd -ErrorAction SilentlyContinue).Source
if (-not $CodexCmd) { $CodexCmd = "codex.cmd" }

$cfg.mcpServers["codex"] = @{
    command = $NodeExe
    args    = @($CodexScript)
    env     = @{ CODEX_BIN = $CodexCmd }
}
$cfg.mcpServers["deepseek"] = @{
    command = $NodeExe
    args    = @($DsScript)
}

$cfg | ConvertTo-Json -Depth 6 | Set-Content -Path $McpJsonPath -Encoding UTF8

# 3. 提示配置 DeepSeek API Key（可选，随时可改）
$DsEnvPath = Join-Path $McpDst "deepseek-bridge\.env"
if (-not (Test-Path $DsEnvPath)) {
    $apiKey = Read-Host "请输入你的 DEEPSEEK_API_KEY（直接回车跳过，稍后可手动填入 .env）"
    if ($apiKey.Trim()) {
        "DEEPSEEK_API_KEY=$($apiKey.Trim())" | Set-Content -Path $DsEnvPath -Encoding UTF8
        Write-Host "✅ 已写入 DeepSeek 密钥到 $DsEnvPath" -ForegroundColor Green
    }
}

# 4. 生成桌面一键启动快捷方式（四侠协同中枢）
$StartBat = Join-Path $RepoDir "windows\start-hud.bat"
@"
@echo off
start "" /b "$NodeExe" "$RepoDir\windows\hud-server.mjs" --open
"@ | Set-Content -Path $StartBat -Encoding ASCII

try {
    $Desktop = [Environment]::GetFolderPath("Desktop")
    $Wsh = New-Object -ComObject WScript.Shell
    $Lnk = $Wsh.CreateShortcut((Join-Path $Desktop "四侠协同中枢.lnk"))
    $Lnk.TargetPath = $StartBat
    $Lnk.WorkingDirectory = $RepoDir
    $Lnk.WindowStyle = 7
    $Lnk.Save()
    Write-Host "✅ 已在桌面创建快捷方式：四侠协同中枢.lnk" -ForegroundColor Green
} catch {
    Write-Host "ℹ️ 可直接双击运行：$StartBat" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "🎉 Windows 部署完成！正在为你启动「四侠协同中枢」..." -ForegroundColor Green
Start-Process -FilePath $NodeExe -ArgumentList "`"$RepoDir\windows\hud-server.mjs`" --open" -WindowStyle Hidden
