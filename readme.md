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
| `raw-assets/custom/hanzi.txt` | 玩家自定义姓名可用的汉字 |
| `raw-assets/farm-rpg/`、`raw-assets/textures/` | 游戏图集，筛选规则见 `manifest.zon` |
| `raw-assets/custom/light.png`、`gradient.png`、`spot.png` | 图集中的自建绘制素材 |
| `raw-assets/audio/` | 音乐和音效 |
| `raw-assets/textures/UI/farm-rpg-bg.png` | 首页背景 |
| `raw-assets/custom/cursor.png` | 鼠标光标 |
| `raw-assets/custom/icon.png` | 窗口、网页和打包图标的原图 |

图集工具按 `manifest.zon` 中的 `.atlas.circle = 16` 生成白色圆图 `ZhuYuCircle`，
供基础绘制使用。`.atlas.reserved` 为战斗头像和待机帧预留 128×64 的
`ZhuYuReserved` 区域。

重新生成资产需要将这些工具放到 `PATH` 中：

- [FFmpeg](https://ffmpeg.org/)：音频转换，需要 `ffmpeg` 和 `ffprobe`。
- [pngquant](https://pngquant.org/) 用于压缩首页背景。
- [oxipng](https://github.com/oxipng/oxipng)：可选，检测到时自动无损优化 PNG 和 ICO。

修改素材、字体用字或 `manifest.zon` 后，重新生成资产：

```sh
zig build res
```

原始素材请保存在 `raw-assets/`，生成资源时会重建 `assets/` 中的输出目录。
字体用字来自中英文文案、汉字表和引擎默认字符集。`manifest.zon` 中的
`.font.format = .zlib` 让构建工具直接在 `assets/font/` 生成压缩字形描述和
位图，游戏启动时通过资源清单中的 `font` 异步加载字形描述。
普通构建直接使用已生成的资产。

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
| WASD / 方向键 | 移动或菜单导航 |
| F / 手柄西键（Xbox X） | 交互或推进对白 |
| F / Enter / 空格 | 菜单确认，选中物品时打开操作菜单 |
| Q / Esc | 菜单取消或返回 |
| L | 开关随身灯（室内或夜间可亮） |
| E | 打开背包，或从任意页签关闭背包 |
| I / 手柄 Back | 打开或切回物品页，在物品页再次按下关闭背包 |
| Tab / Shift + Tab | 背包内循环切换到下一页签 / 上一页签 |
| Tab / 手柄北键（Xbox Y） | 探索时显示或隐藏底部快捷栏 |
| 1–9、0 / 点击快捷栏槽位 | 选择快捷栏槽位 |
| 鼠标左键 | 对指针处的目标格使用快捷栏选中的工具或种子 |
| G / 手柄南键（Xbox A） | 按角色朝向使用工具或播种 |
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
| 点「背包」 / 点面板右上角关闭按钮 | 打开 / 关闭背包 |
| 在背包页点选背包或快捷栏物品 | 在面板底部查看物品详情 |
| 双指捏合 / 张开 | 缩小 / 放大世界视野 |
| 点钟面 | 开关随身灯（室内或夜间可亮） |
| 点右上角按钮 | 在标题页打开设置，在游戏中打开暂停菜单 |

背包页始终显示快捷栏，关闭菜单后恢复探索界面原有的快捷栏显隐状态。
桌面和触屏都可以在背包内拖动整理物品，从背包拖到快捷栏绑定，或把快捷栏物品拖到面板外解绑。
触屏在标题页、暂停菜单和弹窗中直接点击菜单项。

## 参考

- [C++ TinyFarm](https://github.com/WispSnow/TinyFarm)
- [C++ 游戏开发之旅](https://github.com/WispSnow/cppgamedev)
