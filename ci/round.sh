#!/bin/bash
# 跑一轮：编译 → 用 install.sh 装进"应用程序" → 模拟操作并截图 → 结果推到 ci-shots 分支 → 全部通过就把安装包发布到 Releases
# 用法：bash ci/round.sh 提交号
cd "$(dirname "$0")/.."
for a in AlignMac WindowTabs Alpha Beta Gamma Delta; do pkill -x $a; done
# 有的测试机上，系统管图标的服务是卡死的 → 重启它
sudo pkill -9 iconservicesagent; sudo pkill -9 iconservicesd; killall Dock
# 上一轮测试可能半路被停掉 → 把它留下的窗口、深色模式清掉
pkill -9 -x TextEdit; pkill -9 -x Safari; pkill -9 -x Terminal; pkill -9 -x "System Settings"
osascript -e 'tell app "Finder" to close every window' -e 'tell app "System Events" to tell appearance preferences to set dark mode to false'
defaults write -g NSQuitAlwaysKeepsWindows -bool false; rm -rf ~/Library/Saved\ Application\ State; sleep 3
rm -rf shots; mkdir -p shots; echo "$1" > shots/sha.txt; sw_vers > shots/machine.txt
if bash ci/build.sh test > shots/build.txt 2>&1; then
  ( cd build && ditto -c -k --keepParent AlignMac.app AlignMac.zip )
  AM_ZIP=$PWD/build/AlignMac.zip AM_NOOPEN=1 bash install.sh > shots/install.txt 2>&1
  if [ ! -d /Applications/WindowTabs.app ]; then
    curl -fsSL -o /tmp/wt.zip https://github.com/Solomenn/mac-window-tabs/releases/download/latest/WindowTabs.zip && ditto -x -k /tmp/wt.zip /Applications/
  fi
  sudo python3 ci/grant.py "$PWD" > shots/grant.txt 2>&1
  perl -e 'alarm 2400; exec @ARGV' bash ci/test.sh > shots/trace.txt 2>&1
  if grep -q "，0 项没通过" shots/result.txt; then
    gh release view latest > /dev/null 2>&1 && gh release upload latest build/AlignMac.zip --clobber \
      || gh release create latest build/AlignMac.zip --title "AlignMac 最新版" --notes "用 README 里的一行命令安装。"
    echo "已发布 $1" >> shots/result.txt
  fi
else
  echo "编译失败" > shots/result.txt
fi
( cd shots && git init -q -b ci-shots && git -c core.quotepath=off add -A \
  && git -c user.name="github-actions[bot]" -c user.email="github-actions[bot]@users.noreply.github.com" commit -qm "shots $1" \
  && git push -qf "https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}" ci-shots )
