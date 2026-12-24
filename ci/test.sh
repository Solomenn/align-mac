#!/bin/bash
# 在真 Mac 上像用户一样操作 AlignMac：点面板、打字、恢复布局、调整窗口；每一步截图，结果写进 shots/result.txt
set -x
cd "$(dirname "$0")/.."
S=$PWD/shots; B=$PWD/build; PATH=$PATH:/usr/sbin; J=~/Library/Application\ Support/AlignMac/layouts.json
shot() { screencapture -x "$S/$1.png"; }
say() { echo "$*" >> "$S/result.txt"; }
ok() { if [ "$2" = "$3" ]; then say "PASS $1"; else say "FAIL $1：现在是「$2」，应该是「$3」"; shot "FAIL-$1"; fi; }
find_() { $B/Ctl find "$1"; }
# 找按钮最多等 5 秒：测试机很慢时面板出来得晚
click() { for _ in 1 2 3 4 5 6 7 8 9 10; do P=$(find_ "$1"); [ "$P" = none ] || break; sleep 0.5; done; [ "$P" = none ] && { say "FAIL 找不到按钮「$1」"; shot "FAIL-找不到-$1"; $B/Ctl tree >> "$S/tree.txt"; return 1; }; $B/Mouse click $P; }
hover() { $B/Mouse hover $(find_ "$1"); sleep 0.4; }
opened() { [ "$(find_ 保存当前布局)" = none ] && echo no || echo yes; }
panel() { $B/Mouse hover 600 420; $B/Mouse chord 37 0; for _ in 1 2 3 4 5 6 7 8; do sleep 0.5; [ "$(opened)" = yes ] && break; done; sleep 0.3; }      # ⌃⌥L
names() { python3 -c "
import json;print(','.join(l['name'] for l in json.load(open('$J'))))"; }
count() { python3 -c "
import json;print(len([l for l in json.load(open('$J')) if l['name']=='$1'][0]['windows']))"; }
# 两份窗口清单差不多一样（每个数最多差 2）？
same() { python3 - "$1" "$2" <<'P'
import sys
a,b=[[l.split() for l in x.strip().splitlines()] for x in sys.argv[1:]]
print('yes' if len(a)==len(b) and all(p[0]==q[0] and all(abs(int(m)-int(n))<=2 for m,n in zip(p[1:],q[1:])) for p,q in zip(a,b)) else 'no')
P
}
check() { sleep "${3:-1.5}"; N=$($B/Ctl list); say "$1 之后：$(echo "$N" | tr '\n' ';')"; ok "$1" "$(same "$N" "$2")" yes; }
arrange() {
  $B/Ctl set "Alpha 1" 0 40 500 400; $B/Ctl set "Alpha 2" 520 40 480 260; $B/Ctl set Beta 520 310 480 330; $B/Ctl set Gamma 60 120 700 500
  for w in Gamma "Alpha 2" Beta "Alpha 1"; do $B/Ctl raise "$w"; sleep 0.4; done
}
mess() {
  $B/Ctl set "Alpha 1" 300 200 350 300; $B/Ctl set "Alpha 2" 10 300 700 300; $B/Ctl set Beta 100 60 600 200; $B/Ctl set Gamma 200 90 760 520
  for w in "Alpha 1" Beta "Alpha 2" Gamma; do $B/Ctl raise "$w"; sleep 0.4; done
}
rm -f "$J"; : > "$S/result.txt"


t() { T0=$(perl -MTime::HiRes=time -e "print time"); $B/Ctl find 保存当前布局 > /dev/null; T1=$(perl -MTime::HiRes=time -e "print time"); say "$1 问 AlignMac $(echo "$T1-$T0" | bc) 秒，CPU $(ps -o %cpu= -p $(pgrep -x AlignMac))"; }
sudo python3 ci/grant.py "$PWD" > "$S/grant.txt" 2>&1; sudo pkill tccd; sleep 2
open /Applications/AlignMac.app; sleep 1; t 刚打开1秒; sample AlignMac 2 -file "$S/s1.txt"; sleep 3; t 过几秒; sample AlignMac 2 -file "$S/s2.txt"; t 再问
$B/Mouse key 53 0 0; sleep 1; t 收起后; sample AlignMac 2 -file "$S/s3.txt"
for a in Alpha Beta Gamma; do open $B/$a.app; sleep 1.5; done; arrange; t 开了窗口; $B/Mouse hover 600 420; $B/Mouse chord 37 0; sleep 0.5; sample AlignMac 3 -file "$S/s4.txt"; t 按了快捷键; shot x; cp ~/Library/Logs/AlignMac.log "$S/"
