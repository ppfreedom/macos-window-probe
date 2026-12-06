macOS 窗口捕获排除测试（v2）
==========================

这个包用来测：macOS 的屏幕捕获会不会尊重窗口的三种"保护"方式。
包里有两个程序，victim 打开一个纯洋红的全屏窗口并加上某种保护，
capture 截一帧屏幕，看窗口有没有出现在截图里。

怎么用
------

1. 打开"终端"（Terminal），cd 到解压出来的目录
2. 执行：

   bash run.sh

3. 第一次会弹"想要录制屏幕"的权限框，点「允许」
4. 按回车，脚本会自己跑完九个场景，大约三分钟
5. 跑完后把 results 整个文件夹打包发回来

需要注意
--------

- 需要 macOS 14 或更高版本
- 测试期间屏幕会被一个洋红色窗口铺满，属于正常现象，脚本会自动关掉
- 如果系统没弹权限框，去 系统设置 > 隐私与安全性 > 屏幕录制，
  把终端勾上，再重跑一次
- 不要拖动窗口，本工具只截主显示器

场景说明
--------

  01-baseline              不保护，基线
  02-sharing               setSharingType:NSWindowSharingNone（Electron 的 setContentProtection）
  03-exclude-cg            私有 API 挖洞，Chromium 同款写法
  04-both                  02 + 03
  05-offscreen             窗口移到屏幕外
  06-transparent           不保护的透明窗口
  07-transparent-exclude   透明窗口 + 挖洞
  08-exclude-skylight      私有 API 挖洞，另一种 region 构造写法
  09-both-skylight         02 + 08

结果怎么看
----------

results 目录里每个场景有一个 txt，里面有一行 verdict：

  verdict=VISIBLE   窗口出现在截图里，说明保护无效
  verdict=HIDDEN    窗口没有出现在截图里，说明保护有效

01-baseline 必须显示 VISIBLE，它是基线。如果基线都是 HIDDEN，
说明截图本身出了问题，先把结果发回来我们再排查。

00-env.txt 记录了系统版本和机型，跑完一定要一起发回。
