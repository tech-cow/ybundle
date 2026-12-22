# Snapshot

按 **⌘⇧A** 框选画面，工具栏就出现在选区旁边。可以原地标注，也可以把同一块区域录成视频。松开鼠标后选区还可以调整。

[下载 0.1.0 · Apple Silicon](https://github.com/tech-cow/ybundle/releases/download/snapshot-v0.1.0/Snapshot-0.1.0-macos-arm64.zip) · [默认配置](Resources/Defaults.json) · [版本与校验文件](https://github.com/tech-cow/ybundle/releases/tag/snapshot-v0.1.0) · [返回 ybundle](../README.md)

![同一个选区里使用荧光笔标记任务耗时，再加箭头和步骤编号](docs/media/markup.gif)

## 在另一台 Mac 上使用

1. 在 macOS 15 或更新系统上解压 ZIP，把 **Snapshot.app** 拖进「应用程序」再打开。这个构建面向 Apple Silicon，已做本地签名，未经 Apple 公证。如果系统拦截，请参阅 [Apple 的打开说明](https://support.apple.com/zh-cn/102445)，也可以[从源码构建](#从源码构建)。
2. 在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中[允许 Snapshot 截屏](https://support.apple.com/zh-cn/guide/mac-help/mchld6aa7d23/mac)，按系统提示重启应用。录屏默认不采集声音，不需要麦克风或摄像头权限。
3. 按 **⌘⇧A** 试一下。如果其他应用已经占用这个键，可以在旧工具里解除绑定，或[改用另一个字母](#带走自己的配置)。也能直接点击菜单栏里的取景框。右键菜单里有「试用工具栏」，可以先在示例图上练习。

安装包内已带有我的配置。日常截图，文字识别，录屏和 GIF 转换都在本机完成，无需账号。工具图标使用 SwiftUI 和 macOS 系统符号绘制。

## 我把常用操作放到一排

![Snapshot 的单排工具栏](docs/media/toolbar.png)

最左边三个按钮依次是 **滚动长截图**，**OCR** 和 **荧光笔**。中间是矩形，箭头，画笔，马赛克，文字，编号与聚光灯。右边留给撤销，图钉，录屏，保存和复制。颜色和粗细放在对应工具的右键菜单里。取消按 Esc，不占一个按钮。

| 我想做什么 | 框选后的操作 |
| --- | --- |
| 让人先看某一行 | 默认进入聚光灯，拖出亮区。切换过其他工具后按 **G** 切回来 |
| 给一句话加底色 | 按 **H** 用半透明黄笔划过文字。切回箭头时仍是原来的颜色 |
| 标步骤和方向 | **C** 放置自动递增编号，**A** 画箭头，**R** 画矩形，**T** 写字 |
| 遮住一部分内容 | 按 **P** 打马赛克。**⌘P** 才是贴图 |
| 一边看图一边操作 | 点黑色图钉或按 **⌘P**，截图会悬浮置顶，可拖动，双击关闭 |
| 只复制文字 | 点左边第二个 OCR 按钮。默认识别简体中文，英文和繁体中文 |
| 截一段长对话 | 框住滚动区域，点最左边的按钮，缓慢向下滚动，保留上下帧重叠，然后点「完成并复制」 |
| 复制或存图 | **回车** 或 **⌘C** 复制整张标注图，**⌘S** 存为 PNG，**⌘Z** 撤销 |

### 聚光灯和荧光笔

同一张图，左图让周围变暗，右图只给文字加底色。点击可看原尺寸。

| G · 聚光灯 | H · 荧光笔和步骤 |
| --- | --- |
| [![突出并行调用区域](docs/media/focus.png)](docs/media/focus.png) | [![标出每一行以及总用时](docs/media/markup.png)](docs/media/markup.png) |

### 遇到动图，直接录选区

点红色圆点，工具栏和冻结画面会收起，底下正在播放的内容开始录制。录的是选区里的实时画面，静态标注不会被烧进视频。

点 **停止并复制** 或再按一次 **⌘⇧A**。录制先结束，接着弹出两个选项。

| 复制格式 | 适合的场景 | 输出 |
| --- | --- | --- |
| MP4 | 细字，长片段和需要暂停的演示 | H.264，无声，默认上限 30 fps |
| GIF | 短循环和操作示意 | 12 fps，最长边不超过 960 px，循环播放 |

剪贴板里是文件，可以粘到支持文件的应用。点错格式或取消了菜单，右键菜单栏图标，选「再次复制上一段录屏」。录屏文件放在 `~/Library/Caches/io.github.tech-cow.ybundle.snapshot/Recordings/`。新录屏开始时清理超过 7 天的缓存，保留最近完成和最近复制的文件。需要长期留存时，请把文件粘到自己的目录。

## 带走自己的配置

我习惯用红色 4 px 线条，荧光笔宽 20 px，第一笔直接画聚光框。[Defaults.json](Resources/Defaults.json) 随安装包一起生效。要带走后续调整过的样式，在旧 Mac 上导出这个小文件即可。

```sh
/Applications/Snapshot.app/Contents/MacOS/Snapshot --export-config > "$HOME/Downloads/Snapshot.json"
```

把文件传到另一台 Mac 的「下载」目录。退出 Snapshot 后运行以下命令，校验成功才复制。已有配置会先备份。

```sh
(
  set -eu
  app="/Applications/Snapshot.app"
  src="$HOME/Downloads/Snapshot.json"
  dir="$HOME/Library/Application Support/ybundle/snapshot"
  "$app/Contents/MacOS/Snapshot" --check-config "$src"
  mkdir -p "$dir"
  if test -f "$dir/config.json"; then
    cp "$dir/config.json" "$dir/config-$(date +%Y%m%d-%H%M%S).bak"
  fi
  cp "$src" "$dir/config.json"
  open "$app"
)
```

- `shortcutKey` 指定 ⌘⇧ 后面的字母，默认 `A`，可换成其他大写英文字母。
- `initialTool` 默认 `spotlight`。也可以填 `arrow`，`rectangle`，`counter`，`pixelate`，`text`，`highlighter`，`freehand` 或 `select`。
- `penColor` 使用十六进制颜色。其余样式参数是 `strokeWidth`，`counterRadius`，`highlighterWidth`，`mosaicBlockSize` 与 `textSize`。
- `recordingFPS` 范围为 1 到 60。OCR 语言优先顺序在 `ocrLanguages` 中设置。

配置只导出以上字段。录屏，截图，剪贴板内容，历史记录和系统权限均不随配置迁移。移走自定义的 `config.json` 并重启即可回到内置配置。

## 从源码构建

安装含 Swift 6 和 macOS 15 SDK 的 Xcode 或 Command Line Tools。下列命令从仓库根目录执行，只构建这个工具。

```sh
cd snapshot
./build.sh
./Tests/run.sh
./Tests/profile.sh
open build/Snapshot.app
```

`./Tools/package.sh` 在 `build/release/` 生成 ZIP，设置文件和 SHA-256 校验清单。生成的应用只使用系统框架。以下是额外的开发验证。

- `./Tests/run.sh --recording` 只录制测试进程自己创建的合成窗口，需已有录屏权限。
- `./Tests/verify-copy.zsh` 用 FFmpeg 生成和解码测试片段，验证两种格式都能以文件形式写入独立剪贴板。
- `./Demos/render.sh --stills` 生成截图。去掉 `--stills` 可重录两个 GIF，需已有录屏权限和 FFmpeg。演示脚本使用合成数据，实际工具栏和标注渲染器，通过固定的脚本演示操作。录像只接受本进程指定的示例窗口。

Snapshot 基于 [Capso v1.4.1](https://github.com/lzhgus/Capso/tree/v1.4.1) 的截图和标注代码改造，独立构建和发布。参见[改动说明](UPSTREAM.md)和[上游 MIT 许可](Vendor/Capso-LICENSE)。
