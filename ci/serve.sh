#!/bin/bash
# 测试机只排一次队，拿到后一直开着（最多 5 个半小时）：每 5 秒看一次 main，有新提交就跑一轮 ci/round.sh；main 上出现 ci/stop 这个文件就关机
# 先把自己拷到 /tmp 再运行：换新代码时这个文件会被改，bash 边读边执行会出错
if [ "$0" != /tmp/serve.sh ]; then cd "$(dirname "$0")/.."; cp ci/serve.sh /tmp/serve.sh; exec bash /tmp/serve.sh; fi
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false; killall WindowManager
END=$(( $(date +%s) + 330 * 60 )); LAST=""
while [ "$(date +%s)" -lt "$END" ]; do
  if git fetch -q origin ux-check 2> /dev/null; then
    NEW=$(git rev-parse FETCH_HEAD)
    git cat-file -e "$NEW:ci/stop" 2> /dev/null && exit 0
    if [ "$NEW" != "$LAST" ]; then git reset -q --hard "$NEW"; echo "== $(date '+%H:%M:%S') $NEW"; bash ci/round.sh "$NEW"; LAST=$NEW; fi
  fi
  sleep 5
done
