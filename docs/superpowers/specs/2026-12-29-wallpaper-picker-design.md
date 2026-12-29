# Wallpaper Picker 设计文档

- 日期：2026-12-29
- 状态：已实现（按类型绑定后端的后续修订见 `2026-12-29-per-type-backend-binding-design.md`）
- 项目目录：`~/Project/Vala/wallpaper-picker`
- 应用 ID：`com.paxseeker.WallpaperPicker`
- 可执行文件名：`wallpaper-picker`

## 1. 目标与范围

一个在 NixOS + niri（Wayland）上使用的图形化壁纸选择器。它自己不渲染壁纸，只负责：

- 壁纸目录分为“静态壁纸目录”和“视频壁纸目录”两类，由用户在对应分类下自行添加；递归扫描后在主界面的两个标签页（静态壁纸 / 视频壁纸）中以缩略图墙展示
- 选择目标显示器，点击缩略图后立即应用，窗口保持打开以便连续切换
- 把壁纸路径通过命令模板交给用户自定义的后端程序执行（如 `swaybg`、`wallpaper`、`zpaper`）
- 支持多个后端，每个后端有名称、命令模板、类型（执行一次 / 常驻进程）；静态壁纸和视频壁纸各自绑定一个后端（允许未绑定，同一后端可同时绑定两类）

不在本次范围内：在线壁纸下载、幻灯片轮播、收藏/搜索/筛选、图片编辑、托盘常驻、layer-shell 嵌入、合成器专用 IPC、Windows/macOS 支持；自定义分类与脚本化缩略图/后端输入留作后续扩展（见第 12 节）。

## 2. 技术栈与项目结构

- 语言与库：Vala 0.56、GTK4、libadwaita、json-glib、libgee（`gee-0.8`）
- 构建：meson + ninja
- 视频缩略图：运行时调用 `ffmpeg`（本机已有）
- 显示器枚举：GDK（`Gdk.Display.get_monitors()` + `Gdk.Monitor.get_connector()`），不调用 niri IPC
- 用 Nix flake 管理开发环境与打包：输入 `github:NixOS/nixpkgs/nixos-26.05`，`devShells.default` 提供 `vala`、`gtk4`、`libadwaita`、`json-glib`、`libgee`、`meson`、`ninja`、`pkg-config`、`ffmpeg`；`packages.default` 提供 `wallpaper-picker` 安装包；提交 `flake.lock`

目录结构：

```
wallpaper-picker/
├── meson.build
├── flake.nix
├── flake.lock
├── src/
│   ├── main.vala
│   ├── config/
│   │   ├── Config.vala          # 配置模型：静态/视频目录、后端、类型绑定、选中显示器
│   │   └── ConfigStore.vala     # JSON 读写、默认值、原子保存
│   ├── library/
│   │   ├── WallpaperItem.vala   # 壁纸条目（路径、静态/视频分类、显示名）
│   │   ├── LibraryScanner.vala  # 按分类递归扫描与扩展名过滤
│   │   └── ThumbnailCache.vala  # 缓存键、图片/视频缩略图生成
│   ├── backend/
│   │   ├── CommandTemplate.vala # 命令模板解析、校验、占位符替换
│   │   ├── Outputs.vala         # GDK 显示器枚举
│   │   ├── ProcessState.vala    # state.json 条目与读写
│   │   └── BackendRunner.vala   # 命令调用、常驻进程管理
│   └── ui/
│       ├── AppWindow.vala       # 主窗口
│       ├── WallpaperTile.vala   # 缩略图瓷砖
│       ├── SettingsDialog.vala  # 设置对话框
│       └── BackendEditorDialog.vala # 后端编辑对话框
└── tests/                       # GLib.Test 单元测试
```

分层规则：`ui/` 不直接拼命令、不直接读写文件/进程，只通过 `config/`、`library/`、`backend/` 暴露的接口工作，便于单元测试。

## 3. 数据与持久化

### 3.1 配置文件

路径：`~/.config/wallpaper-picker/config.json`，格式：

```json
{
  "static_directories": ["/home/paxseeker/Pictures/wallpapers/static"],
  "video_directories": ["/home/paxseeker/Pictures/wallpapers/video"],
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

- `static_directories`：静态壁纸目录列表（只扫描图片）；`video_directories`：视频壁纸目录列表（只扫描视频）；两个列表各自独立，允许同一路径同时出现在两边（两边按各自规则扫描）
- `backends[].mode` 取值：`oneshot`（执行一次）或 `persistent`（常驻进程）
- `selected_output`：`"all"` 或输出连接器名（如 `"DP-1"`）；启动或刷新时若该输出不存在则回退为 `"all"` 并保存
- `backend_bindings`：按壁纸类型字符串（目前为 `static`、`video`，后续自定义分类可扩展）映射到后端 `id`；值为空字符串、`null` 或缺少该 key 表示该类型未绑定；同一后端可同时绑定静态和视频
  - 始终序列化为 JSON 对象（无绑定则为 `{}`，不输出未绑定项），key 按字典序输出；不再写入旧的 `active_backend`
  - 读取到指向已不存在后端的 ID 时，该绑定归一化为未绑定，不视为配置损坏
  - `backend_bindings` 不是对象，或值不是字符串/`null` 时视为配置损坏
  - 旧配置迁移：若只有 `active_backend`，且为非空字符串并在已解析后端中存在，则静态和视频都绑定到它；为 `null`、空字符串或后端不存在时两类都未绑定；同时存在 `backend_bindings` 与 `active_backend` 时优先使用 `backend_bindings`
- 首次启动（无配置文件）预置 3 个后端：
  - `swaybg` → `swaybg -o {output} -i {path}`（常驻）
  - `wallpaper daemon` → `wallpaper set {path} {output}`（执行一次）
  - `zpaper` → `zpaper -o {output} -i {path}`（常驻）
  - 默认静态和视频都绑定 `wallpaper daemon`（`backend_bindings.static = backend_bindings.video = "wallpaper-daemon"`），`static_directories` 与 `video_directories` 均为空，`selected_output` 为 `"all"`；若配置中后端列表不含该 ID，则加载后归一化为未绑定
- 后端 `id` 创建时生成唯一字符串（如 `GLib.Uuid.string_random()`），编辑不改变 `id`，绑定关系按 `id` 保持
- 删除后端时，清除所有引用该后端 ID 的类型绑定，对应类型变为未绑定，不回退到其他后端；添加后端不会自动绑定任何类型
- 保存：写入同目录临时文件后 rename 原子替换，自动创建父目录；配置改动即时保存
- 配置文件损坏/解析失败：记录日志并向用户显示 toast 提示，内存中使用默认配置；下次保存时原子覆盖损坏文件

### 3.2 常驻进程状态文件

路径：`~/.cache/wallpaper-picker/state.json`，格式：

```json
{
  "processes": [
    {
      "pid": 1234,
      "output": "DP-1",
      "backend_id": "swaybg",
      "argv": ["swaybg", "-o", "DP-1", "-i", "/path/a.png"]
    }
  ]
}
```

- 每次启动常驻进程后写入；每次结束时同步更新
- 关闭选择器窗口时不结束常驻进程，也不删除对应 state 条目（壁纸继续显示）
- 下次应用前读取 state，逐个校验并终止旧进程（见 4.3）

### 3.3 缩略图缓存

- 位置：`~/.cache/wallpaper-picker/thumbs/<hash>.png`
- 缓存键：`SHA256(realpath + "|" + mtime + "|" + size + "|" + thumb_width + "|" + thumb_height)`，哈希以十六进制作为文件名
- 写入方式：临时文件 + rename；生成失败不写缓存
- 缓存文件缺失或损坏时重新生成

## 4. 后端执行模型

### 4.1 命令模板

- 字段：`name`（非空）、`command`（模板字符串）、`mode`（`oneshot` / `persistent`）
- 占位符：
  - `{path}`：必填，壁纸文件的绝对路径
  - `{output}`：可选，目标显示器连接器名
- 校验规则：`command` 非空；`GLib.Shell.parse_argv(command)` 解析成功；解析后的参数中至少出现一次 `{path}`。不满足时编辑对话框显示错误且不能保存
- 解析顺序：先用 `GLib.Shell.parse_argv` 把**模板**拆成 argv（支持引号），再在每个参数中把 `{path}` / `{output}` 字面替换为原始字符串。替换不经过 shell，不追加额外引号，因此路径包含空格、引号、`$` 或非 ASCII 字符都安全
- 不通过 `/bin/sh -c` 执行；需要管道的场景由用户写成 `sh -c "..."` 的形式放进模板（引号由 `parse_argv` 处理）
- 应用前检查命令中 `{path}`（构建时已保证）和 `{output}` 是否出现；`has_output` 为真表示模板包含 `{output}`

### 4.2 调用次数与 `{output}` 规则

设当前显示器选择为 `S`，当前输出列表为 `O`（见第 5 节）：

| `S` | 模板含 `{output}` | 行为 |
| --- | --- | --- |
| 某个具体输出 | 是 | 执行 1 次，`{output}` = 该输出名 |
| 某个具体输出 | 否 | 不执行，toast 提示“当前后端未使用 {output}，无法指定显示器” |
| `all` | 是 | 对 `O` 中每个输出各执行 1 次，每次 `{output}` = 对应输出名 |
| `all` | 否 | 只执行 1 次，由后端自己铺满所有显示器 |

- `O` 为空时不执行，toast 提示“未找到可用显示器”

### 4.3 执行与进程生命周期

统一的应用流程 `apply(path, backend, selected_output)`：

1. 计算本次需要执行的调用列表（argv 列表 + 对应输出名，可能为空或多项）
2. 结束此前由本程序托管的所有常驻进程（无论是本次运行启动的还是 state.json 中记录的）：
   - 对每个记录的 pid，读取 `/proc/<pid>/cmdline`，按 NUL 分割后与记录的 `argv` 逐项比较；一致才认为是自己启动的进程，才发送信号
   - 先 `SIGTERM`，最多等待 2 秒；仍存活则 `SIGKILL`
   - 进程已不存在或 cmdline 不匹配时不发信号，直接从 state 中移除该条目
3. 按调用列表启动新命令

`oneshot`（执行一次）：

- 用 `Gio.SubprocessLauncher` 启动（搜索 PATH），捕获 stdout/stderr
- 逐项依次执行并等待退出，不阻塞 UI 线程（异步）
- 全部成功：toast “已应用：<后端名>”
- 任一非零退出：toast 显示输出名、退出码和 stderr 第一行非空内容

`persistent`（常驻进程）：

- 每项各启动一个进程，保存 `Gio.Subprocess` 句柄并把 pid/argv 写入 state.json
- 启动后立即 toast “已应用：<后端名>”
- 进程提前退出（不是本程序主动结束的）：从内存与 state 移除，toast “后端已退出（<输出名>）：<stderr 第一行>”
- 本程序主动结束的进程不触发错误 toast（用标记区分）

其他：

- 命令启动失败（找不到程序、权限不足等）：toast “无法启动后端 <名称>：<错误信息>”
- 应用后窗口不关闭；不记住上次应用的壁纸（高亮仅保留在本次运行内存中）
- 退出应用：不结束常驻进程，保留 state.json

## 5. 显示器选择

- 输出列表来自 `Gdk.Display.get_default().get_monitors()`：
  - 名称取 `Gdk.Monitor.get_connector()`；为空时取 `Gdk.Monitor.get_description()`；仍为空则用 `输出 <序号>`
  - 去重（连接器名重复时保留第一个），保持 GDK 返回顺序
- 刷新时机：主窗口映射时、每次打开显示器下拉时
- 主窗口 HeaderBar 中的 `Gtk.DropDown`：第一项固定为“全部显示器”（值 `all`），其后为各输出名；切换后立即写入 `config.selected_output`
- 配置里保存的输出名当前不存在时回退到 `all` 并保存

## 6. 扫描与缩略图

### 6.1 扫描

- 扫描分为两个独立集合：静态壁纸（`static_directories`）和视频壁纸（`video_directories`）
- 扩展名（大小写不敏感）按分类过滤，互不交叉：
  - 静态壁纸目录只接受图片：`jpg`、`jpeg`、`png`、`webp`、`bmp`、`gif`（其中的视频文件忽略）
  - 视频壁纸目录只接受视频：`mp4`、`webm`、`mkv`、`mov`、`m4v`（其中的图片文件忽略）
- 对两个列表中每个目录分别递归扫描；跳过以 `.` 开头的文件和目录
- 目录不存在或不可读：跳过，记录到该目录的错误信息（设置里对应分类下的该行显示副标题警告）
- 每个集合内部以规范化路径（realpath）去重；排序规则：文件名（大小写不敏感）升序，同名按完整路径升序
- 扫描在后台线程执行；完成后通过主循环回到 UI 更新列表；每次重扫递增代数（generation），旧代数的结果丢弃
- 任一分类的目录增删后自动触发重扫

### 6.2 缩略图生成

- 尺寸：256×144（16:9）
- 线程模型：后台 `GLib.ThreadPool`，最大并发 2；结果通过 `GLib.Idle.add` 交回 UI；每条壁纸只入队一次
- 图片：用 GdkPixbuf 按保持宽高比缩放再居中裁剪到 256×144（cover），写入 PNG 缓存
- 视频：调用 `ffmpeg -v error -ss 1 -i <path> -frames:v 1 -vf "scale=256:144:force_original_aspect_ratio=increase,crop=256:144" -y <tmp.png>`；失败或无输出时用 `-ss 0` 重试一次；仍失败则不写缓存，UI 显示占位图标
- `ffmpeg` 不在 PATH 时视频条目直接显示占位图标（tooltip 说明“无法生成视频缩略图”）
- 缩略图生成失败不影响其他条目，也不影响点击应用

## 7. 界面与交互

### 7.1 主窗口（`AppWindow`）

- `Adw.ApplicationWindow`，默认 1100×750，最小 640×420
- `Adw.HeaderBar`：
  - 左侧：`添加目录` 图标按钮（打开文件夹选择器，添加到当前标签页对应的分类）、显示器 `Gtk.DropDown`
  - 中间（title widget）：`Adw.ViewSwitcher`，绑定 `Adw.ViewStack`，两个页面为“静态壁纸”和“视频壁纸”
  - 右侧：按当前可见标签页显示后端小标签（“静态后端：<名称>”或“视频后端：<名称>”；对应类型未绑定时显示“静态后端：未绑定”/“视频后端：未绑定”，过长省略，切换标签页或设置变更时刷新）、扫描/加载时的 `Adw.Spinner`、设置图标按钮（打开设置对话框）
- 内容：`Adw.ViewStack` 两个页面，每页为 `Gtk.ScrolledWindow` → `Gtk.FlowBox`（`homogeneous`、`selection-mode = NONE`、自动换行、间距 12、外边距 16）；静态页只显示静态目录扫出的图片，视频页只显示视频目录扫出的视频，各自维护滚动位置
- 空态（每页各自的 `Adw.StatusPage`）：
  - 静态页无静态目录：“还没有静态壁纸目录”，按钮“添加静态壁纸目录”；有目录但没扫到图片：“静态壁纸目录里没有找到图片”，按钮“打开设置”
  - 视频页无视频目录：“还没有视频壁纸目录”，按钮“添加视频壁纸目录”；有目录但没扫到视频：“视频壁纸目录里没有找到视频”，按钮“打开设置”
  - 有文件但某类型未绑定后端（或绑定的后端已被删除）：正常显示缩略图墙，点击该类型壁纸时 toast 提示“请先在设置中为静态壁纸选择后端”或“请先在设置中为视频壁纸选择后端”，不执行命令

### 7.2 缩略图瓷砖（`WallpaperTile`）

- 结构：固定 16:9 的 `Gtk.Picture`（缩略图加载前显示占位图标）+ 下方一行省略文件名
- 视频条目在缩略图右下角叠加播放角标；tooltip 显示完整路径
- 点击：按该壁纸类型（`item.kind`）的绑定后端与显示器选择执行应用流程
- 当前高亮：最近一次成功应用流程所针对的壁纸路径对应瓷砖加 `.current` 样式类（仅内存记录）

### 7.3 设置对话框（`SettingsDialog`）

`Adw.PreferencesDialog`，标题“设置”，包含四组：

- **静态壁纸目录**
  - 每行：路径（`Adw.ActionRow`），目录无效时副标题显示“目录不存在或不可读”，右侧删除按钮
  - 末行：“添加静态壁纸目录”，点击打开 `Gtk.FileDialog` 选择文件夹，确认后追加到 `static_directories` 并重扫
- **视频壁纸目录**
  - 每行：路径（`Adw.ActionRow`），目录无效时副标题显示“目录不存在或不可读”，右侧删除按钮
  - 末行：“添加视频壁纸目录”，点击打开 `Gtk.FileDialog` 选择文件夹，确认后追加到 `video_directories` 并重扫
- **类型绑定**
  - 两行 `Adw.ComboRow`：“静态壁纸后端”和“视频壁纸后端”
  - 选项为“未绑定”后跟所有后端名称（按后端列表顺序）；当前绑定按后端 ID 定位，重名后端也能区分
  - 选择后立即写入对应类型的 `backend_bindings` 并保存；重建下拉框时不能触发误保存
  - 添加后端不会自动绑定；编辑后端名称/模板/类型后绑定关系按 ID 保持；删除后端按 3.1 规则清除引用它的类型绑定，下拉框自动回到“未绑定”
- **后端**
  - 每行：名称 + 类型徽标（“执行一次” / “常驻进程”）为标题，命令模板为副标题；右侧编辑、删除按钮
  - 末行：“添加后端”，打开 `BackendEditorDialog`
  - 列表为空时显示说明文字提示添加

任何改动立即写配置；目录改动触发重扫；类型绑定或后端改动刷新主窗口当前标签页的后端标签。

### 7.4 后端编辑对话框（`BackendEditorDialog`）

`Adw.Dialog`，字段：

- 名称（`Adw.EntryRow`，必填）
- 命令模板（`Adw.EntryRow`，必填），下方说明文字：“使用 {path} 表示壁纸路径（必填）；可选 {output} 表示显示器，例如 swaybg -o {output} -i {path}”
- 类型（`Adw.ComboRow` 或 `Adw.SwitchRow`：“执行一次” / “常驻进程”）
- 校验错误在对话框内就地显示（名称空、命令空、解析失败、缺少 `{path}`）
- 保存按钮在校验通过前不可用；保存后立即写配置

### 7.5 应用流程反馈

- 应用成功：toast “已应用：<后端名>”
- 各类错误统一用 `Adw.Toast` 显示，窗口保持打开

## 8. 错误处理汇总

| 场景 | 处理 |
| --- | --- |
| 配置文件损坏 | 日志 + toast，使用默认配置；下次保存覆盖 |
| state.json 损坏 | 忽略内容，视为空列表并覆盖 |
| 目录不存在/无权限 | 跳过该目录扫描，设置里对应分类的该行显示警告 |
| 缩略图生成失败 | 占位图标，不写缓存 |
| 缺少 `ffmpeg` | 视频条目显示占位图标与说明 |
| 模板校验失败 | 编辑对话框内错误提示，禁止保存 |
| 后端程序找不到/无法启动 | toast 显示错误信息 |
| 执行一次后端非零退出 | toast 显示退出码与 stderr 首行 |
| 常驻进程意外退出 | toast 提示，移除状态 |
| 旧常驻进程无法终止 | 忽略（不存在）或继续后续步骤；不误杀 cmdline 不匹配的进程 |
| 指定显示器但模板无 `{output}` | 不执行，toast 提示 |
| 无可用显示器 | 不执行，toast 提示 |
| 对应类型未绑定后端（或绑定后端不存在） | 不执行，toast 提示“请先在设置中为静态壁纸选择后端”或“请先在设置中为视频壁纸选择后端” |

## 9. 测试

### 9.1 单元测试（`meson test`，GLib.Test）

- `CommandTemplate`
  - 带引号的模板解析
  - 缺少 `{path}` 校验失败；引号不配对解析失败
  - `{path}` 替换为含空格、引号、`$`、中文的路径时保持字面值
  - `{output}` 替换与 `has_output` 判断
- `ConfigStore`
  - 首次启动的默认值与预置后端；两组目录默认为空；静态与视频默认都绑定 `wallpaper daemon`
  - JSON 往返一致（含 `static_directories` 与 `video_directories` 各自独立）
  - 损坏 JSON 回退默认配置
  - 原子保存生成目标文件
  - 按类型绑定/解绑：绑定不存在的后端不生效、同一后端可绑定两类、未知 kind 可存取、添加后端不自动绑定、序列化不含 `active_backend`
  - 绑定 JSON 往返：两类不同后端、一类绑定一类未绑定、两类都未绑定（输出 `{}` 对象）
  - 删除被绑定后端后，只清除引用它的类型绑定，其余绑定保留且不回退到第一个后端
  - 旧配置 `active_backend` 迁移：有效 ID 使两类都绑定；`null`/空字符串/不存在的后端使两类都未绑定；同时存在 `backend_bindings` 时以它为准
  - 非法 `backend_bindings`（非对象、非字符串/`null` 值）导致解析失败；指向不存在后端的 ID 归一化为未绑定
- `LibraryScanner`
  - 静态目录只收图片、视频目录只收视频（交叉放入的文件被忽略）
  - 扩展名大小写不敏感；隐藏文件/目录跳过；未知扩展名跳过；递归扫描；realpath 去重
- `ThumbnailCache`
  - 缓存键随路径/mtime/size/尺寸变化
- 状态与进程校验辅助函数
  - state 序列化往返；cmdline 比较（一致/不一致/空）

### 9.2 手动验证（niri 下）

- 静态壁纸目录添加 `~/Pictures/wallpapers`（含 jpg/png），视频壁纸目录添加 `~/Pictures/wallpapers/video`（含 webm）：两个标签页分别显示对应缩略图，视频有画面和角标，静态页不出现视频、视频页不出现图片；第二次打开直接命中缓存
- 只用一块屏、全部显示器分别应用 `wallpaper set`（执行一次）与 `swaybg`（常驻）
- 在“类型绑定”分别为静态、视频选择不同后端，切换标签页时顶栏后端标签对应变化，点击两类壁纸分别调用各自绑定的后端
- 将某类型设为“未绑定”后点击该类型壁纸，出现含该类型的 toast 且不执行任何命令
- 旧配置 `active_backend` 能迁移为两类绑定；删除被绑定后端后下拉框回到“未绑定”
- 常驻后端切换到其他后端后旧进程被结束（`pgrep` 验证）
- 关闭并重开选择器，再应用时旧的常驻进程按 state.json 被接管并结束，不出现重复进程
- 非法命令、缺失程序、无 `{output}` 模板选单屏、删除全部后端等场景的 toast 与提示正确
- 关闭主窗口后常驻后端壁纸仍显示

## 10. 构建与运行

```bash
cd ~/Project/Vala/wallpaper-picker
nix-shell
meson setup build
ninja -C build
meson test -C build
./build/wallpaper-picker
```

当前开发优先使用 `shell.nix`（`nix-shell`），避免 `nix develop` 的网络问题；`flake.nix` 仍保留用于打包。`shell.nix` 的 `shellHook` 会把 `GSETTINGS_SCHEMAS_PATH` 加入 `XDG_DATA_DIRS`，供 GTK 文件选择对话框使用。若外层环境注入了不兼容的 `LD_LIBRARY_PATH`，进入 shell 后先 `unset LD_LIBRARY_PATH`。

## 11. 验收标准

- 静态壁纸目录、视频壁纸目录可分别添加/删除，主界面两个标签页分别以缩略图墙展示对应类型的壁纸
- 能配置、编辑、删除多个后端；静态壁纸和视频壁纸各自绑定一个后端（允许未绑定、允许共用同一后端），模板校验正确执行
- 应用时按壁纸类型取对应绑定后端；未绑定类型给出带类型的 toast 且不执行；删除后端清除相关绑定；旧配置 `active_backend` 自动迁移为两类绑定
- 支持“执行一次”和“常驻进程”两种后端；切壁纸或切后端时旧常驻进程被正确替换
- 主窗口可选择“全部显示器”或单个输出，按 4.2 规则生效
- 关闭再打开后仍能沿用 state.json 正确管理旧常驻进程
- 失败场景均有 toast 提示且应用不崩溃
- 单元测试全部通过

## 12. 后续扩展方向（本次不实现）

当前只内置“静态壁纸”“视频壁纸”两个分类。后续要支持自定义分类，以及通过脚本获取缩略图和返回后端实际需要的输入，典型场景是 Wallpaper Engine：一个分类目录下全是壁纸作品目录，每个作品目录里有 JSON（如 `project.json`）记录预览图和实际资源地址。

### 12.1 自定义分类

- 配置中增加分类列表：内置的 `static`、`video` 是默认分类，用户可添加自定义分类，每个分类包含：名称、目录列表、元数据脚本路径（及可选参数）
- 主界面标签页由分类列表生成（而不是固定两个），每个分类一个缩略图墙和空态；设置的目录管理按分类展示
- 内置分类保持简单规则（按扩展名扫描，条目输入即文件路径）

### 12.2 脚本接口（方向）

- 对自定义分类目录下的每个条目（例如每个子目录）调用元数据脚本，脚本向 stdout 输出一个 JSON 对象：
  - `title`：显示名
  - `thumbnail`：预览图路径（或由脚本直接生成缩略图文件后返回其路径）
  - `input`：交给后端的实际值，可以是文件路径、URL、作品 ID 或脚本解析出的任意字符串
- 脚本非零退出、超时或输出不合法：跳过该条目并在界面上给出警告，不影响其他条目
- 缩略图沿用统一缓存目录与 16:9 裁剪显示；缓存键需包含条目输入、脚本路径与脚本 mtime，脚本更新后重新生成
- 后端命令模板新增 `{input}` 占位符作为统一的“实际后端输入”：内置分类中 `{input}` 与 `{path}` 相同（文件路径）；自定义分类中替换为脚本返回的 `input`，仍按字面值作为单个 argv 参数传入，不经过 shell
- Wallpaper Engine 示例：分类目录下每个作品子目录含 `project.json`（含 title、preview、file 等字段）；脚本读取它并输出 `thumbnail` = preview 路径、`input` = 解析后的实际资源路径/场景；后端模板如 `linux-wallpaperengine {input}`

### 12.3 为后续预留的边界（本次不增加 UI）

- `WallpaperItem` 内部带 `kind`（分类）与 `input` 字段；内置分类的 `input` 即文件路径
- 扫描结果按分类组织，主界面按分类数据生成标签页，避免把“静态/视频”硬编码散落在 UI 各处
- 命令模板解析用占位符表实现，后续加入 `{input}` 不需要改动解析流程
- 不预先实现脚本执行、自定义分类配置项与相关设置界面
