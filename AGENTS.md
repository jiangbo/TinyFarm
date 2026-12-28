# 项目规则

## 教程一致性

- 所有玩法、交互、界面与视觉表现均须与参考教程 `TinyFarmRPG` 保持一致，
  禁止擅自修改、简化或替换方案；如确需偏离教程，须先说明差异并经用户明确确认。

## 模块边界

- **单向分层依赖**：`config`、`component`、`resource` 为基础数据与状态层；
  `system/` 只依赖基础层与 `spawn`，禁止反向导入 `ui/`、`scene`、`title`。
- **系统公开接口**：`system/` 下的具体系统只公开 `update(world)` 或
  `update(world, delta)`，其余函数保持私有。系统之间通过 ECS 数据传递信息。
  `system/system.zig` 统一调度各系统，只公开 `update(world, delta)` 和
  `sync(world)`。`scene` 只通过这两个入口调度系统，禁止直接调用具体系统。
- **请求处理**：`ui/` 是动作发起方，能自行处理的请求就地处理，可以直接修改
  `world` 中的资源和组件。无法处理的请求通过返回值交给上一级调用方。
  各级遵循同一规则，直到有一层能够处理，最终由 `scene` 处理剩余请求。
  场景切换由 `scene` 执行。

## 素材与配置

- `raw-assets/` 下的教程原始素材禁止修改，
  项目自定义素材放在 `raw-assets/custom/`。
- ZON 文件不受 88 字符行长限制，仍按字段语义和层级换行。坐标、颜色等简单值
  可单行。控件状态中的 `.offset` 和 `.text` 分行，`.text` 内的 `.color` 和
  `.shadow` 也分行。用尾逗号让 `zig fmt` 保留分层排版。

## 代码与提交

- 默认不使用函数指针；除非受外部平台接口约束并经用户确认，
  不得在方案或实现中引入函数指针。
- 本地联调 ZhuYu 时使用 `zig build -fincremental --fork /root/github/ZhuYu`
  （测试同理），不临时修改 `build.zig.zon`。
- 提交标题格式为 `类型: 具体改动`，直接说明交付的功能或修复，
  禁止使用「升级 ZhuYu」「适配 ZhuYu」等表述。
