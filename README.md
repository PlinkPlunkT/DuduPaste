<p align="center"><img src="docs/icon.png" width="128" alt="DuduPaste 图标"></p>
<h1 align="center">DuduPaste</h1>
<p align="center">macOS 剪贴板历史工具：按一下快捷键，从屏幕底部滑出来，左右翻看复制过的内容。<br><a href="README.en.md">English</a></p>

![呼出条](docs/screenshot.png)

名字来自作者的猫 Dudu。

## 功能

- 记录文字、链接、图片、文件和颜色。同一内容只留一条，再次复制时推到最前
- 复制文件只记原位置，不存副本；原文件删掉后卡片会标出来
- 自建分类存常用内容，不会过期；可以拖动、改名、换颜色
- 自定义最多存多少条、存多久
- 直接打字就能搜索，中文输入法也行
- 液态玻璃界面（macOS 26 起），更早的系统用毛玻璃
- 不联网。密码管理器标为保密的内容不记录，也可以指定不记录哪些 app

## 安装

需要 macOS 14 或更新。

1. 从 [Releases 页面](https://github.com/PlinkPlunkT/DuduPaste/releases)下载 zip，解压后把 `DuduPaste.app` 拖进“应用程序”
2. 第一次打开会被系统拦下，因为没有经过苹果公证。打开“系统设置 → 隐私与安全性”，往下找到 DuduPaste，点“仍要打开”
3. 想在选中后自动粘贴，在 DuduPaste 设置里点“去开启”，打开“辅助功能”权限。不开也能用，选中后自己按 ⌘V

更新版本后要重新开一次“辅助功能”权限：先在列表里删掉旧的 DuduPaste，再重新添加。

## 快捷键

| 按键 | 作用 |
|---|---|
| ⇧⌘V | 呼出或收起（可以改） |
| ← → / 滚轮 | 左右翻 |
| 回车 / 双击 | 粘贴（⇧回车为纯文本） |
| ⌘1–9 | 直接粘贴第几条 |
| 直接打字 | 搜索，Esc 清空 |
| 空格 | 预览 |
| Tab、⌘← ⌘→ | 切换分类 |
| ⌫ / ⌘Z | 删除 / 撤销 |
| ⌘C ⌘E ⌘N ⌘, | 只复制 / 编辑 / 新建常用内容 / 设置 |

## 数据存在哪

`~/Library/Application Support/DuduPaste`：`clips.sqlite` 存条目，`blobs/` 存富文本和图片。**没有加密**，只有你自己的账户能读。

## 自己编译

装好 Xcode 命令行工具（`xcode-select --install`，需要 macOS 26 SDK）后：

```bash
./build.sh            # 编译并装到 ~/Applications
./build.sh release    # 打 Intel 和 Apple 芯片通用的 zip，放在 dist/
./test.sh             # 数据层自测
./test-ui.sh 截图目录  # 界面自测，约 25 秒，会弹出呼出条；用单独的数据和剪贴板
```

发新版：改 `build.sh` 里的版本号和 `docs/release-notes.md`，提交后推送对应的标签（例如 `v1.0.1`），GitHub Actions 会自动打包发布。

`Sources/Core` 是数据和剪贴板读写，`Sources/App` 是界面。没有第三方依赖。

## 许可证

[MIT](LICENSE)。本项目与 Paste 等同类商业软件无关。
