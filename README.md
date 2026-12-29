# Wallpaper Picker（壁纸选择器）

面向 NixOS + niri（Wayland）的本地壁纸选择器，使用 Vala + GTK4 + libadwaita 编写。它把本地静态壁纸和视频壁纸分别展示在两个标签页的缩略图墙里，点击缩略图即可通过自定义后端命令模板应用壁纸，支持按显示器选择，并在窗口内用 toast 反馈结果。

## 功能

- 静态壁纸、视频壁纸两个标签页；递归扫描目录，忽略隐藏文件、目录和未知扩展名，按 realpath 去重。
- 缩略图统一 256×144 裁剪缓存；视频通过 `ffmpeg` 抽帧（优先第 1 秒，失败回退第 0 秒），缩略图右下角显示 `▶` 角标。
- 设置中可添加/删除静态、视频壁纸目录，可添加、编辑、删除并切换多个后端。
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
   - **后端**：点击“添加后端”填写名称、命令模板、类型（执行一次/常驻进程）；每行左侧勾选表示当前后端，右侧可编辑或删除。
3. 在主界面右上角的显示器下拉框选择“全部显示器”或某个输出；选择会立即写入配置。
4. 点击任意缩略图应用壁纸：应用期间顶栏显示进度指示，成功后对应卡片标记为当前壁纸并显示 toast；失败时显示错误 toast（包含 stderr 首行等信息），应用不会退出。
5. 关闭主窗口不会结束常驻壁纸进程；下次打开后再应用壁纸时，会根据 `state.json` 接管并替换旧进程。

## 数据文件

| 用途 | 路径 |
| --- | --- |
| 配置 | `~/.config/wallpaper-picker/config.json` |
| 常驻进程状态 | `~/.cache/wallpaper-picker/state.json` |
| 缩略图缓存 | `~/.cache/wallpaper-picker/thumbs/` |

配置 JSON 主要字段：

```json
{
  "static_directories": ["/home/you/Pictures/wallpapers"],
  "video_directories": ["/home/you/Pictures/wallpapers/video"],
  "selected_output": "all",
  "active_backend": "wallpaper-daemon",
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

`mode` 取值为 `oneshot` 或 `persistent`；`selected_output` 为 `all` 或具体输出名（如 `eDP-1`）。配置文件损坏时回退默认配置（含首次启动预置后端，两组目录为空）。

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

首次启动预置后端：

| 名称 | 命令模板 | 类型 |
| --- | --- | --- |
| `swaybg` | `swaybg -o {output} -i {path}` | `persistent` |
| `wallpaper daemon` | `wallpaper set {path} {output}` | `oneshot`（默认当前后端） |
| `zpaper` | `zpaper -o {output} -i {path}` | `persistent` |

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
- [ ] 单屏输出与“全部显示器”分别应用 `wallpaper set`（执行一次）和 `swaybg`（常驻）结果正确。
- [ ] 常驻后端应用后切换到其他后端并再次应用，旧常驻进程被结束（`pgrep` 验证）。
- [ ] 关闭并重开选择器，再应用时旧的常驻进程按 `state.json` 被接管并结束，不出现重复进程。
- [ ] 非法命令、缺失程序、单显示器但模板无 `{output}`、无可用显示器、未选择后端等场景均有 toast 提示且应用不崩溃。
- [ ] 关闭主窗口后常驻后端壁纸仍显示。
- [ ] `meson test -C build --print-errorlogs` 全部通过，`ninja -C build` 成功。
