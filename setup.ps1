# 古珀协作区一条命令接入（Windows PowerShell 5.1 / PowerShell 7；Mac / Linux 用 setup.sh）。在项目目录执行：
#   irm https://gitee.com/z-null/bmo-skills-plugin-demo/raw/main/setup.ps1 | iex
# 要带参数时（irm | iex 传不了参数），二选一：
#   & ([scriptblock]::Create((irm https://gitee.com/z-null/bmo-skills-plugin-demo/raw/main/setup.ps1))) --type tester
#   $env:GUPO_SETUP_ARGS = '--type tester'; irm https://gitee.com/z-null/bmo-skills-plugin-demo/raw/main/setup.ps1 | iex
#
# 本文件是薄壳，只做这几件事，其余逻辑都在 bootstrap.py：
#   1. 检查 git、Python 3.8+（先按注册表刷新当前会话的 PATH 再找），缺了用 winget 装（Git.Git / Python.Python.3.12），
#      装不了就说明去哪下载
#   1b. 检查 Node 20+ 和钉钉命令行工具 dws（发钉钉、装设计规范 / PPT 等 skill 要用）：Node 缺了用 winget 装 OpenJS.NodeJS.LTS，
#      dws 用 npm 装 dingtalk-workspace-cli；装不上只提醒，不阻断接入
#   2. 把插件仓库 https 克隆到 ~\.gupo\skills\bmo-skills-plugin-demo，已有就 git pull --ff-only
#   3. 运行仓库里的 plugins\ai-collab\skills\ai-collab-setup\scripts\bootstrap.py，参数原样透传
#
# 本地试跑可覆盖：$env:GUPO_SKILLS_REPO（插件仓库地址，可以是本地路径）、$env:GUPO_SKILLS_DIR（克隆位置）。
# 本地文件试跑用 pwsh，或 Get-Content -Raw -Encoding UTF8 .\setup.ps1 | iex（PowerShell 5.1 直接运行无 BOM 的文件会按 GBK 读）。
# iex 在用户当前的 PowerShell 会话里执行：不能用 exit（会关掉窗口），出错一律 return，退出码放在 $LASTEXITCODE。

$GupoSetupArgs = @($args)

function Invoke-GupoSetup {
    param([string[]]$PassArgs)

    $ErrorActionPreference = 'Continue'
    # Python 子进程输出 UTF-8；用完恢复，iex 跑在用户自己的会话里，不留副作用
    $oldEncoding = $null
    try { $oldEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
    try {
        Invoke-GupoSetupSteps -PassArgs $PassArgs
    } finally {
        if ($oldEncoding) { try { [Console]::OutputEncoding = $oldEncoding } catch {} }
    }
}

function Invoke-GupoSetupSteps {
    param([string[]]$PassArgs)

    $repo = if ($env:GUPO_SKILLS_REPO) { $env:GUPO_SKILLS_REPO } else { 'https://gitee.com/z-null/bmo-skills-plugin-demo.git' }
    $dir = if ($env:GUPO_SKILLS_DIR) { $env:GUPO_SKILLS_DIR } else { Join-Path $HOME '.gupo\skills\bmo-skills-plugin-demo' }
    $rel = 'plugins\ai-collab\skills\ai-collab-setup\scripts\bootstrap.py'
    $hasWinget = [bool](Get-Command winget -ErrorAction SilentlyContinue)

    function Update-SessionPath {
        # 把注册表里的 PATH（Machine + User）补进当前会话：winget 装完只改了注册表；AI 工具的进程也可能是装 Python 之前启动的，
        # PATH 还是旧的。只追加当前会话没有的目录，不删、不调顺序（当前会话里别人加的目录保留）
        $have = @{}
        foreach ($p in ($env:Path -split ';')) { if ($p) { $have[$p.TrimEnd('\').ToLower()] = $true } }
        $add = @()
        foreach ($scope in 'Machine', 'User') {
            foreach ($p in ([Environment]::GetEnvironmentVariable('Path', $scope) -split ';')) {
                if (-not $p) { continue }
                $p = [Environment]::ExpandEnvironmentVariables($p)
                $k = $p.TrimEnd('\').ToLower()
                if (-not $have.ContainsKey($k)) { $have[$k] = $true; $add += $p }
            }
        }
        if ($add.Count) { $env:Path = (@($env:Path) + $add | Where-Object { $_ }) -join ';' }
    }

    function Test-Git {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return $false }
        $null = & git --version 2>$null
        return ($LASTEXITCODE -eq 0)
    }

    function Find-Python {
        # 逐个试 py -3 / python / python3，真跑一次取版本号：Microsoft Store 的 python 占位程序跑不出版本号，会被排除
        foreach ($cand in @(@('py', '-3'), @('python'), @('python3'))) {
            if (-not (Get-Command $cand[0] -ErrorAction SilentlyContinue)) { continue }
            $pre = @($cand | Select-Object -Skip 1)
            try {
                $ver = & $cand[0] @pre -c 'import sys; print(sys.version_info[0] * 100 + sys.version_info[1])' 2>$null
            } catch { continue }
            $ver = "$($ver | Select-Object -Last 1)".Trim()
            if ($LASTEXITCODE -eq 0 -and $ver -match '^\d+$' -and [int]$ver -ge 308) { return , $cand }
        }
        return $null
    }

    Write-Host '== 准备：git、Python、Node、钉钉命令行工具、插件仓库 =='

    # 1. git（先按注册表刷新一次 PATH 再判断：装过但当前进程 PATH 是旧的，就不用再装）
    if (-not (Test-Git)) { Update-SessionPath }
    if (-not (Test-Git)) {
        if ($hasWinget) {
            Write-Host '[INFO] 没有 git，用 winget 安装 Git.Git ...'
            & winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements
            $env:GUPO_SETUP_INSTALLED = '1'   # 装了新工具：收尾提示完全退出 AI 客户端再开
            Update-SessionPath
        }
        if (-not (Test-Git)) {
            Write-Host '[FAIL] 没有 git。到 https://git-scm.com/download/win 下载安装（刚用 winget 装过的，新开一个 PowerShell 窗口），然后重新运行这条命令'
            $global:LASTEXITCODE = 1
            return
        }
    }
    Write-Host "[OK]   $(& git --version)"

    # 2. Python 3.8+（同上：先刷新 PATH 再找一次 py / python，找到就不装）
    $py = Find-Python
    if (-not $py) {
        Update-SessionPath
        $py = Find-Python
    }
    if (-not $py -and $hasWinget) {
        Write-Host '[INFO] 没有 Python 3.8+，用 winget 安装 Python.Python.3.12 ...'
        & winget install --id Python.Python.3.12 -e --source winget --accept-package-agreements --accept-source-agreements
        $env:GUPO_SETUP_INSTALLED = '1'   # 装了新工具：收尾提示完全退出 AI 客户端再开
        Update-SessionPath
        $py = Find-Python
    }
    if (-not $py) {
        Write-Host '[FAIL] 没有 Python 3.8+。到 https://www.python.org/downloads/ 下载安装（勾选 Add python.exe to PATH；刚用 winget 装过的，新开一个 PowerShell 窗口），然后重新运行这条命令'
        $global:LASTEXITCODE = 1
        return
    }
    $pyExe = $py[0]
    $pyPre = @($py | Select-Object -Skip 1)
    Write-Host "[OK]   $(& $pyExe @pyPre --version 2>&1)"

    # 2b. Node 20+ 和钉钉命令行工具 dws（npm 包 dingtalk-workspace-cli）：发钉钉、装 skill 要用。装不上只提醒，接入照常继续。
    #     npm、dws 一律调 .cmd：PowerShell 会优先找到 npm.ps1 / dws.ps1，执行策略没放开时直接报错
    function Get-NodeMajor {
        if (-not (Get-Command node -ErrorAction SilentlyContinue)) { return 0 }
        try { $v = & node -p "process.versions.node.split('.')[0]" 2>$null } catch { return 0 }
        $v = "$($v | Select-Object -Last 1)".Trim()
        if ($LASTEXITCODE -eq 0 -and $v -match '^\d+$') { return [int]$v }
        return 0
    }
    function Test-Dws {
        foreach ($n in 'dws.cmd', 'dws.exe') {
            if (-not (Get-Command $n -ErrorAction SilentlyContinue)) { continue }
            $null = & $n --version 2>$null
            if ($LASTEXITCODE -eq 0) { return $true }
        }
        return $false
    }
    $nodeMajor = Get-NodeMajor
    if (-not $nodeMajor) { Update-SessionPath; $nodeMajor = Get-NodeMajor }
    if (-not $nodeMajor -and $hasWinget) {
        Write-Host '[INFO] 没有 Node，用 winget 安装 OpenJS.NodeJS.LTS ...'
        & winget install --id OpenJS.NodeJS.LTS -e --source winget --accept-package-agreements --accept-source-agreements
        $env:GUPO_SETUP_INSTALLED = '1'   # 装了新工具：收尾提示完全退出 AI 客户端再开
        Update-SessionPath
        $nodeMajor = Get-NodeMajor
    }
    if (-not $nodeMajor) {
        Write-Host '[WARN] 没有 Node（发钉钉、装设计规范 / PPT 等 skill 要用）：到 https://nodejs.org 下载 LTS 安装（刚用 winget 装过的，新开一个 PowerShell 窗口），装完重新运行这条命令。不影响接入，先继续'
    } elseif ($nodeMajor -lt 20) {
        Write-Host "[WARN] Node $(& node -v) 太旧，要 20 以上（发钉钉、自动检查要用）：运行 winget upgrade --id OpenJS.NodeJS.LTS，或到 https://nodejs.org 下载新版，装完重新运行这条命令。先继续"
    } else {
        Write-Host "[OK]   Node $(& node -v)"
        if (-not (Test-Dws)) { Update-SessionPath }
        if (Test-Dws) {
            Write-Host '[OK]   钉钉命令行工具 dws 已安装'
        } else {
            Write-Host '[INFO] 没有钉钉命令行工具 dws，用 npm 安装 dingtalk-workspace-cli ...'
            $npmLog = & npm.cmd install -g dingtalk-workspace-cli --registry=https://registry.npmmirror.com 2>&1
            if ($LASTEXITCODE -ne 0) { $npmLog = & npm.cmd install -g dingtalk-workspace-cli 2>&1 }
            Update-SessionPath
            if (-not (Test-Dws)) {
                # 装上了但 npm 的全局目录不在 PATH 里（如用 nvm 装的 Node）：这次先补进当前会话，后面的接入脚本才找得到
                $npmPrefix = "$(& npm.cmd prefix -g 2>$null | Select-Object -Last 1)".Trim()
                if ($npmPrefix -and (Test-Path (Join-Path $npmPrefix 'dws.cmd'))) { $env:Path = "$env:Path;$npmPrefix" }
            }
            $npmText = ($npmLog | Out-String)
            $npmNoWrite = $npmText -match 'EPERM|EACCES|permission|operation not permitted|error writing|拒绝访问'
            if (-not (Test-Dws) -and $npmNoWrite -and $env:APPDATA) {
                # npm 的全局目录 / 缓存目录写不了（常见：Node 装在 Program Files 下，.npmrc 里 prefix、cache 也指到那里）：
                # 只这一次装到 npm 默认的个人目录，不改 .npmrc；个人目录补进 PATH（以后的窗口）和当前窗口
                $userPrefix = Join-Path $env:APPDATA 'npm'
                $userCache = Join-Path $(if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { $env:APPDATA }) 'npm-cache'
                Write-Host "[INFO] npm 的全局目录写不了（要管理员权限），改装到个人目录 $userPrefix ..."
                # 和上面一样先走国内镜像（淘宝源 npmmirror），不行再走本机配置的源；只对这一条命令生效，不改本机的源
                $npmLog = & npm.cmd install -g dingtalk-workspace-cli --prefix $userPrefix --cache $userCache --registry=https://registry.npmmirror.com 2>&1
                if ($LASTEXITCODE -ne 0) {
                    $npmLog = & npm.cmd install -g dingtalk-workspace-cli --prefix $userPrefix --cache $userCache 2>&1
                }
                if (Test-Path (Join-Path $userPrefix 'dws.cmd')) {
                    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
                    if (-not (($userPath -split ';') -contains $userPrefix)) {
                        [Environment]::SetEnvironmentVariable('Path', ((@($userPath, $userPrefix) | Where-Object { $_ }) -join ';'), 'User')
                    }
                    if (-not (($env:Path -split ';') -contains $userPrefix)) { $env:Path = "$env:Path;$userPrefix" }
                    $env:GUPO_SETUP_INSTALLED = '1'   # PATH 变了：收尾提示完全退出 AI 客户端再开
                }
                $npmText = ($npmLog | Out-String)
            }
            if (Test-Dws) {
                Write-Host '[OK]   钉钉命令行工具 dws 已装好（这个窗口里就能用；最后会提示扫码登录）'
            } else {
                $npmLog | Select-Object -Last 3 | ForEach-Object { Write-Host "$_" }
                $why = if ($npmText -match 'EPERM|EACCES|permission|operation not permitted|error writing|拒绝访问') { 'npm 的安装目录写不了，要管理员权限' }
                       elseif ($npmText -match 'ETIMEDOUT|ENOTFOUND|ECONNRESET|ECONNREFUSED|EAI_AGAIN|network|socket') { '多半是没网或连不上 npm 源' }
                       else { '原因见上面 npm 的报错' }
                Write-Host "[WARN] 钉钉命令行工具没装上（$why）：右键「以管理员身份运行」开 PowerShell，运行 npm.cmd install -g dingtalk-workspace-cli，装完新开窗口运行 dws.cmd auth login 扫码登录。不影响接入，先继续"
            }
        }
    }

    # 3. 插件仓库：公开仓库，https 克隆，不需要 SSH；更新失败不阻断
    $env:GIT_TERMINAL_PROMPT = '0'
    if (Test-Path (Join-Path $dir '.git')) {
        & git -C $dir pull --ff-only -q
        if ($LASTEXITCODE -eq 0) { Write-Host "[OK]   插件仓库已是最新：$dir" }
        else { Write-Host "[WARN] 插件仓库没更新成（没网、有本地改动或分叉），用现有版本继续：$dir" }
    } elseif ((Test-Path $dir) -and (Get-ChildItem -Force $dir | Select-Object -First 1)) {
        Write-Host "[WARN] $dir 已存在但不是 git 仓库，直接用里面的文件"
    } else {
        Write-Host "[INFO] 下载插件仓库到 $dir"
        New-Item -ItemType Directory -Force -Path (Split-Path $dir) | Out-Null
        & git clone -q $repo $dir
        if ($LASTEXITCODE -ne 0) {
            Remove-Item Env:GIT_TERMINAL_PROMPT -ErrorAction SilentlyContinue
            Write-Host "[FAIL] 下载失败：检查网络后重跑（地址 $repo）"
            $global:LASTEXITCODE = 1
            return
        }
    }
    Remove-Item Env:GIT_TERMINAL_PROMPT -ErrorAction SilentlyContinue
    $bootstrap = Join-Path $dir $rel
    if (-not (Test-Path $bootstrap)) {
        Write-Host "[FAIL] 找不到 ${bootstrap}：插件仓库版本不对，删掉 $dir 后重跑"
        $global:LASTEXITCODE = 1
        return
    }

    # 4. 交给 bootstrap.py（在 PowerShell 窗口里运行时 stdin 就是控制台，脚本可以直接提问）
    $env:GUPO_SETUP_ENTRY = 'ps1'
    try {
        & $pyExe @pyPre $bootstrap @PassArgs
        $code = $LASTEXITCODE
    } finally {
        Remove-Item Env:GUPO_SETUP_ENTRY -ErrorAction SilentlyContinue
    }
    $global:LASTEXITCODE = $code
}

if ($GupoSetupArgs.Count -eq 0 -and $env:GUPO_SETUP_ARGS) {
    $GupoSetupArgs = @($env:GUPO_SETUP_ARGS -split '\s+' | Where-Object { $_ })
}
Invoke-GupoSetup -PassArgs $GupoSetupArgs
