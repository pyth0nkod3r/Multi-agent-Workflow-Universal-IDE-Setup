<#
.SYNOPSIS
    One-shot setup script to configure Multi-Agent Dev Environment across VS Code harnesses.
.DESCRIPTION
    Installs required tooling (uv, npm CLIs), configures Antigravity / VS Code MCP endpoints, seeds
    sub-agent roles (core 6 + Impeccable specialists) for Antigravity, Claude Code, Kilo Code, and
    Codex, syncs shared skills (including Impeccable) and knowledge, and establishes workspace policies.
#>

[CmdletBinding()]
param (
    [string]$TargetWorkspace = ""
)

$ErrorActionPreference = 'Stop'

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$setupRepoRoot = (Get-Item "$PSScriptRoot\..").FullName

if ([string]::IsNullOrWhiteSpace($TargetWorkspace)) {
    if ($PWD.Path -eq $setupRepoRoot) {
        $TargetWorkspace = (Get-Item "$PSScriptRoot\..\..").FullName
    } else {
        $TargetWorkspace = $PWD.Path
    }
}

Write-Host "=== Setting up Multi-Agent Environment ===" -ForegroundColor Cyan
Write-Host "  Setup Repository : $setupRepoRoot" -ForegroundColor Gray
Write-Host "  Target Workspace : $TargetWorkspace" -ForegroundColor Gray

function Read-Utf8([string]$path) {
    return [System.IO.File]::ReadAllText($path, $utf8NoBom)
}

function Write-Utf8NoBom([string]$path, [string]$content) {
    $parent = Split-Path -Parent $path
    if (-not [string]::IsNullOrEmpty($parent) -and -not (Test-Path $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    [System.IO.File]::WriteAllText($path, $content, $utf8NoBom)
}

function Parse-Markdown([string]$text) {
    if ($text -match '(?s)^---\r?\n(.*?)\r?\n---\r?\n*(.*)$') {
        return @{
            Frontmatter = $matches[1]
            Body        = $matches[2]
        }
    }
    return @{
        Frontmatter = ""
        Body        = $text
    }
}

function Get-YamlField([string]$frontmatter, [string]$field, [string]$default = "") {
    if ($frontmatter -match "(?m)^$([regex]::Escape($field)):\s*(.+)$") {
        return $matches[1].Trim()
    }
    return $default
}

function Format-DisplayName([string]$id) {
    $parts = $id -split '-'
    return ($parts | ForEach-Object {
        if ($_.Length -gt 0) { $_.Substring(0, 1).ToUpper() + $_.Substring(1) } else { $_ }
    }) -join ' '
}

$envAgentsDir = Join-Path $setupRepoRoot "agents"
$srcClaudeAgents = Join-Path $setupRepoRoot ".claude\agents"
$srcSkills = Join-Path $setupRepoRoot "skills"
$srcClaudeSkills = Join-Path $setupRepoRoot ".claude\skills"
$roles = @("planner", "researcher", "builder", "critic", "designer", "merger")
$defaultTools = "[read_file, edit_file, write_file, run_command, manage_task, search_web]"

# Discover all agent markdown files in agents/ (core 6 + impeccable-* specialists)
$allAgentFiles = @()
if (Test-Path $envAgentsDir) {
    $allAgentFiles = Get-ChildItem -Path $envAgentsDir -Filter "*.md" -File | Sort-Object Name
}

# 1. Verify Prerequisites
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Warning "Git is not installed or not in PATH. Please install Git."
} else {
    Write-Host "[1/6] Git detected: $(git --version)" -ForegroundColor Green
}

# 2. Install / Verify uv (Python policy)
if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
    Write-Host "[2/6] Installing uv (astral-sh)..." -ForegroundColor Yellow
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id astral-sh.uv --exact --accept-package-agreements --accept-source-agreements
    } else {
        powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
    }
} else {
    Write-Host "[2/6] uv is verified: $(uv --version)" -ForegroundColor Green
}

# 3. Verify Node.js and Global Tools
if (Get-Command npm -ErrorAction SilentlyContinue) {
    Write-Host "[3/6] Checking global CLI utilities (firecrawl-cli, @pen.dev/cli)..." -ForegroundColor Yellow
    try {
        if (-not (Get-Command firecrawl -ErrorAction SilentlyContinue) -or -not (Get-Command pen -ErrorAction SilentlyContinue)) {
            npm install --global firecrawl-cli '@pen.dev/cli' --silent
        }
        Write-Host "  Global CLI tools verified." -ForegroundColor Green
    } catch {
        Write-Warning "Could not install optional global npm tools. You may install them manually."
    }
} else {
    Write-Warning "Node.js/npm not found. Please install Node.js 20+ to enable Firecrawl & Pen CLI."
}

# 4. Configure Claude Code Global Environment (~/.claude)
$claudeAgentsDir = "$env:USERPROFILE\.claude\agents"
$claudeSkillsDir = "$env:USERPROFILE\.claude\skills"
New-Item -ItemType Directory -Force -Path $claudeAgentsDir, $claudeSkillsDir | Out-Null

foreach ($r in $roles) {
    $src = Join-Path $envAgentsDir "$r.md"
    if (Test-Path $src) {
        $parsed = Parse-Markdown (Read-Utf8 $src)
        $desc = Get-YamlField $parsed.Frontmatter "description" "RikkaHub-compatible $r role for structured multi-agent work."
        $claudeTarget = Join-Path $claudeAgentsDir "$r.md"
        $claudeModel = "inherit"
        if (Test-Path $claudeTarget) {
            $existing = Parse-Markdown (Read-Utf8 $claudeTarget)
            $claudeModel = Get-YamlField $existing.Frontmatter "model" "inherit"
        }
        $claudeContent = @"
---
name: $r
description: $desc
model: $claudeModel
---

$($parsed.Body)
"@
        Write-Utf8NoBom $claudeTarget $claudeContent
    }
}

# Copy Claude-native Impeccable specialist agents directly
if (Test-Path $srcClaudeAgents) {
    Get-ChildItem -Path $srcClaudeAgents -Filter "impeccable-*.md" -File | ForEach-Object {
        Copy-Item -Force $_.FullName (Join-Path $claudeAgentsDir $_.Name)
    }
}

if (Test-Path $srcSkills) {
    Copy-Item -Recurse -Force "$srcSkills\*" $claudeSkillsDir
}
if (Test-Path $srcClaudeSkills) {
    Copy-Item -Recurse -Force "$srcClaudeSkills\*" $claudeSkillsDir
}
Write-Host "[4/6] Claude Code sub-agent roster & skills synced to ~/.claude." -ForegroundColor Green

# 5. Configure Codex Environment (~/.codex)
$codexSkillsDir = "$env:USERPROFILE\.codex\skills"
New-Item -ItemType Directory -Force -Path $codexSkillsDir | Out-Null
if (Test-Path $srcSkills) {
    Copy-Item -Recurse -Force "$srcSkills\*" $codexSkillsDir
}
if (Test-Path $srcClaudeSkills) {
    Copy-Item -Recurse -Force "$srcClaudeSkills\*" $codexSkillsDir
}
Write-Host "  Shared skills synced to Codex ($codexSkillsDir)." -ForegroundColor Green

# 6. Global Antigravity configuration (~/.gemini/config)
$globalGeminiConfig = "$env:USERPROFILE\.gemini\config"
if (Test-Path $globalGeminiConfig) {
    $globalSkillsJson = Join-Path $globalGeminiConfig "skills.json"
    $skillEntries = @()
    if (Test-Path $srcSkills) {
        $skillEntries += @{ path = $srcSkills.Replace('\', '/') }
    }
    if (Test-Path $srcClaudeSkills) {
        $skillEntries += @{ path = $srcClaudeSkills.Replace('\', '/') }
    }
    $skillsConfigContent = @{ entries = $skillEntries } | ConvertTo-Json -Depth 4
    Write-Utf8NoBom $globalSkillsJson $skillsConfigContent

    $globalPluginsJson = Join-Path $globalGeminiConfig "plugins.json"
    $pluginPath = $setupRepoRoot.Replace('\', '/')
    $pluginsConfigContent = @{
        entries = @(
            @{ path = $pluginPath }
        )
    } | ConvertTo-Json -Depth 4
    Write-Utf8NoBom $globalPluginsJson $pluginsConfigContent

    Write-Host "  Antigravity global plugin & skills registered in ~/.gemini/config." -ForegroundColor Green
}

# 7. Configure Target Workspace (Antigravity, Kilo Code, VS Code, Copilot)
Write-Host "[5/6] Configuring workspace adapters in: $TargetWorkspace..." -ForegroundColor Yellow

$dotAgents = Join-Path $TargetWorkspace ".agents"
$dotAgentsAgents = Join-Path $dotAgents "agents"
$dotAgentsRules = Join-Path $dotAgents "rules"
$dotAgentsSkills = Join-Path $dotAgents "skills"
$dotKilo = Join-Path $TargetWorkspace ".kilo\agents"
$dotVscode = Join-Path $TargetWorkspace ".vscode"
$tasksDir = Join-Path $TargetWorkspace "tasks"
$runsDir = Join-Path $TargetWorkspace "runs"

New-Item -ItemType Directory -Force -Path $dotAgentsAgents, $dotAgentsRules, $dotAgentsSkills, $dotKilo, $dotVscode, $tasksDir, $runsDir | Out-Null

# Antigravity agents in workspace (core 6 + impeccable-* specialists)
foreach ($agentFile in $allAgentFiles) {
    $agentId = [System.IO.Path]::GetFileNameWithoutExtension($agentFile.Name)
    $parsed = Parse-Markdown (Read-Utf8 $agentFile.FullName)
    $desc = Get-YamlField $parsed.Frontmatter "description" "RikkaHub-compatible $agentId role for structured multi-agent work."
    $tools = Get-YamlField $parsed.Frontmatter "tools" $defaultTools
    $antigravityTarget = Join-Path $dotAgentsAgents $agentFile.Name
    $antigravityModel = "inherit"
    if (Test-Path $antigravityTarget) {
        $existing = Parse-Markdown (Read-Utf8 $antigravityTarget)
        $antigravityModel = Get-YamlField $existing.Frontmatter "model" "inherit"
    }
    $antigravityContent = @"
---
name: $agentId
description: $desc
subagent: true
mainAgent: false
model: $antigravityModel
commandExecutionPolicy: sandbox
tools: $tools
---

$($parsed.Body)
"@
    Write-Utf8NoBom $antigravityTarget $antigravityContent
}

# Antigravity rules in workspace (preserve existing Path remap table if present)
$ruleFile = Join-Path $dotAgentsRules "rikkahub-environment.md"
if ((Test-Path $ruleFile) -and ((Read-Utf8 $ruleFile) -match 'Path remap')) {
    Write-Host "  Preserved existing Path remap in $ruleFile." -ForegroundColor Gray
} else {
    $ruleContent = @"
# RikkaHub-compatible environment

Read AGENTS.md, CONTRACT.md, ORCHESTRATION.md, and PROFILES.md as the common workspace policy.
For multi-unit work, dispatch the planner, researcher, builder, critic, designer, and merger definitions (plus impeccable-* specialists when running the Impeccable craft loop).
"@
    Write-Utf8NoBom $ruleFile $ruleContent
}

# Sync skills (core + .claude/skills such as impeccable)
if (Test-Path $srcSkills) {
    Copy-Item -Recurse -Force "$srcSkills\*" $dotAgentsSkills
}
if (Test-Path $srcClaudeSkills) {
    Copy-Item -Recurse -Force "$srcClaudeSkills\*" $dotAgentsSkills
}

$antigravityMcp = Join-Path $dotAgents "mcp_config.json"
if (-not (Test-Path $antigravityMcp)) {
    $mcpConfigContent = @'
{
  "mcpServers": {
    "youdotcom": {
      "serverUrl": "https://api.you.com/mcp"
    },
    "googleStitch": {
      "serverUrl": "https://stitch.googleapis.com/mcp",
      "disabled": true,
      "headers": {
        "X-Goog-Api-Key": "REPLACE_WITH_A_FRESH_KEY"
      }
    },
    "21stdev": {
      "serverUrl": "https://21st.dev/api/mcp",
      "disabled": true,
      "headers": {
        "x-api-key": "REPLACE_WITH_21ST_KEY"
      }
    },
    "penpot": {
      "serverUrl": "https://design.penpot.app/mcp/stream?userToken=PASTE_FRESH_TOKEN_FROM_PENPOT",
      "disabled": true
    }
  }
}
'@
    Write-Utf8NoBom $antigravityMcp $mcpConfigContent
}

# Kilo Code agents (core 6 + impeccable-* specialists)
foreach ($agentFile in $allAgentFiles) {
    $agentId = [System.IO.Path]::GetFileNameWithoutExtension($agentFile.Name)
    $parsed = Parse-Markdown (Read-Utf8 $agentFile.FullName)
    $desc = Get-YamlField $parsed.Frontmatter "description" "RikkaHub $agentId role."
    $displayName = Format-DisplayName $agentId
    $kiloContent = @"
---
mode: subagent
description: $desc
options:
  displayName: $displayName
  id: $agentId
---

$($parsed.Body)
"@
    Write-Utf8NoBom (Join-Path $dotKilo $agentFile.Name) $kiloContent
}

# Sync root protocol docs (CONTRACT.md, ORCHESTRATION.md, ORCHESTRATOR.md, PROFILES.md)
$docsToSync = @("CONTRACT.md", "ORCHESTRATION.md", "ORCHESTRATOR.md", "PROFILES.md")
foreach ($doc in $docsToSync) {
    $srcDoc = Join-Path $setupRepoRoot $doc
    if (Test-Path $srcDoc) {
        $targetDoc = Join-Path $TargetWorkspace $doc
        Copy-Item -Force $srcDoc $targetDoc
    }
}

# Safely handle AGENTS.md: NEVER clobber existing instructions
$targetAgentsMd = Join-Path $TargetWorkspace "AGENTS.md"
$srcAgentsMd = Join-Path $setupRepoRoot "AGENTS.md"
if (Test-Path $targetAgentsMd) {
    $existingAgentsContent = Read-Utf8 $targetAgentsMd
    if ($existingAgentsContent -notmatch 'Universal Orchestrator|RikkaHub-compatible') {
        $policyAppend = @'


## Multi-Agent Universal Orchestrator Protocol
Any active agent functions as the Universal Orchestrator.
- Triage before tokens: small (solo), medium (solo + cold critic pass), large (full protocol: planner -> fan-out -> critic -> merger).
- Follow CONTRACT.md, ORCHESTRATION.md (v6.1+ merger routing, task groups, per-group review), PROFILES.md, and Code-Quality Gates v4 (15 gates, incl. Gate 15 `tsc`) in `knowledge/code-quality.md`.
- Maintain disk state in `tasks/UNIT_LEDGER.md`; re-dispatch/reinject a failed role up to 10 sequential failures at max timeout (`1800s`). Where report and disk disagree, disk wins.
- Definition of Done (hard gate): software repos carry `CONSTITUTION.md` + `scripts/check.sh` (fast, no network, no Docker, scratch DB only); RED-first behaviour changes; no commit while red; push only after critic PASS.
- Follow Python policy: enforce `uv` (`uv init`, `uv add`, `uv run`).
- Follow UI/Design policy: use `ai-design-workflow`, `hallmark`, and the `impeccable` craft-loop skill for visual/UI tasks.
- Keep commits orchestrator-only and tagged with `[run <runid>]`.
'@
        Write-Utf8NoBom $targetAgentsMd ($existingAgentsContent + $policyAppend)
        Write-Host "  Appended Multi-Agent protocol to existing AGENTS.md." -ForegroundColor Green
    } else {
        Write-Host "  Existing AGENTS.md already contains Multi-Agent protocol." -ForegroundColor Green
    }
} else {
    Copy-Item -Force $srcAgentsMd $targetAgentsMd
    Write-Host "  Copied AGENTS.md to target workspace." -ForegroundColor Green
}

# Sync knowledge base
$srcKnowledge = Join-Path $setupRepoRoot "knowledge"
if (Test-Path $srcKnowledge) {
    $targetKnowledge = Join-Path $TargetWorkspace "knowledge"
    New-Item -ItemType Directory -Force -Path $targetKnowledge | Out-Null
    Copy-Item -Recurse -Force "$srcKnowledge\*" $targetKnowledge
    Write-Host "  Knowledge tree synced to $targetKnowledge." -ForegroundColor Green
}

# Sync .mcp.json if not present
$rootMcpTarget = Join-Path $TargetWorkspace ".mcp.json"
if (-not (Test-Path $rootMcpTarget)) {
    $rootMcpContent = @'
{
  "mcpServers": {
    "youdotcom": {
      "type": "http",
      "url": "https://api.you.com/mcp"
    },
    "googleStitch": {
      "type": "http",
      "url": "https://stitch.googleapis.com/mcp",
      "headers": {
        "X-Goog-Api-Key": "${GOOGLE_STITCH_API_KEY}"
      }
    },
    "21stdev": {
      "type": "http",
      "url": "https://21st.dev/api/mcp",
      "headers": {
        "x-api-key": "${TWENTYFIRST_API_KEY}"
      }
    },
    "penpot": {
      "type": "http",
      "url": "https://design.penpot.app/mcp/stream?userToken=PASTE_FRESH_TOKEN_FROM_PENPOT"
    }
  }
}
'@
    Write-Utf8NoBom $rootMcpTarget $rootMcpContent
}

Write-Host "[6/6] Environment setup successfully completed!" -ForegroundColor Green
Write-Host "==========================================================================" -ForegroundColor Cyan
Write-Host "Multi-Agent Workflow is configured globally and for target workspace." -ForegroundColor Cyan
Write-Host "Harnesses: Antigravity IDE, Claude Code, GitHub Copilot, Codex, Kilo Code." -ForegroundColor Cyan
Write-Host "==========================================================================" -ForegroundColor Cyan
