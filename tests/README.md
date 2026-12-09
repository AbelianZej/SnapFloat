# SnapFloat 回归探针

四个独立小工具，不用测试框架，`swiftc` 直接编。它们存在的意义是能**在不给 GUI 授权的情况下**验证真问题。

| 探针 | 验证什么 | 依赖权限 |
|------|----------|----------|
| `capture-probe.swift` | 真实抓屏 + 选区裁剪（复用生产代码 `ScreenCapture/Geometry`），打印中间换算并落 PNG | 屏幕录制 |
| `drag-probe.swift` | 合成鼠标拖拽，驱动真实遮罩完成框选 | 辅助功能 |
| `ui-probe.swift` | 合成单击 / 按键（验证控制条按钮、Esc 关闭） | 辅助功能 |
| `panel-frame-probe.swift` | borderless 面板的 contentRect/frame 换算，排查「窗口莫名高 1pt」 | 无 |

## 编译

```bash
# 1) 抓屏探针：入口文件必须叫 main.swift，先拷到临时目录
mkdir -p /tmp/sfprobe && cp tests/capture-probe.swift /tmp/sfprobe/main.swift
swiftc -O -o /tmp/capture-probe /tmp/sfprobe/main.swift \
  Sources/SnapFloat/Geometry.swift Sources/SnapFloat/ScreenCapture.swift Sources/SnapFloat/Logger.swift \
  -framework AppKit -framework ImageIO -framework UniformTypeIdentifiers

# 2) 输入探针
swiftc -O -o /tmp/drag tests/drag-probe.swift -framework CoreGraphics
swiftc -O -o /tmp/ui   tests/ui-probe.swift   -framework CoreGraphics

# 3) 面板换算探针
swiftc -O -o /tmp/panel-probe tests/panel-frame-probe.swift -framework AppKit
```

## 用法

```bash
# 抓屏探针：AppKit 全局坐标 x y w h（左下原点）+ 输出路径
/tmp/capture-probe 100 200 400 300 /tmp/probe.png
#   permission(CGPreflightScreenCaptureAccess): true
#   screen frame=(0.0, 0.0, 1792.0, 1120.0) scale=2.0
#   cropRect ...: (200.0, 1240.0, 800.0, 600.0)
#   RESULT: OK 图 800x600

# 与系统工具对拍（同一区域，像素应完全一致）
screencapture -x -R 100,620,400,300 /tmp/sys.png
python3 - <<'PY'
from PIL import Image, ImageChops, ImageStat
a = Image.open('/tmp/probe.png').convert('RGB'); b = Image.open('/tmp/sys.png').convert('RGB')
print('mean diff:', sum(ImageStat.Stat(ImageChops.difference(a, b)).mean) / 3)
PY

# 合成拖拽：CGEvent 坐标（左上原点，point），hold = 按住 3 秒便于中途截屏
/tmp/drag 300 420 900 720 hold

# 合成单击 / 按键
/tmp/ui click 343 438      # 控制条「贴底」按钮
/tmp/ui key 53             # Esc
```

## 合成事件的坐标系（容易搞混）

- **AppKit 全局坐标**：原点在主屏**左下角**，y 向上 —— `SnapFloat status` 里的 `frame` 是这套。
- **CGEvent / `screencapture -R`**：原点在**左上角**，y 向下。
- 换算：`cgY = 屏幕高度 - appKitY`（单屏）；多屏要用外接矩形高度，见 `Geometry.toTopLeft`。
