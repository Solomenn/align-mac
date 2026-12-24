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


cur() { ID=$(defaults read com.solomenn.alignmac currentLayout); python3 -c "
import json;print(next((l['name'] for l in json.load(open('$J')) if l['id']=='$ID'),'?'))"; }
save() { panel; click 保存当前布局; sleep 0.4; $B/Mouse type "$1"; $B/Mouse key 36 0 0; sleep 0.4; $B/Mouse key 53 0 0; sleep 0.4; }
fresh() { pkill -x AlignMac; sleep 1; rm -f "$J"; defaults delete com.solomenn.alignmac; open --env ALIGNMAC_TEST_MOTION=1 /Applications/AlignMac.app; sleep 2.5; $B/Mouse key 53 0 0; sleep 0.4; }
rec() { screencapture -x -v -V $1 "$S/$2.mov" & sleep 1.2; }
esc() { $B/Mouse key 53 0 0; sleep 0.4; }
at() { $B/Ctl list | grep "$1"; }
all() { $B/Ctl list | tr '\n' ';'; }
for a in Alpha Beta Gamma; do open $B/$a.app; sleep 1.5; done; sleep 2; fresh; arrange; W=$($B/Ctl list)

say "== A 双击加号"; panel; $B/Mouse dclick $(find_ 保存当前布局); sleep 1; say "双击加号后有：$(names)"; shot A1-双击加号; esc; esc
say "== B 双击删除"; fresh; for n in 甲 乙 丙 丁; do save $n; done
panel; PT=($(find_ "恢复 甲")); hover "恢复 甲"; rec 3 B-双击删除; $B/Mouse dclick $((PT[0]+46)) $((PT[1]+40)); wait; say "原来有甲乙丙丁，双击甲的删除后剩：$(names)"; shot B1-双击删除; esc
say "== C 双击布局"; fresh; save 写代码; mess; sleep 0.5; say "恢复前：$(all)"; panel; P=$(find_ "恢复 写代码"); say "点在 $P"; $B/Mouse dclick $P; sleep 3; say "想要：$(echo "$W" | tr '\n' ';')"; say "双击后：$(all)"; shot C1-双击布局后
mess; panel; click "恢复 写代码"; sleep 3; say "单击后：$(all)"
say "== D 撤销恢复后 fn 用哪个布局"; mess; save 看论文; say "保存看论文后，当前布局：$(cur)"; panel; click "恢复 写代码"; sleep 3; say "恢复写代码后：$(cur)"; panel; $B/Mouse cmd 6 0; sleep 3; say "⌘Z 后窗口：$(all)"; say "⌘Z 后当前布局：$(cur)"; panel; shot D1-撤销恢复后的面板; esc
say "== E 有最小尺寸的窗口拖进右边的框"; panel; click "恢复 写代码"; sleep 3; $B/Ctl set Gamma 40 100 760 520; $B/Ctl raise Gamma; sleep 0.6; $B/Mouse fndown 0 0; sleep 0.5; $B/Mouse glide 400 114 760 500; sleep 1.5; shot E1-拖进右下的框还按着fn; $B/Mouse fnup 0 0; sleep 0.5; say "拖进 520 310 480 330 这个框后：$(at Gamma)；屏幕宽 1024"; shot E2-松手后
say "== F 鼠标和 fn 一起松开，6 次"; for i in 1 2 3 4 5 6; do $B/Ctl set Beta 100 60 300 220; $B/Ctl raise Beta; sleep 0.6; $B/Mouse fndown 0 0; sleep 0.4; $B/Mouse glidefn 250 74 300 300; sleep 1.2; say "第 $i 次：$(at Beta)"; done
say "== G 很多布局"; fresh; arrange; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do panel; click 保存当前布局; sleep 0.5; $B/Mouse key 36 0 0; sleep 0.4; [ $i = 12 ] || esc; done; shot G1-存完第12个
esc; panel; shot G2-再打开; $B/Mouse scroll 600 420 -20; sleep 1; shot G3-滚到底; P=($(find_ "恢复 布局 9")); say "布局 9 在 ${P[*]}"; $B/Mouse hover ${P[0]} ${P[1]}; sleep 0.6; $B/Mouse click $((P[0]+46)) $((P[1]+40)); sleep 1; shot G4-删掉布局9以后; say "剩：$(names)"; esc
say "== H 程序重开过以后恢复，有没有影子"; fresh; arrange; save 写代码; mess; rec 4 H1-没重开; panel; click "恢复 写代码"; wait
for a in Alpha Beta Gamma; do pkill -x $a; done; sleep 1.5; for a in Alpha Beta Gamma; do open $B/$a.app; sleep 1.5; done; sleep 2; mess; rec 4 H2-重开过; panel; click "恢复 写代码"; wait; say "重开过以后恢复：$(all)"
say "== I 访达在最前、没有窗口时打开面板"; for a in Alpha Beta Gamma; do pkill -x $a; done; sleep 1; osascript -e 'tell app "Finder" to close every window' -e 'tell app "Finder" to activate'; sleep 1; rec 3 I-没有窗口; $B/Mouse hover 600 420; $B/Mouse chord 37 0; wait; shot I1-没有窗口的面板; esc
say "== J WindowTabs 的组"; for a in Alpha Beta Gamma; do open $B/$a.app; sleep 1.5; done; sleep 1; fresh; defaults delete com.solomenn.windowtabs; open /Applications/WindowTabs.app; sleep 5
$B/Ctl set "Alpha 1" 0 100 480 350; $B/Ctl set "Alpha 2" 520 70 480 220; $B/Ctl set Beta 520 350 480 300; $B/Ctl set Gamma 60 130 700 500; for w in Gamma "Alpha 2" Beta "Alpha 1"; do $B/Ctl raise "$w"; sleep 0.5; done; sleep 1.5
$B/Mouse glide 600 337 100 87; sleep 2; shot J0-合组; W=$($B/Ctl list); say "合组后：$(all)"; save 分组; panel; click 右下角; sleep 1.5; esc; $B/Ctl raise Gamma; sleep 1; say "挪走后：$(all)"; rec 5 J1-恢复组; panel; click "恢复 分组"; wait; say "恢复后：$(all)"; shot J2-恢复组以后
cp ~/Library/Logs/AlignMac.log "$S/"; pkill -x WindowTabs
say "共走完"
