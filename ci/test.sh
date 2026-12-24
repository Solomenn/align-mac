#!/bin/bash
# 在真 Mac 上像用户一样操作 AlignMac：点面板、打字、恢复布局、调整窗口；每一步截图，结果写进 shots/result.txt
set -x
cd "$(dirname "$0")/.."
S=$PWD/shots; B=$PWD/build; PATH=$PATH:/usr/sbin; J=~/Library/Application\ Support/AlignMac/layouts.json
shot() { screencapture -x "$S/$1.png"; }
say() { echo "$*" >> "$S/result.txt"; }
ok() { if [ "$2" = "$3" ]; then say "PASS $1"; else say "FAIL $1：现在是「$2」，应该是「$3」"; shot "FAIL-$1"; fi; }
find_() { $B/Ctl find "$1"; }
click() { P=$(find_ "$1"); [ "$P" = none ] && { say "FAIL 找不到按钮「$1」"; shot "FAIL-找不到-$1"; $B/Ctl tree >> "$S/tree.txt"; return 1; }; $B/Mouse click $P; }
hover() { $B/Mouse hover $(find_ "$1"); sleep 0.4; }
opened() { [ "$(find_ 保存当前布局)" = none ] && echo no || echo yes; }
panel() { $B/Mouse hover 600 420; $B/Mouse chord 37 0; sleep 0.8; }      # ⌃⌥L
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


opened() { [ "$(find_ 保存当前布局)" = none ] && echo 收起 || echo 开着; }
wins() { $B/Ctl list | tr '\n' ';'; }
esc() { $B/Mouse key 53 0 0; sleep 0.4; }
# A 第一次打开，没有权限
sudo python3 ci/grant.py "$PWD" deny; sudo pkill tccd; sleep 1
open /Applications/AlignMac.app; sleep 3; shot A1-第一次打开
$B/Ctl tree > "$S/tree-A.txt"; P=$(find_ 打开系统设置); say "A 打开系统设置按钮：$P"; $B/Mouse click $P; sleep 1; shot A2-点了打开系统设置1秒; sleep 4; shot A3-点了打开系统设置5秒
osascript -e 'quit app "System Settings"'; pkill -x "System Settings"; pkill -f universalAccessAuthWarn; pkill -x AlignMac; sleep 1
sudo python3 ci/grant.py "$PWD" > "$S/grant.txt" 2>&1; sudo pkill tccd; sleep 2
# B 有权限，什么都没有
rm -f "$J"; defaults delete com.solomenn.alignmac; open /Applications/AlignMac.app; sleep 2.5; shot B1-空面板
click 保存当前布局; sleep 0.6; shot B2-没有窗口时点加号; say "B 没有窗口时点加号：布局文件 $(ls "$J" 2>&1)"; esc
for a in Alpha Beta Gamma; do open $B/$a.app; sleep 1.5; done; sleep 1.5; arrange
$B/Mouse fndown 0 0; sleep 0.8; shot B3-没有布局时按住fn; $B/Mouse fnup 0 0; sleep 0.3
# C 保存 → 起名时按 esc
panel; click 保存当前布局; sleep 0.6; esc; say "C 起名时按 esc 后：$(names)，面板$(opened)"; shot C1-起名时按esc; esc
# D 保存布局 → 调整窗口 → 觉得不好按 ⌘Z
say "D 调整前：$(wins)"; $B/Ctl raise "Alpha 1"; sleep 0.4; panel; shot D1-调整前; click 左半边; sleep 1; say "D 点左半边后：$(wins) 布局：$(names)"; shot D2-点左半边后
$B/Mouse cmd 6 0; sleep 0.8; say "D 按⌘Z后：$(wins) 布局：「$(names)」"; shot D3-按command-Z后; esc
# E 两个布局 → 误点了另一个 → 想回去
arrange; sleep 0.4; panel; click 保存当前布局; sleep 0.4; $B/Mouse type 写代码; $B/Mouse key 36 0 0; sleep 0.4; esc
mess; sleep 0.4; panel; click 保存当前布局; sleep 0.4; $B/Mouse type 看论文; $B/Mouse key 36 0 0; sleep 0.4; esc
$B/Ctl set Beta 640 420 360 240; sleep 0.4; say "E 误点前：$(wins)"; panel; P=($(find_ "恢复 写代码")); say "E 卡片中心 ${P[*]}"; $B/Mouse hover ${P[0]} ${P[1]}; sleep 0.5; shot E1-鼠标在卡片上
$B/Mouse click $((P[0]+18)) $((P[1]-20)); sleep 2.5; say "E 按钮下面一点点（差 4 像素）点了一下：$(wins) 面板$(opened)"; shot E2-点偏了
panel; $B/Mouse cmd 6 0; sleep 0.8; say "E 再开面板按⌘Z：$(wins) 布局：「$(names)」"; shot E3-再按command-Z
esc
# F 现在有几个布局，按住 fn 看是哪一个的虚线
say "F 布局：$(names)"; panel; shot F1-面板看不看得出当前布局; esc; $B/Mouse fndown 0 0; sleep 0.8; shot F2-按住fn; $B/Mouse key 117 0 0; sleep 0.3; shot F3-fn加删除键; $B/Mouse fnup 0 0; sleep 0.3
# G 按着 fn 拖到一半按 esc 反悔
mess; $B/Ctl raise Beta; sleep 0.5; say "G 拖之前：$(wins)"; $B/Mouse fndown 0 0; sleep 0.4
( $B/Mouse glide 400 74 420 400 250 250 250 251 250 250 ) & sleep 2.3; $B/Mouse key 53 0 0; sleep 0.2; shot G1-拖到一半按esc; wait; sleep 1.2; $B/Mouse fnup 0 0; sleep 0.4; say "G 松手后：$(wins)"
# H 程序都退出了 → 恢复，看等待时有没有反应
arrange; for a in Alpha Beta Gamma; do pkill -x $a; done; sleep 1.5; panel; click "恢复 $(names | cut -d, -f1)"; sleep 0.15; shot H1-点恢复后; sleep 0.8; shot H2-1秒; sleep 1; shot H3-2秒; sleep 5; shot H4-完成; say "H：$(wins)"
# I 布局里有两个 Alpha 窗口，现在只剩一个 → 恢复，看有没有提示
$B/Ctl close "Alpha 2"; sleep 0.6; panel; click "恢复 $(names | cut -d, -f1)"; sleep 3; shot I1-少一个窗口; say "I：$(wins)"
# J 更新：看得出更新成功吗
mess; panel; hover "恢复 $(names | cut -d, -f1)"; shot J1-更新前; click 用现在的窗口更新; sleep 0.6; shot J2-更新后; esc
# K 键盘：打开面板后按方向键、回车
panel; $B/Mouse key 124 0 0; $B/Mouse key 36 0 0; sleep 0.8; shot K1-方向键加回车; say "K 按方向键和回车后面板$(opened)"; esc
cp ~/Library/Logs/AlignMac.log "$S/"; say 走完
