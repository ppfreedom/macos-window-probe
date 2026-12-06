#!/bin/bash
# 依次跑七个场景，每个场景起一个受保护窗口、截一帧、判定窗口是否出现在捕获帧里。
# 结果全部写进 results/，跑完把这个目录打包发回来即可。

set -u

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR" || exit 1

if [ ! -x ./victim ] || [ ! -x ./capture ]; then
    echo "缺少 victim 或 capture，请先解压完整包。"
    exit 1
fi

# 从浏览器下载的文件带隔离属性，会触发 Gatekeeper 拦截。
xattr -d com.apple.quarantine victim capture 2>/dev/null
chmod +x victim capture run.sh 2>/dev/null

SYSVER=$(sw_vers -productVersion)
echo "macOS $SYSVER"
case "$SYSVER" in
    1[4-9].*|2[0-9].*) ;;
    *)
        echo "本工具需要 macOS 14 或更高版本。"
        exit 1
        ;;
esac

mkdir -p results

# 先把环境写进结果，否则回收的包里看不出是什么系统版本、什么机型。
sw_vers > results/00-env.txt 2>&1
uname -m >> results/00-env.txt 2>&1
system_profiler SPDisplaysDataType 2>/dev/null | grep -E "Resolution|Chipset|Display Type" >> results/00-env.txt

echo
echo "=============================================================="
echo "第一次运行会请求「录制屏幕」权限。"
echo "系统弹出权限框时请点「允许」。"
echo "如果没有弹框，去 系统设置 > 隐私与安全性 > 屏幕录制，"
echo "手动把 Terminal（或你用的终端）勾上，然后重跑本脚本。"
echo "=============================================================="
echo
echo "准备好后按回车，先做一次授权探测..."
read -r _

./capture --list > results/00-window-list.txt 2>&1
if grep -qi "denied\|not authorized\|failed" results/00-window-list.txt; then
    echo "没有拿到屏幕录制权限，内容如下："
    cat results/00-window-list.txt
    echo
    echo "授权后再重跑一次 bash run.sh"
    exit 1
fi
echo "授权正常。按回车开始截图测试..."
read -r _

# 每个场景：起窗口 -> 等 3 秒让窗口完成绘制 -> 截一帧 -> 杀掉窗口。
run_case() {
    local name="$1"
    shift
    echo
    echo "--- $name ($*)"
    ./victim "$@" > "results/$name-victim.log" 2>&1 &
    local pid=$!
    sleep 3
    ./capture --expect=FF00FF --out="results/$name.png" > "results/$name.txt" 2>&1
    grep -E "verdict|matched=|ratio=" "results/$name.txt" || echo "采集失败，见 results/$name.txt"
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    sleep 1
}

run_case 01-baseline       --mode=none
run_case 02-sharing        --mode=sharing
run_case 03-exclude-cg     --mode=exclude
run_case 04-both           --mode=both
run_case 05-offscreen      --mode=offscreen
run_case 06-transparent    --mode=none --transparent
run_case 07-transparent-exclude --mode=exclude --transparent
run_case 08-exclude-skylight    --mode=exclude-sky
run_case 09-both-skylight       --mode=both-sky

echo
echo "================ 汇总 ================"
for f in results/0*.txt; do
    [ -f "$f" ] || continue
    printf "%-28s %s\n" "$(basename "$f" .txt)" "$(grep -h verdict "$f" 2>/dev/null || echo '无判定')"
done
echo "======================================"
echo "把整个 results 目录打包发回来。"