#!/usr/bin/env bash
# 古珀协作区一条命令接入（Mac / Linux；Windows 用 setup.ps1）。在项目目录执行：
#   curl -fsSL https://gitee.com/z-null/bmo-skills-plugin-demo/raw/main/setup.sh | bash
#   curl -fsSL https://gitee.com/z-null/bmo-skills-plugin-demo/raw/main/setup.sh | bash -s -- --type tester
#
# 本文件是薄壳，只做这几件事，其余逻辑都在 bootstrap.py：
#   1. 检查 git、Python 3.8+，缺了尽量帮着装，装不了就说明去哪下载
#   1b. 检查 Node 20+ 和钉钉命令行工具 dws（发钉钉、装设计规范 / PPT 等 skill 要用），缺了尽量帮着装；装不上只提醒，不阻断接入
#   2. 把插件仓库 https 克隆到 ~/.gupo/skills/bmo-skills-plugin-demo，已有就 git pull --ff-only
#   3. 运行仓库里的 plugins/ai-collab/skills/ai-collab-setup/scripts/bootstrap.py，参数原样透传
#      （放在 skill 目录里：Claude Code 插件缓存只有 plugins/ai-collab，ai-collab-setup skill 也调它）
#
# 本地试跑可覆盖：GUPO_SKILLS_REPO（插件仓库地址，可以是本地路径或 file://）、GUPO_SKILLS_DIR（克隆位置）。
# 整个流程包在 main 里、最后一行才调用：curl | bash 时保证脚本全部读完再执行。

main() {
  local repo="${GUPO_SKILLS_REPO:-https://gitee.com/z-null/bmo-skills-plugin-demo.git}"
  local dir="${GUPO_SKILLS_DIR:-$HOME/.gupo/skills/bmo-skills-plugin-demo}"
  local rel="plugins/ai-collab/skills/ai-collab-setup/scripts/bootstrap.py"
  local os
  os="$(uname -s 2>/dev/null || echo unknown)"

  echo "== 准备：git、Python、Node、钉钉命令行工具、插件仓库 =="

  # 1. git（Mac 上 /usr/bin/git 是占位程序，没装命令行工具时会失败，所以要真跑一次）
  if ! git --version >/dev/null 2>&1; then
    case "$os" in
      Darwin)
        echo "[FAIL] 没有 git。已弹出「命令行开发者工具」安装窗口，点安装，装完后重新运行这条命令"
        xcode-select --install >/dev/null 2>&1 || true ;;
      Linux)
        echo "[FAIL] 没有 git。先安装：Debian / Ubuntu 运行 sudo apt install -y git，CentOS / RHEL 运行 sudo yum install -y git，装完重新运行" ;;
      *)
        echo "[FAIL] 没有 git。到 https://git-scm.com/downloads 下载安装，装完重新运行（Windows 建议在 PowerShell 里用 setup.ps1）" ;;
    esac
    return 1
  fi
  echo "[OK]   $(git --version)"

  # 2. Python 3.8+（Windows 的 Git Bash 里可能只有 py 启动器）
  local py=()
  find_python() {
    py=()
    local c
    for c in python3 python; do
      if command -v "$c" >/dev/null 2>&1 \
        && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
        py=("$c"); return 0
      fi
    done
    if command -v py >/dev/null 2>&1 \
      && py -3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
      py=(py -3); return 0
    fi
    return 1
  }
  if ! find_python; then
    if [ "$os" = "Darwin" ] && command -v brew >/dev/null 2>&1; then
      echo "[INFO] 没有 Python 3.8+，用 Homebrew 安装：brew install python"
      brew install python && hash -r
      find_python
    fi
  fi
  if [ ${#py[@]} -eq 0 ]; then
    case "$os" in
      Darwin) echo "[FAIL] 没有 Python 3.8+。到 https://www.python.org/downloads/ 下载安装包，装完重新运行" ;;
      Linux)  echo "[FAIL] 没有 Python 3.8+。Debian / Ubuntu 运行 sudo apt install -y python3，CentOS / RHEL 运行 sudo yum install -y python3，装完重新运行" ;;
      *)      echo "[FAIL] 没有 Python 3.8+。到 https://www.python.org/downloads/ 下载安装，装完重新运行" ;;
    esac
    return 1
  fi
  echo "[OK]   $("${py[@]}" --version 2>&1)"

  # 2b. Node 20+ 和钉钉命令行工具 dws（npm 包 dingtalk-workspace-cli）：发钉钉、装 skill 要用。
  #     缺了尽量帮着装（Mac 有 Homebrew 时 brew install node；dws 用 npm 装，先走国内镜像再走官方源）；装不上只提醒，接入照常继续
  node_major() { node -p 'process.versions.node.split(".")[0]' 2>/dev/null; }
  local nm
  nm="$(node_major)"
  if [ -z "$nm" ] && [ "$os" = "Darwin" ] && command -v brew >/dev/null 2>&1; then
    echo "[INFO] 没有 Node，用 Homebrew 安装：brew install node"
    brew install node && hash -r
    nm="$(node_major)"
  fi
  if [ -z "$nm" ]; then
    case "$os" in
      Darwin) echo "[WARN] 没有 Node（发钉钉、装设计规范 / PPT 等 skill 要用）：到 https://nodejs.org 下载 LTS 安装包，装完重新运行这条命令。不影响接入，先继续" ;;
      Linux)  echo "[WARN] 没有 Node（发钉钉、装 skill 要用）：按 https://nodejs.org 的说明装 20 以上的版本，装完重新运行这条命令。不影响接入，先继续" ;;
      *)      echo "[WARN] 没有 Node（发钉钉、装 skill 要用）：到 https://nodejs.org 下载 LTS 安装，装完重新运行这条命令。不影响接入，先继续" ;;
    esac
  elif [ "$nm" -lt 20 ]; then
    local np how
    np="$(command -v node)"
    case "$np" in   # 用版本管理工具的：brew 另装一份没用（PATH 里还是先找到它管的那份）
      */.nvm/*) how="你用 nvm 管理 node：运行 nvm install 20 && nvm alias default 20" ;;
      *fnm*)    how="你用 fnm 管理 node：运行 fnm install 20 && fnm default 20" ;;
      */.volta/*) how="你用 volta 管理 node：运行 volta install node@20" ;;
      */.asdf/*) how="你用 asdf 管理 node：运行 asdf install nodejs latest:20 && asdf global nodejs latest:20" ;;
      *) how="Mac 有 Homebrew 运行 brew upgrade node，否则到 https://nodejs.org 下载新版" ;;
    esac
    echo "[WARN] Node $(node -v) 太旧，要 20 以上（发钉钉、自动检查要用）：$how，装完新开终端重新运行这条命令。先继续"
  else
    echo "[OK]   Node $(node -v)"
    # PATH 里没有，但别的 node 版本下、或 WorkBuddy 自带了一份：直接用，不再装
    local found=""
    if ! dws --version >/dev/null 2>&1; then
      for f in "$HOME"/.nvm/versions/node/*/bin/dws "$HOME"/.volta/bin/dws "$HOME"/.asdf/installs/nodejs/*/bin/dws \
               "$HOME"/.local/share/fnm/node-versions/*/installation/bin/dws \
               "$HOME/Library/Application Support/fnm/node-versions/"*/installation/bin/dws \
               "$HOME"/.workbuddy/binaries/node/cli-connector-packages/lib/node_modules/dingtalk-workspace-cli/vendor/dws \
               "$HOME"/.workbuddy-ai/binaries/node/cli-connector-packages/lib/node_modules/dingtalk-workspace-cli/vendor/dws; do
        [ -x "$f" ] && found="$f"
      done
    fi
    if dws --version >/dev/null 2>&1; then
      echo "[OK]   钉钉命令行工具 dws 已安装"
    elif [ -n "$found" ]; then
      echo "[OK]   钉钉命令行工具 dws 已有：$found（不在当前 PATH 里，协作区脚本会自己找到，不再重装）"
    else
      echo "[INFO] 没有钉钉命令行工具 dws，用 npm 安装 dingtalk-workspace-cli ..."
      local npmlog
      npmlog="$(npm install -g dingtalk-workspace-cli --registry=https://registry.npmmirror.com 2>&1)" \
        || npmlog="$(npm install -g dingtalk-workspace-cli 2>&1)"
      hash -r
      if dws --version >/dev/null 2>&1; then
        echo "[OK]   钉钉命令行工具 dws 已装好（最后会提示扫码登录）"
      else
        echo "$npmlog" | tail -3
        echo "[WARN] 钉钉命令行工具没装上（多半是没网，或没有全局安装的权限）：在终端运行 npm install -g dingtalk-workspace-cli"
        echo "       （提示权限不够就在前面加 sudo），装完运行 dws auth login 扫码登录。不影响接入，先继续"
      fi
    fi
  fi

  # 3. 插件仓库：公开仓库，https 克隆，不需要 SSH；更新失败不阻断
  if [ -d "$dir/.git" ]; then
    if GIT_TERMINAL_PROMPT=0 git -C "$dir" pull --ff-only -q; then
      echo "[OK]   插件仓库已是最新：$dir"
    else
      echo "[WARN] 插件仓库没更新成（没网、有本地改动或分叉），用现有版本继续：$dir"
    fi
  elif [ -e "$dir" ] && [ -n "$(ls -A "$dir" 2>/dev/null)" ]; then
    echo "[WARN] $dir 已存在但不是 git 仓库，直接用里面的文件"
  else
    echo "[INFO] 下载插件仓库到 $dir"
    mkdir -p "$(dirname "$dir")"
    if ! GIT_TERMINAL_PROMPT=0 git clone -q "$repo" "$dir"; then
      echo "[FAIL] 下载失败：检查网络后重跑（地址 $repo）"
      return 1
    fi
  fi
  if [ ! -f "$dir/$rel" ]; then
    echo "[FAIL] 找不到 $dir/$rel：插件仓库版本不对，删掉 $dir 后重跑"
    return 1
  fi

  # 4. 交给 bootstrap.py。curl | bash 时 stdin 是脚本管道，不传给 Python（Mac / Linux 上它会自己改从 /dev/tty 读输入）
  export GUPO_SETUP_ENTRY=sh
  if [ -t 0 ]; then
    "${py[@]}" "$dir/$rel" "$@"
    return
  fi
  case "$os" in
    MINGW*|MSYS*|CYGWIN*)
      # Windows 的 Git Bash：Windows 版 Python 不认识 /dev/tty，自己打不开终端。
      # bash 认识，所以由 bash 打开终端交给 Python 当输入，Python 才能逐项提问。
      # 只在真人终端里这么做（标准输出是终端）；AI 工具里没有终端，照旧只预览、列出要决定的事。
      if [ -t 1 ] && (: </dev/tty) 2>/dev/null; then
        GUPO_WIN_TTY=1 PYTHONUNBUFFERED=1 PYTHONIOENCODING=utf-8 "${py[@]}" "$dir/$rel" "$@" </dev/tty
        return
      fi ;;
  esac
  "${py[@]}" "$dir/$rel" "$@" </dev/null
}

main "$@"
