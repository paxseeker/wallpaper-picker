# Wallpaper Picker（壁纸选择器）

面向 NixOS + niri（Wayland）的本地壁纸选择器，使用 Vala + GTK4 + libadwaita 编写。它把本地静态壁纸和视频壁纸分别展示在两个标签页的缩略图墙里，点击缩略图即可通过自定义后端命令模板应用壁纸，支持按显示器选择，并在窗口内用 toast 反馈结果。

## 功能

- 静态壁纸、视频壁纸两个标签页；递归扫描目录，忽略隐藏文件、目录和未知扩展名，按 realpath 去重。
- 缩略图统一 256×144 裁剪缓存；视频通过 `ffmpeg` 抽帧（优先第 1 秒，失败回退第 0 秒），缩略图右下角显示 `▶` 角标。
- 设置中可将外观主题切换为跟随系统、浅色或深色（立即生效并保存），可添加/删除静态、视频壁纸目录，可添加、编辑、删除多个后端，并通过“类型绑定”分别为静态壁纸、视频壁纸选择后端（允许未绑定，同一后端可同时绑定两类）。首次启动不预置任何后端，需自行添加并绑定。
- 主界面顶栏按当前标签页显示对应类型绑定的后端；点击缩略图时按壁纸类型使用对应后端，未绑定时用 toast 提示具体类型。
- 显示器下拉框可选“全部显示器”或单个输出（通过 GDK 枚举 niri 输出）。
- 后端不再区分运行方式：命令启动后观察约 0.5 秒，期间退出则按退出码判断成功或失败；仍在运行则视为常驻壁纸命令并提示成功。命令模板支持必需占位符 `{path}` 和可选占位符 `{output}`。
- 后端可选配置清理命令模板、守护命令和停止命令：切换壁纸时对当前显示器执行其他后端的清理命令；配置守护命令时应用前检查该进程是否存在、不存在则先启动；设置页可执行用户配置的停止命令。
- 应用壁纸后主窗口保持打开；当前已应用的缩略图带高亮，成功/失败通过 toast 提示。
- 程序不跟踪任何后端进程，也不保存进程状态文件；壁纸、后台守护进程的启动和关闭完全由用户配置的命令决定。

## 运行环境

- NixOS + niri（Wayland）
- GTK4、libadwaita、json-glib、libgee（`gee-0.8`）、GdkPixbuf
- `ffmpeg`（视频缩略图，需在 `PATH` 中）

Nix 开发环境 / 打包已包含上述依赖。

## 构建与运行

### 使用 Nix 构建

```bash
nix build .#
./result/bin/wallpaper-picker
```

构建产物为 `result/bin/wallpaper-picker`，启动脚本会把 `ffmpeg` 加入 `PATH`，可直接运行。构建同时会安装桌面入口和图标：

- `share/applications/com.paxseeker.WallpaperPicker.desktop`
- `share/icons/hicolor/scalable/apps/com.paxseeker.WallpaperPicker.svg`
- `share/icons/hicolor/256x256/apps/com.paxseeker.WallpaperPicker.png`

安装到用户环境后，应用启动器中会出现“壁纸选择器”：

```bash
nix profile install .#
```

### 开发

```bash
nix develop
meson setup build      # 首次或 build/ 不存在时执行
ninja -C build
meson test -C build --print-errorlogs
./build/wallpaper-picker
```

也可以使用 `nix-shell`（`shell.nix`）进入等价的开发环境：

```bash
nix-shell
meson setup build
ninja -C build
meson test -C build --print-errorlogs
./build/wallpaper-picker
```

说明：

- 仓库的 `flake.nix` devShell 和 `shell.nix` 都会把 GTK 所需的 GSettings schema 加入 `XDG_DATA_DIRS`，确保 `Gtk.FileDialog` 文件选择器正常工作。
- 如果外层环境注入了不兼容的 `LD_LIBRARY_PATH` 导致 `ffmpeg` 报 GLIBC 版本错误，可先执行 `unset LD_LIBRARY_PATH`。

## 使用

> 首次启动不预置任何后端：后端列表为空，静态和视频均未绑定。请先在设置中添加后端，再到“类型绑定”里为需要的类型选择后端。

1. 启动后主界面有两个标签页：**静态壁纸**和**视频壁纸**。未配置目录或目录为空时会显示空态与“打开设置”按钮。
2. 点击右上角设置按钮打开设置页：
   - **外观**：在“主题”下拉框选择“跟随系统 / 浅色 / 深色”，选择后立即生效并保存配置。
   - **静态壁纸目录 / 视频壁纸目录**：点击“添加静态壁纸目录”或“添加视频壁纸目录”，在文件选择器中选择目录；点击目录右侧删除按钮可移除。修改会立即保存并触发重新扫描。
   - **类型绑定**：在“静态壁纸后端”和“视频壁纸后端”下拉框中分别选择后端，或选择“未绑定”；选择立即保存。添加后端不会自动绑定；编辑后端名称后绑定关系仍保持；删除被绑定的后端后，对应类型自动变为“未绑定”。
   - **后端**：点击“添加后端”填写名称、命令模板，以及可选的清理命令模板、守护命令、停止命令；每行右侧可编辑、删除，配置了停止命令的后端还会显示停止按钮。
3. 在主界面右上角的显示器下拉框选择“全部显示器”或某个输出；选择会立即写入配置。
4. 顶栏的后端标签随当前标签页显示“静态后端：…”或“视频后端：…”（未绑定时显示“未绑定”）。点击任意缩略图应用壁纸时使用该壁纸类型绑定的后端：应用期间顶栏显示进度指示，成功后对应卡片标记为当前壁纸并显示 toast；失败时显示错误 toast（包含 stderr 首行等信息），应用不会退出；该类型未绑定时提示“请先在设置中为静态/视频壁纸选择后端”，不执行命令。
5. 关闭主窗口不会结束任何后端进程；程序不跟踪进程，后台服务和壁纸进程的存活完全由用户命令管理。
6. 设置页后端行右侧的停止按钮（仅当该后端配置了停止命令时显示）只执行该停止命令，不扫描或终止其他进程；结果通过设置页 toast 反馈。停止请求会取消正在进行的应用、清理和守护启动等待。

## 数据文件

| 用途 | 路径 |
| --- | --- |
| 配置 | `~/.config/wallpaper-picker/config.json` |
| 缩略图缓存 | `~/.cache/wallpaper-picker/thumbs/` |

旧版本生成的 `~/.cache/wallpaper-picker/state.json` 已不再读写，可以手动删除。

配置 JSON 主要字段（示例为手动添加后端并绑定后的状态；首次启动为空配置）：

```json
{
  "static_directories": ["/home/you/Pictures/wallpapers"],
  "video_directories": ["/home/you/Pictures/wallpapers/video"],
  "selected_output": "all",
  "theme": "system",
  "backend_bindings": {
    "static": "wallpaper-daemon",
    "video": "wallpaper-daemon"
  },
  "backends": [
    {
      "id": "wallpaper-daemon",
      "name": "wallpaper daemon",
      "command": "wallpaper set {path} {output}",
      "mode": "oneshot",
      "clear_command": "wallpaper clear {output}",
      "daemon_command": "wallpaper daemon --background",
      "stop_command": "pkill -x wallpaper"
    }
  ]
}
```

`theme` 取值为 `system`（默认，跟随系统）、`light` 或 `dark`，旧配置缺少该字段时按 `system` 处理，非法值按配置损坏处理；`mode` 是旧版遗留字段，仍会兼容读取和写回（`oneshot` / `persistent`），但程序行为已不再区分它；`clear_command`、`daemon_command`、`stop_command` 为可选字符串，缺失时按空字符串处理（空表示不执行）；`selected_output` 为 `all` 或具体输出名（如 `eDP-1`）。`backend_bindings` 把壁纸类型（`static` / `video`）映射到后端 `id`：缺少某个 key 或值为 `null`/空字符串表示该类型未绑定（未绑定项不会写出），可以为两类指定同一个后端；指向不存在后端的 ID 读取时按未绑定处理，`backend_bindings` 不是对象或值类型非法时按配置损坏处理。旧配置中的 `active_backend` 会自动迁移：有效后端 ID 同时绑定静态和视频，`null`/空/不存在的后端使两类都未绑定；同时存在两种字段时以 `backend_bindings` 为准，保存后不再写 `active_backend`。首次启动不预置任何后端：后端列表为空、两组目录为空、静态和视频均未绑定；配置文件损坏时也回退到该默认配置。

## 后端命令行为（自动判断）

设置中不再提供运行方式选项，程序根据命令的实际表现自动判断（默认观察约 500ms）：

| 观察结果 | 处理 | 示例 |
| --- | --- | --- |
| 观察期内退出，退出码 0 | 应用成功，继续后续显示器调用 | `wallpaper set {path} {output}`、`swww img {path}` |
| 观察期内退出，退出码非 0 | 应用失败，toast 显示退出状态和 stderr 首行 | 命令报错或参数错误 |
| 观察期结束仍在运行 | 视为常驻壁纸命令并提示成功，之后不跟踪、不监测 | `swaybg -o {output} -i {path}`、`mpvpaper {output} {path}` |

- 旧配置中的 `mode` 字段仍兼容读写，但被忽略；UI 和运行逻辑不再区分 `oneshot` / `persistent`。
- 如果一次性命令执行超过观察窗口，会被当作常驻命令提前提示成功，之后失败不再提示；这是后端命令本身的行为，程序不做额外猜测。
- 多个显示器调用按顺序逐个启动和观察；已判定为常驻的调用不会被终止，后续调用继续执行。
- 常驻命令在观察期结束后退出也不会再提示失败；需要关闭时请配置清理命令或停止命令，或由命令自身处理。
- 运行期间点击停止按钮会取消正在观察中的应用、清理和守护启动等待；已经判定为常驻的壁纸进程不会被程序主动终止。

## 后端生命周期命令（清理 / 守护 / 停止）

三个字段均为可选命令，留空即不执行；全部和主命令一样先用 `GLib.Shell.parse_argv` 解析为 argv 执行，绝不隐式经过 shell（需要管道/重定向时请写 `sh -c '...'`）。

- **清理命令模板**（`clear_command`）：应用目标后端前，对除目标后端外的所有其他已配置后端（按 ID 去重）逐一生效，只支持可选占位符 `{output}`，不支持 `{path}`。模板含 `{output}` 时按显示器展开：单选某个输出执行一次，“全部显示器”对每个输出各执行一次；不含 `{output}` 只执行一次。清理失败或超时（默认 3 秒）只 toast 警告，不阻塞目标壁纸应用。
- **守护命令**（`daemon_command`）：不支持占位符。
  - 留空：不检查任何进程，也不启动守护进程；假定应用命令会自行启动所需的后台服务。
  - 填写：每次应用前扫描同用户 `/proc/*/cmdline` 检查该进程是否正在运行。匹配规则为配置的 argv 与进程 argv 从前往后一致，允许进程带额外尾部参数（例如配置 `wallpaper daemon` 可匹配 `wallpaper daemon --background`）；`argv[0]` 为裸命令名时按 basename 比较，绝对路径优先按规范化路径比较。已运行则跳过启动；不存在则在后台启动该命令（标准输出/错误丢弃，最多等待约 500ms 观察是否立即退出），非 0 退出只 toast 警告并继续应用。程序不记录、不跟踪守护进程，也不会自动终止它。
- **停止命令**（`stop_command`）：不支持占位符。只有配置了停止命令的后端行才显示停止按钮；点击后只执行该停止命令（默认 5 秒超时），不扫描或终止其他进程。非 0 退出或超时通过设置页 toast 提示；停止请求会取消正在进行的应用、清理和守护启动等待，并丢弃排队中的应用。

应用顺序：解析目标命令 → 若配置守护命令则检查并按需启动 → 对当前显示器执行其他后端的清理模板 → 启动目标应用命令；清理和守护阶段的警告在应用结果后 toast 提示。程序不跟踪进程，也不读写 `state.json`。

示例（按本机 CLI 的实际行为调整：若某个 CLI 的客户端命令本身能自动拉起后台服务，可将守护命令留空）：

| 后端 | 清理命令模板 | 守护命令 | 停止命令 |
| --- | --- | --- | --- |
| `wallpaper` | `wallpaper clear {output}` | `wallpaper daemon --background` | `pkill -x wallpaper` |
| `zpaper` | `zpaper -i "" -o {output}` | `zpaper` | `sh -c 'kill "$(cat "$XDG_RUNTIME_DIR/zpaper.pid")"'` |

## 后端命令模板

- 模板先用 `GLib.Shell.parse_argv` 解析为 argv，再对每个参数中的占位符做字面替换，绝不经过 shell 执行。
- `{path}` 必填：替换为壁纸文件的真实路径。
- `{output}` 可选：替换为选中的输出名（`all` 时按实际输出逐个调用）。
- 路径或参数中包含空格、引号、`$`、中文甚至字面 `{output}` 时都保持字面值，不会被再次解析或展开。

显示器选择规则：

| 显示器选择 | 模板包含 `{output}` | 行为 |
| --- | --- | --- |
| 全部显示器 | 是 | 每个输出各执行一次 |
| 全部显示器 | 否 | 只执行一次（不传 `{output}`） |
| 单个输出 | 是 | 针对该输出执行一次 |
| 单个输出 | 否 | 不执行，toast 提示模板缺少 `{output}` |
| 无可用输出 | 任意 | 不执行，toast 提示 |

首次启动不预置任何后端：请在设置中点击“添加后端”手动填写名称、命令模板，再到“类型绑定”里为静态/视频选择对应后端（例如静态可用 `swaybg -o {output} -i {path}`，视频可用 `mpvpaper {output} {path}` 等，具体以本机安装的后端为准）。

后端绑定规则：

- 静态壁纸和视频壁纸各自明确绑定一个后端；同一后端可同时绑定两类，也允许某一类或两类都未绑定。
- 应用壁纸时按壁纸类型取绑定后端；对应类型未绑定时只显示“请先在设置中为静态壁纸选择后端”或“请先在设置中为视频壁纸选择后端”的 toast，不执行任何命令，不会回退到另一类的后端。
- 添加后端不会自动绑定；编辑后端按 ID 保持绑定；删除后端会清除所有引用它的类型绑定（变为未绑定）。
- 切换到任意壁纸前，程序只执行其他后端的清理命令，不主动查找或终止旧进程；要清理旧后端的画面，请为相应后端配置清理命令。

进程与后台服务行为：

- 程序不记录 PID、不跟踪任何后端进程，也不读取或写入 `state.json`；清理、守护、停止命令完全由用户配置决定。
- 应用命令启动后观察约 500ms：期间退出按退出码判断，仍在运行则视为常驻成功；守护命令仅在配置后用于应用前检查并按需启动。
- 关闭应用不结束任何壁纸进程、后台服务或守护进程。
- 若某个 CLI 的客户端命令在缺少后台服务时会留在前台成为服务（例如无 daemon 时直接运行 `zpaper -i ...`），请为它配置守护命令（如 `zpaper`），让程序先确保服务运行；`wallpaper set` 这类不会自动启动后台服务的命令，其守护命令可写 `wallpaper daemon --background`。

## 限制与后续方向

- 当前只内置“静态壁纸”和“视频壁纸”两个分类；自定义分类、脚本化元数据/缩略图/后端输入（如 Wallpaper Engine）只预留了代码边界，未实现，详见 `docs/superpowers/specs/2026-12-29-wallpaper-picker-design.md` §12。
- 不做在线壁纸下载、幻灯片轮播、收藏/搜索/筛选、图片编辑、系统托盘、layer-shell 嵌入或合成器专用 IPC。
- 不修改壁纸文件本身；应用结果完全由用户配置的后端命令决定。

