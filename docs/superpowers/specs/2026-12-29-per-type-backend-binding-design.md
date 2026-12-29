# 按壁纸类型绑定后端设计

## 背景

当前配置只有一个全局 `active_backend`，点击任意壁纸都使用同一个后端。静态壁纸和视频壁纸往往需要不同的后端命令（例如 `swaybg` / `wallpaper set` 与 `mpvpaper`），全局后端会迫使用户在两类壁纸之间来回切换设置。

本设计把后端绑定改为按壁纸类型独立配置：每种类型明确绑定一个后端，允许未绑定。该设计是对 `2026-12-29-wallpaper-picker-design.md` 的后续修订；实现时同步更新主设计文档和 `README.md`。

## 目标与非目标

目标：

- 静态壁纸、视频壁纸各自绑定一个后端，设置页选择并持久化。
- 同一后端可同时服务两种类型；也允许某种类型未绑定。
- 旧配置从 `active_backend` 自动迁移。
- 不改动现有命令模板、显示器选择、缩略图和常驻进程替换逻辑。

非目标：

- 不实现自定义分类和自定义分类的绑定 UI（仍按主设计 §12 留待后续）；数据模型以类型字符串为 key，方便以后扩展。
- 不为一个类型配置多个候选后端。
- 不在添加后端时自动绑定。

## 数据模型

`Config` 移除 `active_backend`，新增按类型字符串映射到后端 ID 的绑定表（Vala 中可用以 `string` 为 key/value 的 map；未绑定即没有对应条目）。

新增/调整方法：

- `Backend? get_backend_for_kind (string kind)`：按类型取绑定后端；未绑定或后端不存在时返回 `null`。
- `void set_backend_for_kind (string kind, string? backend_id)`：`backend_id` 为 `null` 或空字符串时清除该类型绑定；非空时仅当 `find_backend (backend_id) != null` 才写入，否则不变。
- `void remove_backend (string id)`：删除后端后，清除所有绑定到该后端的类型（全部变为未绑定），不回退到第一个后端。
- `Config.create_default ()` 中静态和视频都绑定预置的 `wallpaper-daemon` ID。

`static` / `video` 仍是内置类型标识，继续通过现有 `KIND_STATIC` / `KIND_VIDEO` 常量使用。`set_backend_for_kind` 对未知 kind 也可写条目不报错，为以后扩展留边界；当前 UI 只展示静态和视频。

## 配置格式与迁移

新配置写 `backend_bindings` JSON 对象，不再写 `active_backend`：

```json
{
  "static_directories": ["/home/you/Pictures/wallpapers"],
  "video_directories": ["/home/you/Pictures/wallpapers/video"],
  "selected_output": "all",
  "backend_bindings": {
    "static": "wallpaper-daemon",
    "video": "wallpaper-daemon"
  },
  "backends": [
    {
      "id": "wallpaper-daemon",
      "name": "wallpaper daemon",
      "command": "wallpaper set {path} {output}",
      "mode": "oneshot"
    }
  ]
}
```

规则：

- 始终输出 `backend_bindings` 对象（可以为空对象 `{}`）；只写入非空绑定，key 按字典序输出以保证稳定。
- 每个绑定值必须是字符串或 `null`。`null` 或空字符串表示未绑定；其他类型视为配置损坏，`ConfigStore.parse` 返回 `null`。
- 读取到指向已不存在后端的 ID 时，该绑定视为未绑定。
- 同时存在 `backend_bindings` 和旧 `active_backend` 时优先使用 `backend_bindings`。
- 只有旧 `active_backend`：
  - 非空字符串且在已解析后端中存在：静态和视频都绑定到它。
  - 非空字符串但后端不存在、`null` 或空字符串：静态和视频都未绑定。
- 两者都不存在：保留默认绑定，即静态和视频都尝试绑定 `wallpaper-daemon`；若当前后端列表中没有该 ID，则视为未绑定。

## 界面

### 设置页

在“后端”分组之前新增“类型绑定”分组，包含两个 `Adw.ComboRow`：

- “静态壁纸后端”
- “视频壁纸后端”

每行模型为：“未绑定”后跟所有后端名称。选中后立即写入对应类型绑定并保存配置，发出 `changed(false)` 让主窗口刷新。读写下拉框时避免重建触发的选择信号误保存（使用更新中标志）。

后端列表行移除原来的“当前后端”复选框；每行保留名称、命令模板副标题、类型徽标以及编辑、删除按钮。添加后端不修改任何绑定；编辑后端名称/模板/类型按 ID 保持绑定；删除后端时清除引用它的绑定并重建“类型绑定”下拉框，使对应项显示“未绑定”。

### 主窗口

- 顶栏后端标签随当前可见标签页显示：“静态后端：<名称>”或“视频后端：<名称>”；未绑定显示“静态后端：未绑定”/“视频后端：未绑定”。标签切换时刷新。
- 设置修改后刷新当前类型的标签。
- 点击缩略图应用时，按 `WallpaperItem.kind` 取对应绑定后端：
  - 未绑定：toast 提示“请先在设置中为静态壁纸选择后端”或“请先在设置中为视频壁纸选择后端”，不执行命令。
  - 已绑定：调用现有 `BackendRunner.apply`，应用前清理所有已跟踪常驻进程的逻辑不变，因此静态与视频后端之间切换也会终止旧常驻进程。

## 错误处理

- 某类型未绑定或绑定后端已被删除：应用时对应类型 toast 提示，不执行。
- 配置文件中的 `backend_bindings` 结构非法：按现有损坏配置逻辑回退默认配置并标记 `last_load_failed`。
- 绑定到不存在的后端：加载时归一化为未绑定，不视为配置损坏。
- 后端名称重复时下拉框按索引映射到对应后端 ID，仍可区分。

## 测试与验证

单元测试（`tests/test-config-store.vala`）：

- 默认配置静态和视频都绑定 `wallpaper-daemon`。
- 设置/清除某类型绑定；绑定不存在的后端 ID 不生效；同一后端可绑定两类；未知 kind 可存取。
- 序列化/解析往返：两类分别绑定不同后端、一类绑定一类未绑定、两类都未绑定；序列化结果不再包含 `active_backend`。
- 删除被绑定后端后，所有引用它的类型变为未绑定，其余绑定保留。
- 旧配置 `active_backend` 迁移：有效值绑定两类；`null`/空字符串/不存在的后端使两类未绑定。
- 同时存在两种字段时优先 `backend_bindings`。
- 非法 `backend_bindings`（非对象、非字符串值）导致解析失败；不存在后端的 ID 归一化为未绑定。

UI 与集成验证：

- 临时 Vala harness 验证设置页下拉框选项、选择后持久化、删除被绑定后端后显示“未绑定”、编辑后端名称后绑定仍在。
- 主窗口切换静态/视频标签页时顶栏标签显示对应绑定；使用 stub 后端分别从两个标签页应用，确认分别调用对应后端命令；未绑定时 toast 含类型提示。
- 真实应用使用隔离配置启动，确认点击“添加目录”不崩溃且现有功能回归正常。

文档同步：

- 更新主设计文档的配置字段、设置页、应用规则和验收标准。
- 更新 `README.md` 的配置示例、使用说明、后端绑定说明和手动验收清单。
