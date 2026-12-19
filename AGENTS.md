# 项目规则

## 模块边界

- **单向分层依赖**：`config`、`component`、`resource` 为基础数据与状态层；
  `system/` 只依赖基础层与 `spawn`，禁止反向导入 `ui/`、`scene`、`title`；
  `ui/` 负责界面交互与展示，不反向驱动场景切换（通过返回值上报请求）。

## 素材与配置

- `raw-assets/` 下的教程原始素材禁止修改，
  项目自定义素材放在 `raw-assets/custom/`。
- ZON 文件不受 88 字符行长限制，沿用 `zig fmt` 默认格式。

## 代码与提交

- 默认不使用函数指针；除非受外部平台接口约束并经用户确认，
  不得在方案或实现中引入函数指针。
- 本地联调 ZhuYu 时使用 `zig build -fincremental --fork /root/github/ZhuYu`
  （测试同理），不临时修改 `build.zig.zon`。
- 提交标题格式为 `类型: 具体改动`，直接说明交付的功能或修复，
  禁止使用「升级 ZhuYu」「适配 ZhuYu」等表述。
