# Per-Type Backend Binding Implementation Plan

> **后续变更（用户要求）：** 首次启动不再预置任何后端，`Config.create_default()` 返回空后端、无绑定配置；下文涉及预置三种后端及 `wallpaper-daemon` 默认绑定的测试/实现描述已作废，当前行为以主设计文档与 `README.md` 为准。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the single global `active_backend` with per-wallpaper-type backend bindings (`static` / `video`), selectable in settings and used by the apply flow.

**Architecture:** `Config` stores a `kind -> backend id` map and `ConfigStore` serializes it under `backend_bindings` while migrating old `active_backend` configs. `SettingsDialog` adds two combo rows for explicit per-type binding and removes the old active checkbox; `AppWindow` resolves the backend for the clicked tile's kind and updates the header label per visible tab.

**Tech Stack:** Vala 0.56, GTK4, libadwaita, json-glib, libgee (`gee-0.8`), GdkPixbuf, meson/ninja, `ffmpeg`.

**Spec:** `docs/superpowers/specs/2026-12-29-per-type-backend-binding-design.md`

## Global Constraints

- Project root: `/home/paxseeker/Project/Vala/wallpaper-picker`; branch `wallpaper-picker`.
- Application ID `com.paxseeker.WallpaperPicker`; binary `wallpaper-picker`.
- Run build/tests with `nix-shell` (not `nix develop`/`nix build` while offline): `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && <cmd>'`.
- Config path `~/.config/wallpaper-picker/config.json`; new JSON key `backend_bindings` maps kind strings (`static`, `video`) to backend IDs; `active_backend` is no longer written.
- Types remain `static` (`KIND_STATIC`) and `video` (`KIND_VIDEO`); custom categories are out of scope.
- Same backend may bind both types; unbound is allowed; deleting a backend clears every binding referencing it; adding a backend does not auto-bind.
- Application still removes all tracked persistent processes before every apply.
- Every task ends with a commit.

## Review Focus

- Invalid `backend_bindings` shapes (non-object, non-string/non-null values) must make `ConfigStore.parse` return `null` and `ConfigStore.load` fall back to defaults without crashing — tested by `/config/bindings-invalid`.
- Old configs with `active_backend: null` or a dangling backend ID must migrate to both types unbound, not to the first backend — tested by `/config/migrate-active-backend`.
- Removing a backend bound to one type must clear only that type's binding and keep the other type's binding — tested by `/config/remove-bound-backend`.
- Applying from a tab whose type has no bound backend must not fall back to the other type's backend; it must show a type-specific toast and run no process — tested by the temporary UI harness binding checks.
- Combo-box selection must persist the backend by ID rather than by displayed name (duplicate backend names allowed) and must not fire spurious saves during rebuilds — tested by the temporary UI harness binding checks.

---

### Task 1: Per-type bindings in config, settings UI, and apply flow

**Files:**
- Modify: `src/config/Config.vala`
- Modify: `src/config/ConfigStore.vala`
- Modify: `src/ui/SettingsDialog.vala`
- Modify: `src/ui/AppWindow.vala`
- Test: `tests/test-config-store.vala`

**Interfaces:**
- `Config.backend_bindings`: public `Gee.HashMap<string, string>` (missing key = unbound).
- `public Backend? Config.get_backend_for_kind (string kind)`: returns bound backend or `null` if unbound/dangling.
- `public void Config.set_backend_for_kind (string kind, string? backend_id)`: clears binding when `backend_id` is `null`/empty; otherwise sets only if `find_backend (backend_id) != null`.
- `public void Config.remove_backend (string id)`: deletes backend and removes every `backend_bindings` entry whose value is `id`.
- JSON key `backend_bindings`: object with optional `static`/`video` (or future kind) keys, values string or `null`.
- `SettingsDialog` exposes two `Adw.ComboRow`s in a new "类型绑定" group, labeled "静态壁纸后端" and "视频壁纸后端"; row 0 is "未绑定", row `i+1` is `config.backends.get(i)`.
- `AppWindow.update_backend_label ()` derives the kind from `view_stack.get_visible_child_name ()`; `apply_item (WallpaperItem item)` resolves by `item.kind`.

- [ ] **Step 1: Update and add failing config tests in `tests/test-config-store.vala`**

Expected assertions to write (replace old `active_backend` assertions in `/config/default`, `/config/roundtrip`, `/config/remove-active-backend`):

```vala
Test.add_func ("/config/default", () => {
    var c = Config.create_default ();
    assert (c.static_directories.is_empty);
    assert (c.video_directories.is_empty);
    assert (c.selected_output == "all");
    assert (c.backends.size == 3);
    assert (c.get_backend_for_kind (KIND_STATIC) == c.find_backend ("wallpaper-daemon"));
    assert (c.get_backend_for_kind (KIND_VIDEO) == c.find_backend ("wallpaper-daemon"));
    assert (c.get_backend_for_kind (KIND_VIDEO).name == "wallpaper daemon");
});

Test.add_func ("/config/bindings", () => {
    var c = Config.create_default ();
    c.set_backend_for_kind (KIND_STATIC, "swaybg");
    c.set_backend_for_kind (KIND_VIDEO, "zpaper");
    assert (c.get_backend_for_kind (KIND_STATIC).id == "swaybg");
    assert (c.get_backend_for_kind (KIND_VIDEO).id == "zpaper");
    c.set_backend_for_kind (KIND_STATIC, "missing");
    assert (c.get_backend_for_kind (KIND_STATIC).id == "swaybg");
    c.set_backend_for_kind (KIND_STATIC, null);
    assert (c.get_backend_for_kind (KIND_STATIC) == null);
    c.set_backend_for_kind (KIND_STATIC, "swaybg");
    c.set_backend_for_kind (KIND_VIDEO, "swaybg");
    assert (c.get_backend_for_kind (KIND_STATIC).id == "swaybg");
    assert (c.get_backend_for_kind (KIND_VIDEO).id == "swaybg");
    c.set_backend_for_kind ("custom", "zpaper");
    assert (c.backend_bindings.get ("custom") == "zpaper");
});

Test.add_func ("/config/remove-bound-backend", () => {
    var c = Config.create_default ();
    c.set_backend_for_kind (KIND_STATIC, "swaybg");
    c.set_backend_for_kind (KIND_VIDEO, "swaybg");
    c.remove_backend ("swaybg");
    assert (c.get_backend_for_kind (KIND_STATIC) == null);
    assert (c.get_backend_for_kind (KIND_VIDEO) == null);
    assert (c.find_backend ("swaybg") == null);
    c.set_backend_for_kind (KIND_STATIC, "zpaper");
    c.set_backend_for_kind (KIND_VIDEO, "wallpaper-daemon");
    c.remove_backend ("zpaper");
    assert (c.get_backend_for_kind (KIND_STATIC) == null);
    assert (c.get_backend_for_kind (KIND_VIDEO).id == "wallpaper-daemon");
    c.remove_backend ("wallpaper-daemon");
    c.remove_backend ("wallpaper-daemon");
    assert (c.get_backend_for_kind (KIND_VIDEO) == null);
});

Test.add_func ("/config/roundtrip-bindings", () => {
    var c = Config.create_default ();
    c.set_backend_for_kind (KIND_STATIC, "swaybg");
    c.set_backend_for_kind (KIND_VIDEO, null);
    string json = ConfigStore.serialize (c);
    assert (!json.contains ("active_backend"));
    var p = ConfigStore.parse (json);
    assert (p != null);
    assert (p.get_backend_for_kind (KIND_STATIC).id == "swaybg");
    assert (p.get_backend_for_kind (KIND_VIDEO) == null);
    c.set_backend_for_kind (KIND_STATIC, null);
    var q = ConfigStore.parse (ConfigStore.serialize (c));
    assert (q != null && q.get_backend_for_kind (KIND_STATIC) == null);
    assert (q.get_backend_for_kind (KIND_VIDEO) == null);
});

Test.add_func ("/config/migrate-active-backend", () => {
    string base_json = "{\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\"},{\"id\":\"b\",\"name\":\"B\",\"command\":\"cmd2 {path}\",\"mode\":\"oneshot\"}],\"static_directories\":[],\"video_directories\":[]";
    var valid = ConfigStore.parse (base_json + ",\"active_backend\":\"a\"}");
    assert (valid != null);
    assert (valid.get_backend_for_kind (KIND_STATIC).id == "a");
    assert (valid.get_backend_for_kind (KIND_VIDEO).id == "a");
    var nul = ConfigStore.parse (base_json + ",\"active_backend\":null}");
    assert (nul != null && nul.get_backend_for_kind (KIND_STATIC) == null && nul.get_backend_for_kind (KIND_VIDEO) == null);
    var dangling = ConfigStore.parse (base_json + ",\"active_backend\":\"missing\"}");
    assert (dangling != null && dangling.get_backend_for_kind (KIND_STATIC) == null && dangling.get_backend_for_kind (KIND_VIDEO) == null);
});

Test.add_func ("/config/bindings-invalid", () => {
    string base_json = "{\"static_directories\":[],\"video_directories\":[],\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\"}]";
    assert (ConfigStore.parse (base_json + ",\"backend_bindings\":[]}") == null);
    assert (ConfigStore.parse (base_json + ",\"backend_bindings\":{\"static\":1}}") == null);
    assert (ConfigStore.parse (base_json + ",\"backend_bindings\":{\"static\":{}}}") == null);
    var ok = ConfigStore.parse (base_json + ",\"backend_bindings\":{\"static\":null,\"video\":\"a\",\"unknown\":\"missing\"}}");
    assert (ok != null);
    assert (ok.get_backend_for_kind (KIND_STATIC) == null);
    assert (ok.get_backend_for_kind (KIND_VIDEO).id == "a");
    assert (!ok.backend_bindings.has_key ("unknown"));
});

Test.add_func ("/config/bindings-preference", () => {
    string json = "{\"static_directories\":[],\"video_directories\":[],\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\"},{\"id\":\"b\",\"name\":\"B\",\"command\":\"cmd2 {path}\",\"mode\":\"oneshot\"}],\"active_backend\":\"a\",\"backend_bindings\":{\"static\":\"b\",\"video\":null}}";
    var p = ConfigStore.parse (json);
    assert (p != null);
    assert (p.get_backend_for_kind (KIND_STATIC).id == "b");
    assert (p.get_backend_for_kind (KIND_VIDEO) == null);
});
```

In `/config/roundtrip`, replace `assert (p.backends.size == 3 && p.active_backend == c.active_backend);` with `assert (p.backends.size == 3); assert (p.get_backend_for_kind (KIND_STATIC).id == c.get_backend_for_kind (KIND_STATIC).id); assert (p.get_backend_for_kind (KIND_VIDEO).id == c.get_backend_for_kind (KIND_VIDEO).id);`. Remove `/config/remove-active-backend`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && meson test -C build --print-errorlogs'`
Expected: build fails because `backend_bindings`, `get_backend_for_kind`, `set_backend_for_kind` do not exist.

- [ ] **Step 3: Implement config model in `src/config/Config.vala`**

- Add `public Gee.HashMap<string, string> backend_bindings = new Gee.HashMap<string, string> ();`
- Remove `active_backend` and `get_active_backend` / `set_active_backend`; delete constants? No — keep `find_backend`, `add_backend`, `remove_backend`.
- `create_default`: after creating `daemon`, call `config.set_backend_for_kind (KIND_STATIC, daemon.id)` and `config.set_backend_for_kind (KIND_VIDEO, daemon.id)`.
- `remove_backend`: remove backend; iterate a copied key list of `backend_bindings` and erase entries equal to `id` (no auto-bind fallback).
- `get_backend_for_kind`: if map has key, return `find_backend (id)`; else `null`.
- `set_backend_for_kind`: if `backend_id == null || backend_id == ""` erase key; else if `find_backend (backend_id) != null` set key; else no-op.

- [ ] **Step 4: Implement config persistence and migration in `src/config/ConfigStore.vala`**

- `serialize`: replace the `active_backend` member with `backend_bindings` object; sort keys (e.g. collect map keys into `ArrayList<string>`, `sort ()`, write each as member with string value); omit empty bindings; always write the object even when empty.
- `parse`:
  - Keep parsing directories, `selected_output`, `backends` as today.
  - Start from `Config.create_default ()` defaults (so bindings are `static/video -> wallpaper-daemon` before validation).
  - If `backend_bindings` exists: require object; for each member require value JSON string or null; non-empty string inserts into new map, null/empty skips; wrong type returns `null`. Replace defaults with parsed map. Ignore old `active_backend`.
  - Else if `active_backend` exists: parse using existing null/string rules; non-empty string sets both `KIND_STATIC` and `KIND_VIDEO` to that id; null/empty clears both.
  - Else keep default bindings.
  - After backends are parsed, normalize `backend_bindings`: remove any entry whose id is not found by `find_backend` (treat dangling as unbound).
- Keep `active_backend` parse compatibility only for reading; never serialize it.

- [ ] **Step 5: Run core tests to verify they pass**

Run: `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && meson test -C build --print-errorlogs'`
Expected: `Ok: 1`, `Fail: 0`.

- [ ] **Step 6: Update `src/ui/SettingsDialog.vala` for explicit per-type bindings**

- Add `private Adw.PreferencesGroup bindings_group;` and `private bool updating_bindings = false;`.
- In constructor create `bindings_group` with title `"类型绑定"` and add it to the page before `backend_group` (after video group).
- Add `rebuild_bindings_group ()`: guard/clear rows via existing `clear_group`; create two `Adw.ComboRow`s titled `"静态壁纸后端"` / `"视频壁纸后端"`. For each, build a `Gtk.StringList` starting with `"未绑定"` then each `backend.name` in `config.backends` order; set selected index `0` if `config.backend_bindings.get(kind)` is missing/not found, else `backend_index + 1`. Connect `notify["selected"]` and, when `!updating_bindings`, map index to `null`/backend ID, call `config.set_backend_for_kind (kind, id)`, `persist ()`, `changed (false)`. Wrap model/selection mutation with `updating_bindings = true/false`.
- In `rebuild_backend_group`: call `rebuild_bindings_group ()` (or call both from each rebuild trigger) after rebuilding backend rows.
- Remove the checkbox prefix and `check` handling from `create_backend_row`; keep mode badge, edit and delete buttons.
- Add backend (`editor.saved`): `config.add_backend (created)`; remove old active-backend auto-selection; `persist ()`, rebuild both groups, `changed (false)`.
- Edit backend: update name/command/mode, persist, rebuild both groups, `changed (false)`.
- Delete backend: `config.remove_backend (backend_id)` now clears references, persist, rebuild both groups, `changed (false)`.

- [ ] **Step 7: Update `src/ui/AppWindow.vala` for per-kind label and apply**

- In `build_ui` / constructor after `view_stack` creation and pages added, connect `view_stack.notify["visible-child-name"].connect (() => update_backend_label ());` (or `notify["visible-child"]`).
- `update_backend_label`: determine `kind = view_stack.get_visible_child_name () == KIND_VIDEO ? KIND_VIDEO : KIND_STATIC`; `backend = config.get_backend_for_kind (kind)`; label text `(kind == KIND_VIDEO ? "视频后端：" : "静态后端：") + (backend != null ? backend.name : "未绑定")`; set tooltip to same text.
- `apply_item (WallpaperItem item)`: `kind = item.kind`; `backend = config.get_backend_for_kind (kind)`; if `null` show toast `"请先在设置中为" + (kind == KIND_VIDEO ? "视频壁纸" : "静态壁纸") + "选择后端"` and return; otherwise keep existing `pending_path` + `runner.apply (item.path, backend, config.selected_output, outputs)`.
- Keep `open_settings` `changed` handler calling `update_backend_label ()`.

- [ ] **Step 8: Build app and verify compile**

Run: `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && ninja -C build'`
Expected: exit 0, no errors.

- [ ] **Step 9: Run temporary UI/integration harness for bindings**

Create `/tmp/wp-binding-check.vala` (not committed) using `WallpaperPicker` and compiling all app sources except `src/main.vala` with the project's `valac` command. Run it with isolated `XDG_CONFIG_HOME` / `XDG_CACHE_HOME` and stub backend scripts under `/tmp/wp-binding-harness/`. It must assert:

- `SettingsDialog` contains a group "类型绑定" with `Adw.ComboRow` titles "静态壁纸后端" and "视频壁纸后端"; each model starts with "未绑定" + backend names in order; default selection corresponds to `wallpaper-daemon`.
- Selecting a different backend for static persists `static` in `config.json` and leaves `video` unchanged; selecting "未绑定" (index 0) removes that key and persists.
- Editing a backend's name keeps its binding ID and updates combo label; deleting a backend bound only to static resets static combo to 0, leaves video binding intact; deleting a backend bound to both resets both.
- `AppWindow` header label shows "静态后端：..." on static tab and changes to "视频后端：..." / "未绑定" when switching visible child; after settings change it refreshes.
- With stub backend A bound to static and stub backend B bound to video, clicking a static tile writes A's command log containing `static`, and switching to video and clicking a video tile writes B's log containing `video`; neither invocation runs the other type's backend.
- After unbinding video, clicking a video tile shows toast containing "为视频壁纸选择后端" and does not run any backend command.
- Leaving any persistent stub (if used) is cleaned up with SIGKILL after the check.

Run: `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && valac --pkg gtk4 --pkg libadwaita-1 --pkg gee-0.8 --pkg json-glib-1.0 --pkg gdk-pixbuf-2.0 --pkg posix -X -lm -o /tmp/wp-binding-check /tmp/wp-binding-check.vala src/config/Config.vala src/config/ConfigStore.vala src/backend/CommandTemplate.vala src/backend/ProcessState.vala src/backend/BackendRunner.vala src/library/WallpaperItem.vala src/library/LibraryScanner.vala src/library/ThumbnailCache.vala src/backend/Outputs.vala src/ui/BackendEditorDialog.vala src/ui/SettingsDialog.vala src/ui/WallpaperTile.vala src/ui/AppWindow.vala && cd /tmp && XDG_CONFIG_HOME=/tmp/wp-binding-harness/config XDG_CACHE_HOME=/tmp/wp-binding-harness/cache timeout 60 /tmp/wp-binding-check'`
Expected: all checks print `ok`, no `FAIL`, exit 0, no leftover helper processes.

- [ ] **Step 10: Run full tests and commit**

Run: `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && ninja -C build && meson test -C build --print-errorlogs'`
Expected: exit 0, `Ok: 1`, `Fail: 0`.

Commit:

```bash
git add src/config/Config.vala src/config/ConfigStore.vala src/ui/SettingsDialog.vala src/ui/AppWindow.vala tests/test-config-store.vala
git -c user.name="${GIT_AUTHOR_NAME:-paxseeker}" -c user.email="${GIT_AUTHOR_EMAIL:-paxseeker@localhost}" commit -m "feat: bind backends per wallpaper type"
```

---

### Task 2: Documentation sync and final regression

**Files:**
- Modify: `README.md`
- Modify: `docs/superpowers/specs/2026-12-29-wallpaper-picker-design.md`

- [ ] **Step 1: Update main spec**

Update `docs/superpowers/specs/2026-12-29-wallpaper-picker-design.md`:
- Config JSON keys section: replace `active_backend` with `backend_bindings` object; document `static`/`video` bindings, unbound allowed, dangling IDs normalized to unbound, migration from old `active_backend`.
- Settings section: "类型绑定" group with two combo rows, backend rows no active checkbox, deletion clears bound types.
- Apply rules section: resolve backend by wallpaper type; unbound type shows specific toast and runs nothing.
- Acceptance criteria: add per-type binding and migration items.

- [ ] **Step 2: Update README**

Update `README.md`:
- Feature list and usage: settings "类型绑定" with static/video backend dropdowns; backend rows edit/delete; header label shows current tab's backend.
- Config example: use `"backend_bindings": {"static": "wallpaper-daemon", "video": "wallpaper-daemon"}` instead of `"active_backend"`.
- Backend template/apply notes: per-type binding, unbound toast, deleting backend clears binding, same backend allowed for both, migration from old config.
- Manual acceptance checklist: add switching static/video tabs shows corresponding backend, applying each type uses its bound backend, unbound type shows toast, old config `active_backend` migrates to both bindings.

- [ ] **Step 3: Final regression and smoke test**

Run: `nix-shell --run 'unset LD_LIBRARY_PATH; cd /home/paxseeker/Project/Vala/wallpaper-picker && ninja -C build && meson test -C build --print-errorlogs'`
Expected: exit 0, `Ok: 1`, `Fail: 0`.

Run real app with isolated config containing a migrated old-style `active_backend` or new `backend_bindings` pointing to `~/Pictures/wallpapers` and `~/Pictures/wallpapers/video`; confirm it opens, shows tiles, and clicking "添加目录" opens file chooser without crash (same smoke pattern as previous task; do not modify the user's real config).

- [ ] **Step 4: Commit**

```bash
git add README.md docs/superpowers/specs/2026-12-29-wallpaper-picker-design.md
git -c user.name="${GIT_AUTHOR_NAME:-paxseeker}" -c user.email="${GIT_AUTHOR_EMAIL:-paxseeker@localhost}" commit -m "docs: document per-type backend binding"
```
