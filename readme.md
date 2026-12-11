# TinyFarm · 迷你农场

一个使用 Zig 编写的 2D 农场游戏，基于 [ZhuYu](https://github.com/jiangbo/ZhuYu)
引擎和 [MiGu](https://github.com/jiangbo/MiGu) ECS。

参考 C++ TinyFarm 的源码和《OpenGL 与迷你农场》课程，逐步完善游戏，项目仍在开发中。

![游戏截图](readme.png)

## 生成资产

使用 Zig 0.17.1。以下命令都在项目根目录执行，首次构建会获取
`build.zig.zon` 中指定的依赖。

原始素材放在 `raw-assets/`，游戏读取生成后的 `assets/`：

| 原始素材 | 用途 |
| --- | --- |
| `raw-assets/fonts/VonwaonBitmap-16px.ttf` | 16px 位图字体 |
| `raw-assets/farm-rpg/`、`raw-assets/textures/` | 游戏图集，筛选规则见 `build.zig` |
| `raw-assets/custom/circle.png`、`light.png`、`gradient.png`、`spot.png` | 图集中的自建绘制素材 |
| `raw-assets/audio/` | 音乐和音效 |
| `raw-assets/textures/UI/farm-rpg-bg.png` | 首页背景 |
| `raw-assets/custom/cursor.png` | 鼠标光标 |
| `raw-assets/custom/icon.png` | 窗口、网页和打包图标的原图 |

重新生成资产需要将这些工具放到 `PATH` 中：

- [FFmpeg](https://ffmpeg.org/)：音频转换，需要 `ffmpeg` 和 `ffprobe`。
- [oxipng](https://github.com/oxipng/oxipng)：可选，检测到时自动无损优化 PNG 和 ICO。

先生成字体，再生成引用字体图片的图集。音频转换、独立素材复制和地图转换可分别执行：

```sh
zig build font
zig build atlas
zig build audio
zig build copy
zig build icon
zig build tiled
```

| 命令 | 当前配置及输出 |
| --- | --- |
| `font` | 从 `src/` 和引擎统计界面收集字符，补齐可打印 ASCII；输出固定 1024×1024 的无抗锯齿位图到 `assets/font/`，更新 `src/zon/font.zon` |
| `atlas` | 筛选图片并预乘 Alpha，生成固定 1024×1024 的图集到 `assets/atlas/`，更新 `src/zon/atlas.zon`，同时引用字体页面 |
| `audio` | 输出到 `assets/audio/`，采样率 11025Hz，Vorbis 质量 0 |
| `copy` | 更新首页背景和鼠标光标到 `assets/` |
| `icon` | 将原图转换为 `assets/icon.ico`，供窗口和网页使用 |
| `tiled` | 从 `raw-assets/maps/` 生成 `assets/maps/` 下的地图和瓦片集 `.zlib` |

字体由 ZhuYu 的 TrueType 工具直接生成。使用本地引擎时，给命令加
`--fork ../ZhuYu`，例如 `zig build --fork ../ZhuYu font`。

修改源码中的文字后，依次运行 `font`、`atlas`。字体工具写完新图片和字体描述后，
会清理 `assets/font/` 中的旧 PNG。运行 `atlas` 更新合并图集中的字体页路径。
修改图集素材后运行 `atlas`；修改音频后运行 `audio`。这两个命令会重建各自的输出目录。
修改首页背景或鼠标光标后运行 `zig build copy`，修改图标后运行 `zig build icon`。
修改 Tiled 素材后运行 `zig build tiled`。构建时安装已生成的地图和瓦片集，游戏按需加载。

## 构建与运行

已准备好资产后，直接运行游戏：

```sh
zig build run
```

构建和测试：

```sh
zig build
zig build test
```

原生产物位于 `zig-out/bin/`，默认安装可执行文件 `tinyfarm` 和 `assets/`。

构建嵌入版：

```sh
zig build -Dpack=true
```

构建时会把已生成的 `assets/` 打成未压缩的 `assets.pack` 并嵌入程序。嵌入版运行时
无需旁边的 `assets/` 目录，复用构建输出目录时可能仍看到普通构建留下的资产目录。

发布构建：

```sh
zig build -Doptimize=fast
```

### Web

先安装 Emscripten，再构建。产物位于 `zig-out/web/`：

```sh
zig build install-emsdk -Dtarget=wasm32-emscripten
zig build -Dtarget=wasm32-emscripten
```

将 `zig-out/web/` 作为静态站点目录，通过 HTTP 访问站点根路径即可打开 `index.html`。


## 操作

### 桌面

| 输入 | 操作 |
| --- | --- |
| WASD / 方向键 | 移动 |
| F | 交互 |
| L | 开关随身灯（室内或夜间可亮） |
| I | 打开或关闭背包 |
| Tab | 显示或隐藏快捷栏 |
| 1–9、0 / 点击快捷栏槽位 | 选择快捷栏槽位 |
| 鼠标左键 / G | 对指针处的目标格使用快捷栏选中的工具或种子 |
| 右键点击背包或快捷栏里的草莓、土豆 | 消耗一个作物，获得三颗对应种子 |
| 鼠标滚轮 / 中键 | 缩放世界视野 / 恢复 2× |
| P / Esc | 暂停 |
| X | 切换调试信息 |

### 触屏

| 操作 | 功能 |
| --- | --- |
| 拖动左侧摇杆 | 上下左右移动 |
| 点快捷栏槽位，再点「工具」 | 按角色朝向选格，使用工具或播种 |
| 点「交互」 | 与场景交互或推进对话 |
| 点「背包」 | 打开或关闭背包 |
| 打开背包后点「隐藏栏」或「显示栏」 | 切换快捷栏显隐，保留槽位绑定和选中项 |
| 在背包里点选草莓或土豆，再点「使用」 | 消耗一个作物，获得三颗对应种子 |
| 双指捏合 / 张开 | 缩小 / 放大世界视野 |
| 点钟面 | 开关随身灯（室内或夜间可亮） |
| 点右上角按钮 | 在标题页打开设置，在游戏中打开暂停菜单 |

桌面和触屏都可以在背包内拖动整理物品，从背包拖到快捷栏绑定，或把快捷栏物品拖到面板外解绑。
触屏在标题页、暂停菜单和弹窗中直接点击菜单项。

## 参考

- [C++ TinyFarm](https://github.com/WispSnow/TinyFarm)
- [C++ 游戏开发之旅](https://github.com/WispSnow/cppgamedev)
