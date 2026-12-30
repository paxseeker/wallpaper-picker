# 后端清理、守护与停止命令 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为后端增加可选清理模板、守护命令和停止命令，并更新运行方式文案，解决多个壁纸 daemon 同时运行和切换残留问题。

**Architecture:** 配置层为 `Backend` 增加三个字符串字段；`CommandTemplate` 增加可选命令校验；`ProcessState` 增加进程角色区分壁纸进程和 daemon；`BackendRunner` 增加清理其他后端、按需启动/扫描 daemon、手动停止后端的异步流程；UI 增加字段编辑、停止按钮和运行方式新文案。

**Tech Stack:** Vala、GTK4、libadwaita、json-glib、libgee、meson/ninja、Nix devShell。

**Spec:** `docs/superpowers/specs/2026-12-30-backend-lifecycle-commands-design.md`

## Global Constraints

- 仅本机 NixOS + niri / Wayland；不修改 niri 或其他系统配置。
- 所有命令按 `Shell.parse_argv` 解析为 argv 执行，不隐式经过 shell。
- 持久化 JSON 的 `mode` 值保持 `"oneshot"` / `"persistent"` 不变。
- 只改 UI 文案为“运行方式：执行后退出 / 保持运行”。
- 旧配置和旧 `state.json` 必须兼容。
- 测试环境命令：`nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && <cmd>'`；不要运行 `nix build`。
- 提交使用 `git -c user.name="${GIT_AUTHOR_NAME:-paxseeker}" -c user.email="${GIT_AUTHOR_EMAIL:-paxseeker@localhost}" commit -q -m "..."`。

## Review Focus

- 手改配置出现非法清理/守护/停止命令时，不崩溃且继续应用目标壁纸。
- 外部已运行的 daemon（如 niri 自启的 zpaper）应被识别，不能重复启动；PATH 名与绝对路径两种 argv[0] 都要匹配。
- 守护命令启动的进程不能被下一次应用壁纸前的清理误杀；停止另一个后端也不能误杀它。
- 清理模板在“全部显示器”下按输出逐个执行；不含 `{output}` 只执行一次。
- 停止命令失败、目标进程已消失时仍要清理跟踪状态并给出反馈，不误报崩溃。

---

### Task 1: 配置字段与命令校验

**Files:**
- Modify: `src/config/Config.vala`
- Modify: `src/config/ConfigStore.vala`
- Modify: `src/backend/CommandTemplate.vala`
- Test: `tests/test-config-store.vala`
- Test: `tests/test-command-template.vala`

**Interfaces:**
- Produces: `Backend.clear_command`, `Backend.daemon_command`, `Backend.stop_command`（`string`，默认 `""`）；`Backend.clone()` 复制三个字段。
- Produces: `CommandTemplate.validate_clear (string command, out string? error) -> bool`、`CommandTemplate.validate_no_placeholders (string command, out string? error) -> bool`。
- Produces: `ConfigStore` JSON 写出/读取 `clear_command`、`daemon_command`、`stop_command`；缺失按 `""`，类型错误返回 `null`。

- [ ] **Step 1: 写失败测试**

在 `tests/test-command-template.vala` 增加：
```vala
Test.add_func ("/command-template/optional-validation", () => {
    string? err;
    assert (CommandTemplate.validate_clear ("", out err));
    assert (CommandTemplate.validate_clear ("wallpaper clear {output}", out err));
    assert (CommandTemplate.validate_clear ("wallpaper clear --all", out err));
    assert (!CommandTemplate.validate_clear ("echo {path}", out err));
    assert (!CommandTemplate.validate_clear ("sh -c \"unterminated", out err));
    assert (CommandTemplate.validate_no_placeholders ("", out err));
    assert (CommandTemplate.validate_no_placeholders ("zpaper", out err));
    assert (CommandTemplate.validate_no_placeholders ("sh -c \"kill $(cat /tmp/pid)\"", out err));
    assert (!CommandTemplate.validate_no_placeholders ("zpaper -o {output}", out err));
    assert (!CommandTemplate.validate_no_placeholders ("zpaper {path}", out err));
    assert (!CommandTemplate.validate_no_placeholders ("sh -c \"unterminated", out err));
});
```

在 `tests/test-config-store.vala` 增加：
- `Backend.clone()` 复制新字段。
- `ConfigStore.serialize/parse` 回环保留三个字段。
- 旧 JSON backend 缺少三个字段时解析为空字符串。
- `clear_command` 为非字符串时 `ConfigStore.parse` 返回 `null`。

- [ ] **Step 2: 运行测试确认失败**

Run: `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && meson setup build --reconfigure >/dev/null && ninja -C build >/dev/null && ./build/test-wallpaper-picker'`
Expected: 编译失败或测试失败（新字段/新方法不存在）。

- [ ] **Step 3: 实现配置与校验**

`Backend` 新增字段并复制；`ConfigStore` 序列化写出、解析可选字符串（用 helper：缺失返回 true + `""`，存在则 `read_string`）。`CommandTemplate` 实现：
- `validate_clear`：空（strip 后）返回 true；否则 `parse_argv` 非空且 token 不含 `{path}`。
- `validate_no_placeholders`：空返回 true；否则 `parse_argv` 非空且不含 `{path}` / `{output}`。
- 错误消息包含不支持的占位符或引号错误。

- [ ] **Step 4: 运行测试确认通过**

Run 同上。Expected: `Ok: 1, Fail: 0`（或全部测试通过）。

- [ ] **Step 5: 提交**

```bash
git add src/config/Config.vala src/config/ConfigStore.vala src/backend/CommandTemplate.vala tests/test-config-store.vala tests/test-command-template.vala
git commit -m "feat: add backend lifecycle command fields"
```

---

### Task 2: 进程角色与运行器清理/守护流程

**Files:**
- Modify: `src/backend/ProcessState.vala`
- Modify: `src/backend/BackendRunner.vala`
- Test: `tests/test-backend-runner.vala`

**Interfaces:**
- Produces: `enum TrackedRole { WALLPAPER, DAEMON }`；`TrackedProcess.role` 默认 `WALLPAPER`；`state.json` 的 `"role"` 缺失按 `WALLPAPER`，非法角色解析失败。
- Produces: `BackendRunner.apply (string path, Backend backend, string selected_output, Gee.List<string> outputs, Gee.List<Backend>? cleanup_backends = null)`。
- Produces: `BackendRunner.warning (string message)` 信号。
- Produces: `BackendRunner.stop_backend (string backend_id, string stop_command)` 与 `BackendRunner.stop_completed (string backend_id, bool success, string message)` 信号。
- Produces: `BackendRunner.daemon_argv_matches (string[] recorded, string[] actual) -> bool`、`BackendRunner.find_existing_daemon (string[] argv) -> int`。
- Produces: `BackendRunner.plan_clear_invocations (string command, string selected_output, Gee.List<string> outputs, out string? error) -> Gee.ArrayList<Invocation>?`。

- [ ] **Step 1: 写失败测试**

在 `tests/test-backend-runner.vala` 增加：
- state roundtrip 保留 `role`，旧 state JSON 缺 role 加载为 `WALLPAPER`。
- `daemon_argv_matches`：PATH 名与绝对路径 basename 匹配、参数不一致不匹配。
- `plan_clear_invocations`：`{output}` + 具体输出 1 条；`{output}` + all 两个输出 2 条；无 `{output}` 1 条且 output 为空；非法命令返回 null。
- 清理顺序与跳过：目标后端 id 与 cleanup 列表同 id 跳过；用临时脚本把 argv 写日志文件，验证清理命令先于应用命令、按输出逐个执行、失败清理不阻塞且发 warning。
- 守护命令：用临时可执行脚本（唯一路径 + 参数）启动常驻 daemon；无外部进程时启动并写入 daemon 跟踪；下一次应用不重复启动；外部已有匹配进程时跳过启动；守护命令退出 0 不跟踪；退出非 0 继续应用且发 warning。
- 停止流程：`stop_backend` 执行自定义停止命令、清理该 backend 的 wallpaper/daemon 跟踪进程，保留其他 backend 和外部进程；停止命令失败仍清理跟踪并发出 stop_completed(false,...)。
- 应用前清理只删 `role=WALLPAPER`，保留 `role=DAEMON`。

- [ ] **Step 2: 运行测试确认失败**

Run 同上。Expected: 新测试编译失败/失败。

- [ ] **Step 3: 实现状态角色与运行器流程**

`ProcessState.vala`：新增 `TrackedRole`，`TrackedProcess.role`，序列化 `"role"`，解析兼容缺失、非法值返回 null。

`BackendRunner.vala`：
- 所有 `tracked` 清理逻辑按 `role == WALLPAPER` 过滤；保留 daemon。
- 新增 `cleanup_backends` 请求字段并复制列表；`apply` 增加末尾可选参数。
- 流程：plan 目标命令 → merge_state → 停止旧 wallpaper 进程 → 确保 daemon（检查跟踪 daemon + 扫描 `/proc`；500ms 观察启动） → 依次执行清理模板 → spawn 目标；清理/守护 warning 通过 `warning` 发出。
- `ensure_daemon` 启动的进程记录 `role = DAEMON`、`output = ""`；其退出回调只移除跟踪状态，不发 failed；非 0 退出在观察期内发 warning 并继续。
- `find_existing_daemon` 扫描 `/proc` 数字目录，跳过自身和不可读 cmdline 的进程，`daemon_argv_matches` 比较 basename/参数。
- `stop_backend` 在 `busy` 时轮询等待空闲后执行；先执行 stop_command（解析失败/非 0 记录错误），再终止该 backend 的跟踪 wallpaper+daemon（SIGTERM，2 秒后 SIGKILL），保存状态，发 `stop_completed`，最后 `finish_request()`。
- 所有清理/停止命令都使用 `Subprocess` + `communicate_utf8_async` 等待并按退出码/stderr 生成消息。

- [ ] **Step 4: 运行测试确认通过**

Run 同上。Expected: 全部通过，含原有 rapid-apply/persistent 测试。

- [ ] **Step 5: 提交**

```bash
git add src/backend/ProcessState.vala src/backend/BackendRunner.vala tests/test-backend-runner.vala
git commit -m "feat: add backend cleanup daemon and stop runner support"
```

---

### Task 3: 设置页 UI、应用窗口和 README

**Files:**
- Modify: `src/ui/BackendEditorDialog.vala`
- Modify: `src/ui/SettingsDialog.vala`
- Modify: `src/ui/AppWindow.vala`
- Modify: `README.md`

**Interfaces:**
- Consumes Task 1 字段和校验方法、Task 2 runner 新 API/信号。
- Produces: `SettingsDialog (Config config, ConfigStore store, BackendRunner runner)`。

- [ ] **Step 1: 实现 UI 字段与文案**

`BackendEditorDialog`：
- 运行方式行标题“运行方式”，选项 `{"执行后退出", "保持运行"}`；组描述说明命令本身是否持续运行，不是 daemon 是否常驻。
- 新增三个 `Adw.EntryRow`：清理命令模板（可选）、守护命令（可选）、停止命令（可选），读写 `draft.clear_command/daemon_command/stop_command`；描述说明清理仅支持 `{output}`，守护/停止无占位符、留空不执行。
- 提高对话框高度/内容可滚动；`validate` 调 `validate_clear` / `validate_no_placeholders`，保存时复制字段。

`SettingsDialog`：
- 构造函数增加 `BackendRunner runner` 并保存；连接 `runner.stop_completed`，重新启用对应按钮并用对话框 toast/提示反馈消息（若 `Adw.PreferencesDialog` 无 toast API，则用对话框内状态标签/ActionRow 展示）。
- 后端行 badge 改用“保持运行 / 执行后退出”；编辑时保存三个新字段。
- 当 `stop_command` 或 `daemon_command` 非空时增加停止按钮（tooltip“停止后端”），点击禁用按钮并调用 `runner.stop_backend (backend_id, current.stop_command)`。

`AppWindow`：
- 连接 `runner.warning` 到 `show_toast`。
- `apply_item` 收集静态/视频绑定中除目标后端外、去重且 `clear_command` 非空的后端列表传给 `runner.apply(..., cleanup_backends)`。
- `open_settings` 传 `runner` 给 `SettingsDialog`。

- [ ] **Step 2: 更新 README**

补充：
- 运行方式新名称与含义。
- 清理命令模板、守护命令、停止命令字段语义及留空行为。
- 清理执行顺序与失败不阻塞；守护命令存在性检查/扫描；停止按钮行为。
- zpaper / wallpaper 示例配置。

- [ ] **Step 3: 编译并运行测试**

Run: `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && meson setup build --reconfigure >/dev/null && ninja -C build && ./build/test-wallpaper-picker'`
Expected: 构建成功，`Ok: 1, Fail: 0`。

- [ ] **Step 4: 提交**

```bash
git add src/ui/BackendEditorDialog.vala src/ui/SettingsDialog.vala src/ui/AppWindow.vala README.md
git commit -m "feat: expose backend cleanup daemon and stop settings"
```

---

### Task 4: 全量验证与分支同步

- [ ] 运行完整测试并确认无遗留进程：`./build/test-wallpaper-picker`；检查测试创建的临时脚本/进程已清理。
- [ ] 检查 `git status` 干净，`git log --oneline -5`。
- [ ] 推送 `master` 与 `wallpaper-picker` 分支（先确认两分支关系，必要时合并/快进后各自推送）。
