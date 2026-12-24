<img src="icon.png" width="96" alt="AlignMac 图标">

# AlignMac

记住 Mac 上一整套窗口的位置和大小，点一下全部摆回去。

| 窗口乱了，打开面板点“上网查资料” | 四个窗口回到记住的位置和大小 |
| --- | --- |
| ![](docs/panel.png) | ![](docs/restored.png) |

## 安装

1. 打开「终端」，粘贴这一行，按回车：

   ```
   curl -fsSL https://raw.githubusercontent.com/Solomenn/align-mac/main/install.sh | bash
   ```

   它会下载最新版，换掉「应用程序」里的旧版，用这台 Mac 自己的一张固定证书重新签名，然后打开 AlignMac。证书只在第一次运行时生成，放在 ~/Library/Keychains/alignmac-signing.keychain-db，只用来签 AlignMac。
2. 在弹出的面板里点“打开系统设置”，在“辅助功能”列表里打开 AlignMac 的开关。

换新版本时，再运行一次同一行命令就行。

## 用法

打开面板：点菜单栏上的 AlignMac 图标，或者在任何地方按 ⌃⌥L（面板在鼠标的位置弹出，菜单栏自动隐藏时也能用）。点面板外面或按 esc 收起。

- **记住布局**：把窗口摆好，点“+”。名字直接打字就能改，按回车完成。
- **恢复布局**：点布局的缩略图。每个窗口回到记住的位置、大小和前后顺序；最小化的、隐藏的窗口会重新显示，没开的程序会自动打开。布局里没有的窗口不动。
- **WindowTabs 的组**：和 [WindowTabs](https://github.com/Solomenn/mac-window-tabs) 一起用时，每一组的位置和大小也一起记住；恢复布局、调整当前窗口时，整组一起变。
- **按住 fn 拖窗口**：按住 fn，屏幕上照当前布局（最近一次保存、更新或恢复的布局）里每个窗口的位置和大小出现虚线框；把窗口拖进一个框松手，窗口就变成这个框的位置和大小。拖到一半按 esc 取消。面板里左上角标着“fn”的就是当前布局。

  ![](docs/fn.png)
- **更新和删除**：鼠标移到布局上，名字右边出现两个按钮，左边是用现在的窗口更新这个布局，右边是删除。
- **撤销**：在面板里按 ⌘Z，撤销最后做的那一步：恢复布局、调整窗口、按住 fn 拖窗口，窗口都会回到原来的位置；保存、更新、改名、删除布局也能撤销。
- **改名**：点缩略图下面的名字。
- **调整当前窗口**：面板下半部分写着当前窗口的标题，点下面的小图标，窗口就摆到图标涂黑的那一块：半屏、四分之一屏、三分之一屏、三分之二屏、铺满、居中。
- **外接显示器**：布局记得每个窗口在哪个显示器上。显示器拔掉后恢复，窗口按比例摆到主屏幕上。
- **开机自动启动、退出**：点面板右边的齿轮。

记下的是当前桌面上看得到的窗口，全屏的窗口不记。重新打开的程序由它自己决定显示什么内容，AlignMac 只管窗口的位置和大小。

## 自己编译

需要 Mac 上装有 Xcode 命令行工具（终端里运行 xcode-select --install）。

```
bash ci/build.sh
open build/AlignMac.app
```

## 文件

- Sources/AlignMac.swift：整个程序
- Info.plist、AppIcon.icns：程序的名字、编号、图标
- install.sh：安装和更新
- ci/build.sh：编译出 build/AlignMac.app
- ci/serve.sh、ci/round.sh、ci/test.sh：GitHub 的 macOS 26 机器一直开着，main 有新提交就编译、模拟鼠标键盘操作、截图推到 ci-shots 分支，全部通过就发布到 Releases
- ci/Ctl.swift、ci/Mouse.swift、ci/Dummy.swift、ci/grant.py：测试工具
- 布局存在 ~/Library/Application Support/AlignMac/layouts.json，日志在 ~/Library/Logs/AlignMac.log
