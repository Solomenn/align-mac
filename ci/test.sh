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

# 1. 没有权限时的面板；打开权限后面板自己换成正常的
sudo python3 ci/grant.py "$PWD" deny; sudo pkill tccd; sleep 1
open /Applications/AlignMac.app; sleep 3; shot 01-没有权限; ok "没有权限时显示提示" "$(opened)" no
sudo python3 ci/grant.py "$PWD" > "$S/grant.txt" 2>&1; sudo pkill tccd; sleep 4; shot 02-打开权限后
# 直接写权限数据库时，正在运行的程序收不到通知，要重开一次；用户在系统设置里打开开关时，系统会通知它
if [ "$(opened)" = no ]; then pkill -x AlignMac; sleep 1; open /Applications/AlignMac.app; sleep 3; ok "重开后面板正常" "$(opened)" yes; fi
$B/Mouse key 53 0 0; sleep 0.5; ok "按 esc 收起" "$(opened)" no
click AlignMac; sleep 0.8; ok "点菜单栏图标弹出" "$(opened)" yes; shot 03-点菜单栏图标

$B/Mouse key 53 0 0; pkill -x AlignMac; sleep 1; open --env ALIGNMAC_TEST_MOTION=1 /Applications/AlignMac.app; sleep 2
# 2. 摆好四个窗口，保存，直接打字改名
$B/Mouse key 53 0 0
for a in Alpha Beta Gamma; do open $B/$a.app; sleep 1.5; done
sleep 1.5; for i in 1 2 3; do T0=$(perl -MTime::HiRes=time -e "print time"); $B/Ctl find x > /dev/null; T1=$(perl -MTime::HiRes=time -e "print time"); $B/Ctl app com.solomenn.dummy.Alpha > /dev/null; T2=$(perl -MTime::HiRes=time -e "print time"); say "测试机快慢：问 AlignMac $(echo "$T1-$T0" | bc) 秒，问 Alpha $(echo "$T2-$T1" | bc) 秒"; done; arrange; sleep 0.5; WANT=$($B/Ctl list); say "记下的窗口：$(echo "$WANT" | tr '\n' ';')"
panel; shot 04-面板; click 保存当前布局; sleep 0.8; shot 05-保存后改名
$B/Mouse type 写代码; sleep 0.3; $B/Mouse key 36 0 0; sleep 0.5; shot 06-改好名
ok "名字存下来了" "$(names)" 写代码; ok "记下四个窗口" "$(count 写代码)" 4
$B/Mouse click 1000 700; sleep 0.5; ok "点面板外面收起" "$(opened)" no

# 3. 打乱位置和前后顺序 → 恢复
mess; sleep 0.5; shot 07-打乱; panel; hover "恢复 写代码"; shot 08-鼠标移到布局上; click "恢复 写代码"; check "恢复打乱的窗口" "$WANT" 2; shot 09-恢复后
ok "恢复后面板收起" "$(opened)" no
# 4. 最小化一个、隐藏一个程序 → 恢复
$B/Ctl minimize Beta; $B/Ctl hide "Alpha 1"; sleep 1.5; shot 10-最小化和隐藏; panel; click "恢复 写代码"; check "恢复最小化和隐藏的窗口" "$WANT" 3
# 5. 关掉一个窗口（程序还开着）、退出两个程序 → 恢复（Beta 打开 1 秒后会自己改大小）
$B/Ctl close Gamma; osascript -e 'quit app id "com.solomenn.dummy.Alpha"' -e 'quit app id "com.solomenn.dummy.Beta"'; pkill -x Alpha; pkill -x Beta; sleep 1.5; shot 11-退出程序后
panel; click "恢复 写代码"; check "恢复退出的程序" "$WANT" 8; shot 12-重新打开并摆好

# 6. 调整当前窗口：15 种摆法，每种都和算出来的位置比
read -r VX VY VW VH <<< "$($B/Ctl visible)"; say "屏幕可用区域 $VX $VY $VW $VH"
$B/Ctl raise "Alpha 1"; sleep 0.5; panel; shot 13-调整窗口
while read -r NAME X0 X1 Y0 Y1; do
  click "$NAME"; sleep 0.5; GOT=$($B/Ctl list | grep Alpha1 | cut -d' ' -f2-)
  WANT1=$(python3 -c "
f=lambda o,l,s:round(o+l*eval(s))
x0,x1,y0,y1=f($VX,$VW,'$X0'),f($VX,$VW,'$X1'),f($VY,$VH,'$Y0'),f($VY,$VH,'$Y1');print(x0,y0,x1-x0,y1-y0)")
  ok "摆法 $NAME" "$(same "x $GOT" "x $WANT1")" yes; [ "$(same "x $GOT" "x $WANT1")" = yes ] || say "  得到 $GOT，算出来 $WANT1"
done <<'L'
左半边 0 1/2 0 1
右半边 1/2 1 0 1
上半边 0 1 0 1/2
下半边 0 1 1/2 1
左上角 0 1/2 0 1/2
右上角 1/2 1 0 1/2
左下角 0 1/2 1/2 1
右下角 1/2 1 1/2 1
左边三分之一 0 1/3 0 1
中间三分之一 1/3 2/3 0 1
右边三分之一 2/3 1 0 1
左边三分之二 0 2/3 0 1
右边三分之二 1/3 1 0 1
铺满 0 1 0 1
L
ok "调整时面板不收起" "$(opened)" yes; shot 14-铺满
$B/Ctl set "Alpha 1" 0 40 500 400; sleep 0.3; click 居中，大小不变; sleep 0.5
G=$($B/Ctl list | grep Alpha1); ok "居中" "$(same "$G" "Alpha1 $((VX+VW/2-250)) $((VY+VH/2-200)) 500 400")" yes
$B/Mouse key 53 0 0; $B/Ctl raise Gamma; sleep 0.5; panel; click 右边三分之一; sleep 0.6
G=$($B/Ctl list | grep Gamma); say "缩不到那么小的窗口靠右：$G"; ok "有最小尺寸的窗口不伸出屏幕" "$(python3 -c "
t='$G'.split();print('yes' if abs(int(t[1])+int(t[3])-($VX+$VW))<=2 and int(t[3])>=700 else 'no')")" yes; shot 15-最小尺寸
$B/Mouse key 53 0 0; open $B/Delta.app; sleep 2; panel; click 右下角; sleep 0.6
G=$($B/Ctl list | grep Delta); ok "大小固定的窗口贴右下角" "$(python3 -c "
t='$G'.split();print('yes' if abs(int(t[1])+int(t[3])-($VX+$VW))<=2 and abs(int(t[2])+int(t[4])-($VY+$VH))<=2 else 'no')")" yes
$B/Mouse key 53 0 0

# 7. 更新、改名、撤销、删除
WANT2=$($B/Ctl list); panel; hover "恢复 写代码"; click 用现在的窗口更新; sleep 0.6; ok "更新成现在的五个窗口" "$(count 写代码)" 5; shot 16-更新后
$B/Mouse cmd 6 0; sleep 0.5; ok "⌘Z 撤销更新" "$(count 写代码)" 4
P=($(find_ "恢复 写代码")); $B/Mouse click ${P[0]} $((P[1]+39)); sleep 0.5; $B/Mouse type 看论文; $B/Mouse key 53 0 0; sleep 0.4; ok "改名按 esc 不改" "$(names)" 写代码; ok "改名按 esc 面板还在" "$(opened)" yes
$B/Mouse click ${P[0]} $((P[1]+39)); sleep 0.5; $B/Mouse type 看论文; sleep 0.2; shot 17-改名中; $B/Mouse click 1000 700; sleep 0.5; ok "点外面也存名字" "$(names)" 看论文
panel; for i in 1 2 3; do click 保存当前布局; sleep 0.5; $B/Mouse key 36 0 0; sleep 0.4; done; ok "默认名字往下排" "$(names)" "看论文,布局 1,布局 2,布局 3"; shot 18-四个布局
hover "恢复 布局 2"; PT=($(find_ "恢复 布局 2")); $B/Mouse click $((PT[0]+46)) $((PT[1]+40)); sleep 0.5; ok "删除" "$(names)" "看论文,布局 1,布局 3"
$B/Mouse cmd 6 0; sleep 0.4; ok "⌘Z 撤销删除" "$(names)" "看论文,布局 1,布局 2,布局 3"
click 设置; sleep 0.8; shot 19-设置菜单; $B/Mouse key 53 0 0; sleep 0.4; $B/Mouse key 53 0 0
$B/Mouse key 53 0 0; for i in 1 2 3 4 5 6 7; do panel; click 保存当前布局; sleep 0.5; $B/Mouse key 36 0 0; sleep 0.3; [ $i = 7 ] || $B/Mouse key 53 0 0; done; shot 20-十几个布局; ok "新布局滚到看得见" "$(names | tr ',' '\n' | wc -l | tr -d ' ')" 11
$B/Mouse key 53 0 0
# 7.5 撤销、点偏、少窗口、没有窗口、停一会儿出说明
pkill -x AlignMac; pkill -x Delta; sleep 1; rm -f "$J"; defaults delete com.solomenn.alignmac
$B/Ctl set "Alpha 1" 0 40 500 400; open --env ALIGNMAC_TEST_MOTION=1 /Applications/AlignMac.app; sleep 2.5; $B/Mouse key 53 0 0; sleep 0.4
$B/Mouse fndown 0 0; sleep 0.8; shot 50-没有布局时按fn; $B/Mouse fnup 0 0; sleep 0.4
arrange; save() { panel; click 保存当前布局; sleep 0.4; $B/Mouse type "$1"; $B/Mouse key 36 0 0; sleep 0.4; $B/Mouse key 53 0 0; sleep 0.4; }
save 写代码; W0=$($B/Ctl list); panel; click 左半边; sleep 1; ok "左半边挪了窗口" "$(same "$($B/Ctl list)" "$W0")" no
$B/Mouse cmd 6 0; check "⌘Z 把窗口挪回去" "$W0" 1.2; ok "⌘Z 没有删布局" "$(names)" 写代码; ok "⌘Z 后面板还在" "$(opened)" yes; $B/Mouse key 53 0 0
mess; $B/Ctl minimize Beta; sleep 1.2; W1=$($B/Ctl list); panel; click "恢复 写代码"; check "恢复" "$W0" 3
panel; $B/Mouse cmd 6 0; check "⌘Z 把恢复布局前的窗口都挪回去" "$W1" 3; shot 51-撤销恢复后; ok "撤销恢复不动布局" "$(names)" 写代码
panel; hover "恢复 写代码"; PT=($(find_ "恢复 写代码")); shot 52-鼠标在卡片上; sleep 4; shot 53-停在缩略图上; $B/Mouse hover $((PT[0]-30)) $((PT[1]+40)); sleep 4; shot 54-停在名字上; $B/Mouse hover $((PT[0]+46)) $((PT[1]+40)); sleep 4; shot 55-停在删除上
$B/Mouse click $((PT[0]+20)) $((PT[1]+26)); check "按钮上面 3 像素点偏了，窗口不动" "$W1" 1.5; shot 56-点偏了; $B/Mouse key 53 0 0; $B/Mouse key 53 0 0
panel; click "恢复 写代码"; sleep 3; $B/Ctl close "Alpha 2"; sleep 0.6; panel; click "恢复 写代码"; sleep 1.2; shot 57-少一个窗口; ok "提示少了哪个窗口" "$([ "$(find_ '没找到这些窗口：Alpha 2')" = none ] && echo no || echo yes)" yes
sleep 4.5; ok "提示自己消失" "$(find_ '没找到这些窗口：Alpha 2')" none
mess; $B/Ctl raise Beta; sleep 0.5; WB=$($B/Ctl list | grep Beta); $B/Mouse fndown 0 0; sleep 0.4; ( $B/Mouse glide 400 74 420 400 250 250 250 251 250 250 ) & sleep 2.3; $B/Mouse key 53 0 0; sleep 0.2; shot 58-拖到一半按esc; wait; sleep 1.2; $B/Mouse fnup 0 0; sleep 0.4
ok "按 esc 后松手不进框" "$($B/Ctl list | grep Beta | cut -d' ' -f4-)" "$(echo "$WB" | cut -d' ' -f4-)"
WB=$($B/Ctl list | grep Beta); read -r _ X Y _ <<< "$WB"; $B/Mouse fndown 0 0; sleep 0.4; $B/Mouse glide $((X+300)) $((Y+14)) 300 380 250 250; sleep 1.2; $B/Mouse fnup 0 0; sleep 0.4; ok "fn 拖进框" "$(same "$($B/Ctl list | grep Beta)" "Beta 0 40 500 400")" yes
panel; $B/Mouse cmd 6 0; sleep 1.2; ok "⌘Z 撤销 fn 拖窗口" "$(same "$($B/Ctl list | grep Beta)" "$WB")" yes; $B/Mouse key 53 0 0
# 按着 fn 拖右下角改大小 → 不进框；绕一圈回到原处附近松手 → 进框
$B/Ctl set Beta 100 60 300 220; $B/Ctl raise Beta; sleep 0.5; $B/Mouse fndown 0 0; sleep 0.4; $B/Mouse glide 398 278 440 330; sleep 1.2; $B/Mouse fnup 0 0; sleep 0.4; G=$($B/Ctl list | grep Beta); say "按着 fn 拖右下角后 $G"; ok "按着 fn 改大小不进框" "$(same "$G" "Beta 0 40 500 400")" no
$B/Ctl set Beta 100 60 300 220; sleep 0.5; $B/Mouse fndown 0 0; sleep 0.4; $B/Mouse glide 250 74 400 300 250 74; sleep 1.2; $B/Mouse fnup 0 0; sleep 0.4; ok "绕一圈回到原处松手也进框" "$(same "$($B/Ctl list | grep Beta)" "Beta 0 40 500 400")" yes
# 只剩一个窗口、其余最小化时恢复 → ⌘Z 要重新最小化；大写锁定打开时 ⌘Z 也有用；要撤销的窗口关掉了要提示
$B/Ctl set Beta 640 420 360 240; $B/Ctl minimize "Alpha 1"; $B/Ctl minimize Gamma; sleep 1.5; W3=$($B/Ctl list); say "只剩：$(echo "$W3" | tr '\n' ';')"
panel; click "恢复 写代码"; sleep 4; say "恢复成：$($B/Ctl list | tr '\n' ';')"; panel; $B/Mouse cmdcaps 6 0; check "⌘Z 后其余窗口重新最小化（大写锁定）" "$W3" 3; shot 61-重新最小化
$B/Ctl raise Beta; sleep 0.4; panel; click 右下角; sleep 1; $B/Mouse key 53 0 0; $B/Ctl close Beta; sleep 0.6; panel; $B/Mouse cmd 6 0; sleep 0.6; ok "要撤销的窗口关了有提示" "$([ "$(find_ 要挪回去的窗口已经关掉了)" = none ] && echo no || echo yes)" yes; $B/Mouse key 53 0 0
for a in Alpha Beta Gamma; do pkill -x $a; done; sleep 1.5; panel; click 保存当前布局; sleep 0.5; shot 59-没有窗口时点加号; ok "没有窗口时说明原因" "$([ "$(find_ 没有窗口可以保存)" = none ] && echo no || echo yes)" yes; ok "没有窗口时没存" "$(names)" 写代码; $B/Mouse key 53 0 0
# 用户在系统设置里打开开关 → 面板自己回来
pkill -x AlignMac; sleep 1; rm -f /tmp/am-trust; open --env ALIGNMAC_TEST_MOTION=1 --env ALIGNMAC_TEST_TRUST=/tmp/am-trust /Applications/AlignMac.app; sleep 2.5; ok "没权限时显示按钮" "$([ "$(find_ 打开系统设置)" = none ] && echo no || echo yes)" yes
$B/Mouse click 300 500; sleep 0.8; ok "点别处面板收起" "$(find_ 打开系统设置)" none; touch /tmp/am-trust; sleep 2; ok "打开开关后面板自己回来" "$(opened)" yes; shot 60-打开开关后
pkill -x AlignMac; sleep 1; rm -f "$J"; for a in Alpha Beta Gamma; do open $B/$a.app; sleep 1.5; done; arrange; open --env ALIGNMAC_TEST_MOTION=1 /Applications/AlignMac.app; sleep 2; $B/Mouse key 53 0 0; save 看论文; open $B/Delta.app; sleep 2; panel; click 右下角; sleep 0.8; $B/Mouse key 53 0 0; WANT2=$($B/Ctl list)
# 8. 退出再打开还记得；深色模式
pkill -x AlignMac; sleep 1; osascript -e 'tell app "System Events" to tell appearance preferences to set dark mode to true'; open --env ALIGNMAC_TEST_MOTION=1 /Applications/AlignMac.app; sleep 2.5; shot 21-深色模式; ok "重开后布局还在" "$(names | cut -d, -f1)" 看论文; click "恢复 看论文"; check "重开 AlignMac 后恢复" "$(echo "$WANT"; echo "$WANT2" | grep Delta)" 2.5; shot 22-深色恢复后
osascript -e 'tell app "System Events" to tell appearance preferences to set dark mode to false'
pkill -x Delta
# 8.5 按住 fn 出现虚线框，拖窗口进去（当前布局是"看论文"：Alpha 1 那个框是 0 40 500 400）
at() { $B/Ctl list | grep "$1" | cut -d' ' -f2-; }
$B/Mouse key 53 0 0; mess; $B/Ctl raise Beta; sleep 0.5
$B/Mouse fndown 0 0; sleep 0.6; shot 40-按住fn
$B/Mouse glide 400 74 420 400 250 250 250 251 250 250 & sleep 2.2; shot 41-拖进虚线框; wait; sleep 1.2; $B/Mouse fnup 0 0; sleep 0.4; shot 42-松手后
G=$(at Beta); ok "fn 拖进虚线框" "$(same "x $G" "x 0 40 500 400")" yes; say "  Beta 在 $G"
$B/Mouse glide 250 54 700 400; sleep 1; G=$(at Beta); say "  不按 fn 拖走后 Beta 在 $G"; ok "不按 fn 拖，大小不变" "$(echo $G | cut -d' ' -f3-)" "500 400"; ok "不按 fn 拖，不进框" "$(same "x $G" "x 520 310 480 330")" no
$B/Mouse fndown 0 0; sleep 0.4; $B/Mouse key 123 0 0; sleep 0.4; shot 43-fn加方向键后虚线收起; $B/Mouse fnup 0 0

# 9. 和 WindowTabs 一起用：先不分组；再把 Beta 的标签拖到 Alpha 1 的标签上合成一组
tabs() { $B/Ctl set "Alpha 1" 0 100 480 350; $B/Ctl set "Alpha 2" 520 70 480 220; $B/Ctl set Beta 520 350 480 300; $B/Ctl set Gamma 60 130 700 500
  for w in Gamma "Alpha 2" Beta "Alpha 1"; do $B/Ctl raise "$w"; sleep 0.5; done; }
if [ -d /Applications/WindowTabs.app ]; then
  pkill -x AlignMac; sleep 1; rm -f "$J"; open --env ALIGNMAC_TEST_MOTION=1 /Applications/AlignMac.app; sleep 2; $B/Mouse key 53 0 0
  defaults delete com.solomenn.windowtabs; open /Applications/WindowTabs.app; sleep 5; tabs; sleep 1.5; W=$($B/Ctl list); shot 23-WindowTabs
  save 不分组; mess; sleep 1; panel; click "恢复 不分组"; check "WindowTabs 开着时恢复" "$W" 3; shot 24-WindowTabs恢复后
  group() {
    $B/Mouse glide 600 337 100 87; sleep 2; shot 25-合成一组$1; W=$($B/Ctl list); say "合组后$1：$(echo "$W" | tr '\n' ';')"
    $B/Mouse fndown 0 0; sleep 0.4; read -r BX BY _ <<< "$(at Beta)"; $B/Mouse glide $((BX+200)) $((BY+14)) 760 400; sleep 2; $B/Mouse fnup 0 0; sleep 0.5
    G=$($B/Ctl list | grep -E "Alpha1|Beta" | cut -d" " -f2- | sort -u); ok "fn 拖整组进虚线框" "$(same "x $G" "x 520 350 480 300")" yes; shot 44-fn拖整组; W=$($B/Ctl list)
    save 分组$1; Y=$(( $(echo "$W" | grep Beta | cut -d" " -f3) + 14 )); read -r BX _ <<< "$(at Beta)"; $B/Mouse glide $((BX+200)) $Y $((BX+140)) $((Y+20)); sleep 1.5; read -r _ GX GY GW GH <<< "$($B/Ctl list | grep Beta)"; $B/Mouse glide $((GX+GW-2)) $((GY+GH-2)) $((GX+GW-120)) $((GY+GH-90)); sleep 2; shot 26-拖走整组$1; say "拖走并缩小后$1：$($B/Ctl list | tr '\n' ';')"
    panel; click "恢复 分组$1"; check "WindowTabs 合组的窗口恢复$1" "$W" 4; shot 27-合组恢复后$1
    $B/Ctl raise "Alpha 1"; sleep 1.5; G=$($B/Ctl list | grep -E "Alpha1|Beta" | cut -d" " -f2- | sort -u); ok "合组恢复后换标签，位置还对$1" "$(same "x $G" "x $(echo "$W" | grep Beta | cut -d" " -f2-)")" yes
    panel; click 右半边; sleep 1.5; $B/Mouse key 53 0 0; ok "合组的两个窗口一起到右半边$1" "$($B/Ctl list | grep -E "Alpha1|Beta" | cut -d" " -f2- | sort -u | wc -l | tr -d " ")" 1; say "合组调到右半边$1：$($B/Ctl list | tr '\n' ';')"; shot 28-合组右半边$1
    $B/Mouse hover 333 222; panel; click "恢复 分组$1"; check "右半边之后再恢复组的大小" "$W" 4
    osascript -e "quit app id \"com.solomenn.dummy.Beta\""; sleep 1.5; panel; click "恢复 分组$1"; check "组里的程序退出后恢复" "$W" 9; shot 29-组里的程序退出后恢复
  }
  group
  cp ~/Library/Logs/WindowTabs.log "$S/"; pkill -x WindowTabs; sleep 1
fi
# 9.5 录动画，看顺不顺
rec() { screencapture -x -v -V $1 "$S/$2.mov" & sleep 1.2; }
for a in Alpha Beta Gamma; do pgrep -x $a > /dev/null || open $B/$a.app; done; sleep 2; pkill -x AlignMac; sleep 1; rm -f "$J"; open --env ALIGNMAC_TEST_MOTION=1 /Applications/AlignMac.app; sleep 2; $B/Mouse key 53 0 0; arrange; sleep 0.5; save 写代码; mess; save 看论文
rec 9 rec1-面板; panel; hover "恢复 写代码"; sleep 0.5; hover "恢复 看论文"; sleep 0.5; click 保存当前布局; sleep 0.8; $B/Mouse key 36 0 0; sleep 0.4; hover "恢复 写代码"; click 删除; sleep 0.8; $B/Mouse cmd 6 0; sleep 0.8; $B/Mouse key 53 0 0; wait
rec 6 rec2-恢复和摆法; panel; click "恢复 写代码"; sleep 1.5; panel; click 右半边; sleep 0.8; click 左上角; sleep 0.8; $B/Mouse key 53 0 0; wait
mess; $B/Ctl raise Beta; sleep 0.5; rec 6 rec3-fn; $B/Mouse fndown 0 0; sleep 0.5; $B/Mouse glide 400 74 700 200 750 450 300 250; sleep 0.8; $B/Mouse fnup 0 0; wait
# 10. 真软件：Safari、终端、文本编辑、访达
for a in Alpha Beta Gamma Delta; do pkill -x $a; done
R="com.apple.Safari com.apple.Terminal com.apple.TextEdit com.apple.finder"
real() { for b in $R; do echo "$b $($B/Ctl app $b)"; done; }
echo "今天要做的事" > /tmp/备忘.txt; open ~/; open -a Terminal; open -a TextEdit /tmp/备忘.txt; open -a Safari https://github.com/Solomenn; sleep 12
$B/Ctl app com.apple.finder 520 420 490 270; $B/Ctl app com.apple.Terminal 520 40 490 190; $B/Ctl app com.apple.TextEdit 520 240 490 170; $B/Ctl app com.apple.Safari 10 40 580 650; sleep 1
W=$(real); say "真软件：$(echo "$W" | tr '\n' ';')"
pkill -x AlignMac; sleep 1; rm -f "$J"; open --env ALIGNMAC_TEST_MOTION=1 /Applications/AlignMac.app; sleep 2; $B/Mouse key 53 0 0; save 上网查资料
$B/Ctl app com.apple.Safari 100 100 800 560; $B/Ctl app com.apple.TextEdit 60 60 420 500; $B/Ctl app com.apple.Terminal 480 60 500 300; $B/Ctl app com.apple.finder 480 380 520 300; sleep 0.5; save 写东西; shot 30-真软件打乱
panel; hover "恢复 上网查资料"; shot 31-真软件面板; click "恢复 上网查资料"; sleep 3; N=$(real); say "恢复后：$(echo "$N" | tr '\n' ';')"; ok "真软件恢复" "$(same "$N" "$W")" yes; shot 32-真软件恢复后
osascript -e 'quit app "Safari"' -e 'quit app "Terminal"' -e 'quit app "TextEdit"'; sleep 3; shot 33-退出真软件; panel; click "恢复 上网查资料"; sleep 14; N=$(real); say "重开后：$(echo "$N" | tr '\n' ';')"; ok "真软件退出后恢复" "$(same "$N" "$W")" yes; shot 34-真软件重开后
osascript -e 'quit app "Safari"' -e 'quit app "Terminal"' -e 'quit app "TextEdit"' -e 'tell app "Finder" to close every window'
cp ~/Library/Logs/AlignMac.log "$S/"; cp "$J" "$S/layouts.json"
say "共 $(grep -c ^PASS "$S/result.txt") 项通过，$(grep -c ^FAIL "$S/result.txt") 项没通过"
