# Wallpaper Picker（壁纸选择器）

面向 NixOS + niri（Wayland）的本地壁纸选择器，使用 Vala + GTK4 + libadwaita 编写。它把本地静态壁纸和视频壁纸分别展示在两个标签页的缩略图墙里，点击缩略图即可通过自定义后端命令模板应用壁纸，支持按显示器选择，并在窗口内用 toast 反馈结果。

## 功能

- 静态壁纸、视频壁纸两个标签页；递归扫描目录，忽略隐藏文件、目录和未知扩展名，按 realpath 去重。
- 缩略图统一 256×144 裁剪缓存；视频通过 `ffmpeg` 抽帧（优先第 1 秒，失败回退第 0 秒），缩略图右下角显示 `▶` 角标。
- 设置中可添加/删除静态、视频壁纸目录，可添加、编辑、删除多个后端，并通过“类型绑定”分别为静态壁纸、视频壁纸选择后端（允许未绑定，同一后端可同时绑定两类）。
- 主界面顶栏按当前标签页显示对应类型绑定的后端；点击缩略图时按壁纸类型使用对应后端，未绑定时用 toast 提示具体类型。
- 显示器下拉框可选“全部显示器”或单个输出（通过 GDK 枚举 niri 输出）。
- 后端支持“执行一次”（oneshot）和“常驻进程”（persistent），命令模板支持必需占位符 `{path}` 和可选占位符 `{output}`。
- 应用壁纸后主窗口保持打开；当前已应用的缩略图带高亮，成功/失败通过 toast 提示。
- 常驻进程由 `state.json` 跟踪；每次应用前先按 `/proc/<pid>/cmdline` 校验并结束旧常驻进程（SIGTERM，等待最多 2 秒后 SIGKILL），退出应用时不结束常驻进程。

## 运行环境

- NixOS + niri（Wayland）
- GTK4、libadwaita、json-glib、libgee（`gee-0.8`）、GdkPixbuf
- `ffmpeg`（视频缩略图，需在 `PATH` 中）

Nix 开发环境 / 打包已包含上述依赖。

## 开发与构建

进入开发 shell（当前优先使用 `shell.nix`，避免 `nix develop` 的网络问题）：

```bash
cd ~/Project/Vala/wallpaper-picker
nix-shell
meson setup build      # 首次或 build/ 不存在时执行
ninja -C build
meson test -C build --print-errorlogs
./build/wallpaper-picker
```

说明：

- `shell.nix` 会把 `GSETTINGS_SCHEMAS_PATH` 加入 `XDG_DATA_DIRS`，确保 GTK 文件选择对话框需要的 GSettings schema 可用；否则点击“添加壁纸目录”时 `Gtk.FileDialog` 会因缺少 schema 而中止。
- 如果外层环境注入了不兼容的 `LD_LIBRARY_PATH` 导致 `ffmpeg` 报 GLIBC 版本错误，进入 shell 后可先执行 `unset LD_LIBRARY_PATH`。
- 网络可用时也可使用仓库内 `flake.nix`：`nix develop` 提供等价的开发 shell；`nix build .#` 生成 `result/bin/wallpaper-picker`（包装脚本会把 `ffmpeg` 加入 `PATH`）。

## 使用

1. 启动后主界面有两个标签页：**静态壁纸**和**视频壁纸**。未配置目录或目录为空时会显示空态与“打开设置”按钮。
2. 点击右上角设置按钮打开设置页：
   - **静态壁纸目录 / 视频壁纸目录**：点击“添加静态壁纸目录”或“添加视频壁纸目录”，在文件选择器中选择目录；点击目录右侧删除按钮可移除。修改会立即保存并触发重新扫描。
   - **类型绑定**：在“静态壁纸后端”和“视频壁纸后端”下拉框中分别选择后端，或选择“未绑定”；选择立即保存。添加后端不会自动绑定；编辑后端名称后绑定关系仍保持；删除被绑定的后端后，对应类型自动变为“未绑定”。
   - **后端**：点击“添加后端”填写名称、命令模板、类型（执行一次/常驻进程）；每行右侧可编辑或删除。
3. 在主界面右上角的显示器下拉框选择“全部显示器”或某个输出；选择会立即写入配置。
4. 顶栏的后端标签随当前标签页显示“静态后端：…”或“视频后端：…”（未绑定时显示“未绑定”）。点击任意缩略图应用壁纸时使用该壁纸类型绑定的后端：应用期间顶栏显示进度指示，成功后对应卡片标记为当前壁纸并显示 toast；失败时显示错误 toast（包含 stderr 首行等信息），应用不会退出；该类型未绑定时提示“请先在设置中为静态/视频壁纸选择后端”，不执行命令。
5. 关闭主窗口不会结束常驻壁纸进程；下次打开后再应用壁纸时，会根据 `state.json` 接管并替换旧进程。

## 数据文件

| 用途 | 路径 |
| --- | --- |
| 配置 | `~/.config/wallpaper-picker/config.json` |
| 常驻进程状态 | `~/.cache/wallpaper-picker/state.json` |
| 缩略图缓存 | `~/.cache/wallpaper-picker/thumbs/` |

配置 JSON 主要字段（示例为手动添加后端并绑定后的状态；首次启动为空配置）：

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

`mode` 取值为 `oneshot` 或 `persistent`；`selected_output` 为 `all` 或具体输出名（如 `eDP-1`）。`backend_bindings` 把壁纸类型（`static` / `video`）映射到后端 `id`：缺少某个 key 或值为 `null`/空字符串表示该类型未绑定（未绑定项不会写出），可以为两类指定同一个后端；指向不存在后端的 ID 读取时按未绑定处理，`backend_bindings` 不是对象或值类型非法时按配置损坏处理。旧配置中的 `active_backend` 会自动迁移：有效后端 ID 同时绑定静态和视频，`null`/空/不存在的后端使两类都未绑定；同时存在两种字段时以 `backend_bindings` 为准，保存后不再写 `active_backend`。首次启动不预置任何后端：后端列表为空、两组目录为空、静态和视频均未绑定；配置文件损坏时也回退到该默认配置。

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

首次启动不预置任何后端：后端列表为空，静态和视频均未绑定。请在设置中点击“添加后端”手动填写名称、命令模板和类型，再到“类型绑定”里为静态/视频选择对应后端（例如静态可用 `swaybg -o {output} -i {path}`，视频可用 `mpvpaper -o {output} {path}` 等，具体以本机安装的后端为准）。

后端绑定规则：

- 静态壁纸和视频壁纸各自明确绑定一个后端；同一后端可同时绑定两类，也允许某一类或两类都未绑定。
- 应用壁纸时按壁纸类型取绑定后端；对应类型未绑定时只显示“请先在设置中为静态壁纸选择后端”或“请先在设置中为视频壁纸选择后端”的 toast，不执行任何命令，不会回退到另一类的后端。
- 添加后端不会自动绑定；编辑后端按 ID 保持绑定；删除后端会清除所有引用它的类型绑定（变为未绑定）。
- 每次应用前仍会清理所有已跟踪的旧常驻进程，因此静态、视频后端之间互相切换也不会残留旧进程。

常驻进程行为：

- 每次应用壁纸前，读取 `state.json` 中记录的常驻进程，逐个校验 `/proc/<pid>/cmdline` 与记录的 argv 一致后才发送 SIGTERM，等待最多 2 秒仍未退出则 SIGKILL；不会误杀 cmdline 不匹配的无关进程。
- 新常驻进程启动后写入 `state.json`；常驻进程意外退出时移除状态并 toast 提示。
- 关闭应用不结束常驻进程，也不清理 `state.json`。

## 限制与后续方向

- 当前只内置“静态壁纸”和“视频壁纸”两个分类；自定义分类、脚本化元数据/缩略图/后端输入（如 Wallpaper Engine）只预留了代码边界，未实现，详见 `docs/superpowers/specs/2026-12-29-wallpaper-picker-design.md` §12。
- 不做在线壁纸下载、幻灯片轮播、收藏/搜索/筛选、图片编辑、系统托盘、layer-shell 嵌入或合成器专用 IPC。
- 不修改壁纸文件本身；应用结果完全由用户配置的后端命令决定。

## 手动验收清单

- [ ] 静态目录添加 `~/Pictures/wallpapers`，视频目录添加 `~/Pictures/wallpapers/video`：两个标签页分别显示对应缩略图，视频有画面和 `▶` 角标；静态页不出现视频，视频页不出现图片；第二次打开直接命中缓存。
- [ ] 安装/启动后点击“添加壁纸目录”能正常打开文件选择器，不崩溃。
- [ ] 没有配置文件（或配置损坏回退）首次启动时，后端列表为空，“类型绑定”两行只有“未绑定”；点击任意壁纸提示先选择后端且不执行命令。
- [ ] 设置页“类型绑定”中切换静态/视频后端下拉框，`config.json` 的 `backend_bindings` 分别更新且互不影响；选择“未绑定”后对应 key 不再写出；编辑后端名称后绑定保持；删除被绑定后端后对应下拉框回到“未绑定”，删除同时绑定两类的后端后两类都变为未绑定。
- [ ] 切换“静态壁纸”和“视频壁纸”标签页时，顶栏分别显示“静态后端：…”和“视频后端：…”；在一类未绑定时显示“未绑定”。
- [ ] 为静态、视频绑定不同后端，分别点击两类缩略图，确认只调用各自绑定的后端（可用临时 stub 脚本记录参数）。
- [ ] 把某类型设为“未绑定”后点击该类型壁纸，toast 提示“请先在设置中为静态/视频壁纸选择后端”，且不执行任何后端命令。
- [ ] 用只含旧字段 `active_backend` 的配置启动，确认静态和视频都绑定到该后端且保存后改写为 `backend_bindings`；`active_backend` 为 `null` 或指向不存在的后端时两类均未绑定。
- [ ] 手动添加 `wallpaper set {path} {output}`（执行一次）和 `swaybg -o {output} -i {path}`（常驻）后端并绑定后，单屏输出与“全部显示器”分别应用结果正确。
- [ ] 常驻后端应用后切换到其他后端并再次应用，旧常驻进程被结束（`pgrep` 验证）。
- [ ] 关闭并重开选择器，再应用时旧的常驻进程按 `state.json` 被接管并结束，不出现重复进程。
- [ ] 非法命令、缺失程序、单显示器但模板无 `{output}`、无可用显示器、对应类型未绑定后端等场景均有 toast 提示且应用不崩溃。
- [ ] 关闭主窗口后常驻后端壁纸仍显示。
- [ ] `meson test -C build --print-errorlogs` 全部通过，`ninja -C build` 成功。
