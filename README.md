# SnapFloat — 截图浮窗工具（macOS）

截图之后不落地，直接变成一个**浮窗**：可以**置顶**压在其他窗口上面，也可以**贴到屏幕最下面**当便签。
原生 Swift/AppKit，无第三方依赖，编译产物约 1MB 级别，纯菜单栏应用（不占 Dock）。

```
⌃⌥S  框选截图  →  浮窗
⌃⌥F  整屏截图  →  浮窗
```

## 功能

- **框选截图**：进入框选时先把整个屏幕冻结成一张图，拖动框选、实时显示尺寸；`Esc` 取消，单击空白也取消。
- **浮窗**：截到的图立即成为无边框圆角浮窗，位置贴着原来的选区出现，可拖拽移动。
- **两种放置方式**（随时切换，无需重截）：
  - **置顶**：窗口层级 `floating`，永远压在其他应用窗口之上；
  - **贴屏幕底部**：窗口层级回到 `normal`，水平居中吸附到屏幕可用区域下沿，拖走会自动回位。
- **控制条**：鼠标悬停浮窗时浮出（新浮窗会自动亮 2.5 秒）：置顶 / 贴底 / 复制 / 保存 / 关闭，右侧显示当前模式。
- **右键菜单**：复制、保存为 PNG、置顶、贴到屏幕底部、关闭。
- **快捷键**（浮窗获得焦点时）：`⌘C` 复制、`⌘S` 保存、`⌘P` 切换置顶↔贴底、`⌘W`/`⎋` 关闭、双击图片复制。
- **多浮窗**：可以同时开多个；菜单栏里能看列表、一键全关。
- **大图自动缩显**：截图超过屏幕可用区域 70% 时等比缩小 **显示**（复制/保存仍是原始像素）。
- **命令行控制**：`./run.sh status` 能看到每个浮窗的模式、窗口层级、精确坐标，便于脚本化验证。
- **单实例**：重复启动会自行退出，不会在菜单栏堆出多个图标。

## 安装 / 运行

```bash
git clone https://github.com/AbelianZej/SnapFloat.git
cd SnapFloat
./build.sh          # 编译出 SnapFloat.app（ad-hoc 签名）
./run.sh start      # 启动，菜单栏出现相机图标
./run.sh stop       # 停止
```

首次启动后，系统会要求授予**屏幕录制**权限：

> 系统设置 → 隐私与安全性 → 屏幕录制 → 勾选 **SnapFloat** → 退出并重新启动 SnapFloat

没权限时截图会失败并在菜单里提示（截图前也会主动申请一次授权）。

开机自启：把 `SnapFloat.app` 拖进「系统设置 → 通用 → 登录项」即可。

## 图形界面用法

1. 按 `⌃⌥S`（或点菜单栏相机图标 → 框选截图）；
2. 屏幕变暗并定住，按住鼠标拖出一个矩形（`Esc` 取消）；
3. 松手即出现浮窗；
4. 想让它一直压在最上层 → 点控制条的 📌；想让它蹲在屏幕底部 → 点 ⬇️。

## 命令行

```bash
./run.sh status                      # 运行状态 / 权限 / 热键 / 浮窗列表（含层级与坐标）
./run.sh demo pin                    # 用合成图弹一个「置顶」浮窗（不需要屏幕录制权限）
./run.sh demo bottom                 # 同上，但贴屏幕底部
./run.sh capture full                # 整屏截图 → 浮窗
./run.sh capture rect 100 200 400 300 # 指定矩形（AppKit 全局坐标：左下原点）截图
./run.sh capture region              # 进入框选模式（需要人工拖鼠标）
./run.sh mode all bottom             # 把所有浮窗改成贴底
./run.sh copy all                    # 复制到剪贴板
./run.sh save 1 ~/Desktop/out.png    # 保存
./run.sh close all                   # 全部关闭
./run.sh default bottom              # 以后新浮窗默认贴底
./run.sh log 40                      # 看日志
./run.sh selftest                    # 纯逻辑自检（不需要 GUI）
./run.sh quit                        # 退出
```

所有 GUI 侧命令都返回单行 JSON，`status` 形如：

```json
{
  "ok": true,
  "permission": true,
  "hotkeys": { "region": "⌃⌥S", "full": "⌃⌥F" },
  "window_count": 1,
  "windows": [
    { "id": 1, "mode": "bottom", "level": 0, "frame": [625, 86, 400, 300],
      "image": [400, 300], "key": false, "visible": true }
  ]
}
```

`level` 就是 `NSWindow.level`：`3` = floating（置顶）、`0` = normal（贴底）。

## 代码结构

| 文件 | 作用 |
|------|------|
| `Sources/SnapFloat/main.swift` | 入口：带参数走 CLI，否则起菜单栏 GUI |
| `AppController.swift` | 菜单栏、热键注册、截图编排、浮窗注册表、控制指令 |
| `SelectionOverlay.swift` | 全屏冻结遮罩 + 拖拽框选（多屏，Esc 取消） |
| `ScreenCapture.swift` | 抓屏（CGDisplayCreateImage，失败回退 `screencapture`）、裁剪、PNG 编码、剪贴板 |
| `FloatWindow.swift` | 浮窗本体：无边框面板、拖拽、悬停控制条、右键菜单、键盘快捷键 |
| `Placement.swift` | 放置方式枚举 + 尺寸/贴底/夹取算法（纯函数） |
| `Geometry.swift` | 坐标系换算：AppKit 左下原点 ↔ 图像左上原点 ↔ Retina 像素（纯函数） |
| `HotKeySpec.swift` / `HotKeyCenter.swift` | Carbon 全局热键（支持多个热键共存） |
| `ControlServer.swift` / `CLI.swift` | unix socket 控制通道：单行请求 / 单行 JSON 响应 |
| `SelfTest.swift` | 34 项纯逻辑自检，`./run.sh selftest` |

## 验证记录

开发时留下的可复跑证据（详见 [`../findings/snapfloat-build-notes.md`](../findings/snapfloat-build-notes.md)）：

- `./run.sh selftest` → **34/34 通过**（坐标翻转、多屏裁剪、越界夹取、70% 缩放、贴底吸附、整点取整、热键编码）。
- 真实抓屏与系统工具对拍：同一区域 `screencapture -R` **逐像素平均差 0.0**。
- 真实框选（`tests/drag-probe` 合成拖拽）：选 600×300 → 图 1200×600 像素、浮窗 `frame=[300,400,600,300]`。
- 置顶/贴底切换实测：`level` 在 `3`（floating）与 `0`（normal）之间切换，贴底时 `y=52`（可用区下沿 + 16）。
- 复制/保存：剪贴板出现 `PNGf` 数据；保存的 PNG 是原始 1040×640（显示尺寸 520×320）。

截图证据在 `evidence/`：

| 文件 | 内容 |
|------|------|
| `11-float-pinned-closeup.png` | 置顶浮窗（📌 高亮 + 「置顶」） |
| `12-float-bottom-closeup.png` | 贴底浮窗（⬇ 高亮 + 「屏幕底部」，停在 Dock 上方） |
| `13-real-capture.png` | 真实框选抓到的 600×300 区域 |
| `15-overlay-selection-closeup.png` | 框选遮罩：变暗 + 选区 + 尺寸标签 + 四角把手 |
| `19-menubar-zoom.png` | 菜单栏相机图标（`status` 报出的精确坐标处） |

## 已知限制

- 只支持 macOS（本机 macOS 14 / Intel 已验证）。Windows 版可另起一个工程。
- 需要「屏幕录制」权限；未授权时抓屏返回空图，工具会提示去授权并重启。
  用 `./run.sh start`（内部走 `open`）启动时必须手动勾选一次；直接在终端里执行
  `SnapFloat.app/Contents/MacOS/SnapFloat` 会继承终端的权限，这是调试路径，不是常规用法。
- 框选不支持跨屏两个屏幕拼一张图：选区落在哪块屏幕（取交集面积最大者），就从那块屏幕裁剪。
- ad-hoc 签名意味着每次重新编译后，系统可能把它当成「新应用」再要一次权限。
- 上传/写入目标系统之类的行为一概没有：本工具只读屏幕、只写本机剪贴板与本机磁盘。
