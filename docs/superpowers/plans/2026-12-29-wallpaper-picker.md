# Wallpaper Picker Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Vala + GTK4 + libadwaita desktop wallpaper picker for NixOS/niri that shows local static/video wallpapers in two thumbnail-wall tabs, applies the clicked wallpaper through user-defined backend command templates, and supports per-monitor selection.

**Architecture:** Core logic lives in headless Vala classes (`config/`, `library/`, `backend/`) that are unit-tested with `GLib.Test`; UI (`ui/`, `main.vala`) is a thin layer over those classes. All state lives in three files under XDG dirs: `config.json`, `state.json`, and the thumbnail cache. Backend commands are parsed into argv and substituted literally, never through a shell.

**Tech Stack:** Vala 0.56, GTK4, libadwaita, json-glib, libgee (`gee-0.8`), GdkPixbuf, meson/ninja, Nix flake (`github:NixOS/nixpkgs/nixos-26.05`), runtime `ffmpeg`.

**Spec:** `docs/superpowers/specs/2026-12-29-wallpaper-picker-design.md`

## Global Constraints

- Project root: `~/Project/Vala/wallpaper-picker` (git repo already initialized; docs committed).
- Application ID `com.paxseeker.WallpaperPicker`; binary name `wallpaper-picker`.
- All build/test commands run inside the dev shell. Per user instruction, development uses `nix-shell` (`shell.nix`) instead of `nix develop` because of flake network issues: `nix-shell --run 'meson setup build'`, `nix-shell --run 'ninja -C build'`, `nix-shell --run 'meson test -C build'`. `flake.nix` is kept for packaging. If the host environment injects an incompatible `LD_LIBRARY_PATH`, prefix commands with `unset LD_LIBRARY_PATH;`.
- Config path `~/.config/wallpaper-picker/config.json`; thumbnail cache `~/.cache/wallpaper-picker/thumbs/`; state `~/.cache/wallpaper-picker/state.json` (use `GLib.Environment.get_user_config_dir()` / `get_user_cache_dir()`).
- Config JSON keys: `static_directories`, `video_directories`, `selected_output`, `active_backend`, `backends` (`id`, `name`, `command`, `mode` = `oneshot`|`persistent`).
- First-run presets: `swaybg` → `swaybg -o {output} -i {path}` (persistent); `wallpaper daemon` → `wallpaper set {path} {output}` (oneshot, default active); `zpaper` → `zpaper -o {output} -i {path}` (persistent).
- Command templates: parse with `GLib.Shell.parse_argv` first, then substitute `{path}` (required) and `{output}` (optional) literally in each argv token in a single pass; never invoke `/bin/sh -c`; do not re-scan substituted text.
- Built-in categories: static (`jpg jpeg png webp bmp gif`) and video (`mp4 webm mkv mov m4v`), case-insensitive, non-overlapping; skip hidden files/dirs.
- Thumbnails: 256×144 cover crop; images via GdkPixbuf; videos via `ffmpeg` (extract at 1s, retry 0s); cache key `SHA256(realpath|mtime|size|width|height)`.
- Apply rules: outputs list empty → error; single output + no `{output}` placeholder → error; single output + `{output}` → 1 invocation; `all` + `{output}` → 1 invocation per output; `all` + no `{output}` → 1 invocation.
- Persistent backend processes are tracked in `state.json`; before every apply, terminate tracked processes after verifying `/proc/<pid>/cmdline` matches recorded argv (SIGTERM, wait up to 2s, SIGKILL). Do not kill persistent processes on app exit.
- Window stays open after applying; no tray, no slideshow, no online downloads, no custom categories/scripts in this plan (spec §12 future work only).
- Every task ends with `git add` + commit; test names and assertions below are the contract.

## Review Focus

- Placeholder-like text inside values: a wallpaper path containing literal `{output}` or `{path}`, and tokens containing repeated placeholders, must survive substitution byte-identical (Task 2 tests `/command-template/expand`, `/command-template/multiple`).
- Thumbnail failure: failed image/video thumbnail generation must leave no partial cache file or `.tmp` file and must return null, and a later success must still work (Task 4 test `/thumb/failure-cleans-tmp`).
- Rapid consecutive applies: clicking wallpapers faster than commands complete must not leak a persistent process or corrupt state; the final state must match the last request (Task 5 test `/runner/rapid-apply`).
- Foreign/stale pid in state.json (pid reused by unrelated process, cmdline mismatch): must not be signalled and must be dropped from state (Task 5 test `/runner/persistent-replace` seeds the test process's own pid).
- Symlink loops and duplicate/overlapping directories during scan: scan must terminate, dedupe items by realpath, and never recurse forever (Task 3 test `/scanner/symlink-loop`).

---

### Task 1: Flake dev shell, Meson skeleton, Config model and ConfigStore

**Files:**
- Create: `flake.nix`, `.gitignore`, `meson.build`
- Create: `src/config/Config.vala`, `src/config/ConfigStore.vala`
- Create: `tests/test-utils.vala`, `tests/test-main.vala`, `tests/test-config-store.vala`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `enum BackendMode { ONESHOT, PERSISTENT }`
  - `class Backend : Object { string id; string name; string command; BackendMode mode; Backend clone (); static string new_id (); }`
  - `class Config : Object { Gee.ArrayList<string> static_directories; Gee.ArrayList<string> video_directories; string selected_output = "all"; string? active_backend; Gee.ArrayList<Backend> backends; static Config create_default (); Backend? find_backend (string? id); Backend? get_active_backend (); void add_backend (Backend b); void remove_backend (string id); void set_active_backend (string id); }`
  - `class ConfigStore : Object { string config_path { get; construct; } bool last_load_failed { get; private set; } ConfigStore (string? path = null); Config load (); bool save (Config config); static string serialize (Config config); static Config? parse (string json); }`
  - Test helpers in namespace `WallpaperPickerTests`: `string make_temp_dir ()`, `void remove_tree (string path)`, `void write_file (string path, string content)`, plus per-module `void add_<module>_tests ()` functions called from `tests/test-main.vala`.

- [ ] **Step 1: Create flake, gitignore and meson skeleton**

`flake.nix` inputs `nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05"`. `devShells.default = pkgs.mkShell { packages = with pkgs; [ meson ninja pkg-config vala gtk4 libadwaita json-glib libgee ffmpeg ]; }`. Add a `packages.default` derivation (`stdenv.mkDerivation`, version `0.1.0`, `src = self`, nativeBuildInputs `meson ninja pkg-config vala wrapGAppsHook4`, buildInputs `gtk4 libadwaita json-glib libgee`, `makeWrapperArgs = [ "--prefix" "PATH" ":" (lib.makeBinPath [ ffmpeg ]) ]`, `meta.mainProgram = "wallpaper-picker"`). The package will only build from Task 6 onward. `.gitignore` contains `build/`, `result`, `.direnv/`. Run `nix develop -c true` to generate `flake.lock` and commit it with this task.

`meson.build` (single root file, extended by later tasks):

```meson
project('wallpaper-picker', ['vala', 'c'], version: '0.1.0', meson_version: '>=0.60.0')

glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
gio_dep = dependency('gio-2.0')
gee_dep = dependency('gee-0.8')
json_dep = dependency('json-glib-1.0')
gdk_pixbuf_dep = dependency('gdk-pixbuf-2.0')

core_sources = files(
  'src/config/Config.vala',
  'src/config/ConfigStore.vala',
)
core_deps = [glib_dep, gobject_dep, gio_dep, gee_dep, json_dep, gdk_pixbuf_dep]

test_sources = files(
  'tests/test-main.vala',
  'tests/test-utils.vala',
  'tests/test-config-store.vala',
)
test_exe = executable('test-wallpaper-picker', test_sources + core_sources, dependencies: core_deps)
test('unit', test_exe, timeout: 120)
```

- [ ] **Step 2: Write failing ConfigStore tests**

`tests/test-config-store.vala` in namespace `WallpaperPickerTests`, function `public static void add_config_store_tests ()` registering:

```vala
Test.add_func ("/config/default", () => {
    var c = Config.create_default ();
    assert (c.static_directories.is_empty);
    assert (c.video_directories.is_empty);
    assert (c.selected_output == "all");
    assert (c.backends.size == 3);
    var active = c.get_active_backend ();
    assert (active != null);
    assert (active.name == "wallpaper daemon");
    assert (active.command == "wallpaper set {path} {output}");
    assert (active.mode == BackendMode.ONESHOT);
    assert (c.find_backend ("swaybg").command == "swaybg -o {output} -i {path}");
    assert (c.find_backend ("zpaper").mode == BackendMode.PERSISTENT);
});
Test.add_func ("/config/roundtrip", () => {
    var c = Config.create_default ();
    c.static_directories.add ("/a/static dir");
    c.video_directories.add ("/a/video");
    c.selected_output = "DP-1";
    c.backends.get (0).mode = BackendMode.ONESHOT;
    var p = ConfigStore.parse (ConfigStore.serialize (c));
    assert (p != null);
    assert (p.static_directories.get (0) == "/a/static dir");
    assert (p.video_directories.get (0) == "/a/video");
    assert (p.selected_output == "DP-1");
    assert (p.backends.size == 3 && p.active_backend == c.active_backend);
    assert (p.backends.get (0).mode == BackendMode.ONESHOT);
});
Test.add_func ("/config/corrupt", () => {
    assert (ConfigStore.parse ("{not json") == null);
    assert (ConfigStore.parse ("[]") == null);
});
Test.add_func ("/config/store-missing-save-corrupt", () => {
    string dir = make_temp_dir ();
    string path = Path.build_filename (dir, "sub", "config.json");
    var store = new ConfigStore (path);
    var c = store.load ();
    assert (!store.last_load_failed && c.backends.size == 3);
    c.static_directories.add ("/x");
    assert (store.save (c));
    assert (new ConfigStore (path).load ().static_directories.get (0) == "/x");
    write_file (path, "{broken");
    var bad = new ConfigStore (path);
    var fallback = bad.load ();
    assert (bad.last_load_failed && fallback.backends.size == 3);
    remove_tree (dir);
});
Test.add_func ("/config/remove-active-backend", () => {
    var c = Config.create_default ();
    c.remove_backend (c.active_backend);
    assert (c.active_backend == c.backends.get (0).id);
    c.remove_backend (c.backends.get (0).id);
    assert (c.active_backend == c.backends.get (0).id);
    c.remove_backend (c.backends.get (0).id);
    assert (c.active_backend == null);
});
```

`tests/test-main.vala`: calls `Test.init (ref args); WallpaperPickerTests.add_config_store_tests (); return Test.run ();` (later tasks add their `WallpaperPickerTests.add_<module>_tests ()` calls here). `tests/test-utils.vala` implements the three helpers in namespace `WallpaperPickerTests` (recursive delete via `Dir.open`/`DirUtils.remove`/`File.delete`, `write_file` via `FileUtils.set_contents`).

- [ ] **Step 3: Run tests to verify they fail**

Run: `nix develop -c meson setup build && nix develop -c meson test -C build`
Expected: build fails because `Config`/`ConfigStore` are not implemented.

- [ ] **Step 4: Implement Config and ConfigStore**

`Config.create_default ()` adds the three presets with fixed ids `"swaybg"`, `"wallpaper-daemon"`, `"zpaper"` and `active_backend = "wallpaper-daemon"`. `Backend.new_id ()` returns `GLib.Uuid.string_random ()`. `ConfigStore` serializes with `Json.Builder`/`Json.Generator`; `parse` validates top-level is an object, uses defaults for missing keys, returns `null` on invalid JSON or wrong types. `save` creates parent dirs with `DirUtils.create_with_parents` and writes atomically via `File.replace_contents` on `File.new_for_path (config_path)`. `load` returns `create_default ()` with `last_load_failed = true` when reading/parsing an existing file fails.

- [ ] **Step 5: Run tests to verify they pass**

Run: `nix develop -c meson test -C build --print-errorlogs`
Expected: 5 unit tests pass, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: add flake dev shell, meson build and config store"
```

---

### Task 2: CommandTemplate

**Files:**
- Create: `src/backend/CommandTemplate.vala`, `tests/test-command-template.vala`
- Modify: `meson.build`, `tests/test-main.vala`

**Interfaces:**
- Consumes: nothing.
- Produces: `class CommandTemplate : Object` with constants `PATH_PLACEHOLDER = "{path}"`, `OUTPUT_PLACEHOLDER = "{output}"`, and static methods:
  - `bool validate (string command, out string? error)` — errors `"命令模板不能为空"`, `"命令模板引号或转义不完整"`, `"命令模板必须包含 {path}"`
  - `string[]? parse_argv (string command)` — `null` on `ShellError`
  - `bool has_output (string command)`
  - `string substitute (string token, string path, string? output)` — single-pass scan of `token`; inserted text is never re-scanned
  - `string[]? expand (string command, string path, string? output)` — `parse_argv` then `substitute` each token; `null` when parse fails

- [ ] **Step 1: Write failing tests**

`tests/test-command-template.vala` registering:

```vala
Test.add_func ("/command-template/validate", () => {
    string? err;
    assert (CommandTemplate.validate ("swaybg -i {path}", out err));
    assert (err == null);
    assert (!CommandTemplate.validate ("swaybg -i", out err));
    assert (!CommandTemplate.validate ("   ", out err));
    assert (!CommandTemplate.validate ("sh -c \"unterminated {path}", out err));
});
Test.add_func ("/command-template/parse", () => {
    var argv = CommandTemplate.parse_argv ("sh -c \"echo hello world\"");
    assert (argv != null && argv.length == 3 && argv[2] == "echo hello world");
    assert (CommandTemplate.parse_argv ("sh -c \"oops") == null);
});
Test.add_func ("/command-template/expand", () => {
    // path contains placeholders literally, plus space, quotes, $, unicode and a leading dash segment
    string p = "/tmp/a b/'q'$x/-{output}/{path}中文.png";
    var argv = CommandTemplate.expand ("swaybg -o {output} -i {path}", p, "DP-1");
    assert (argv != null && argv.length == 5);
    assert (argv[2] == "DP-1");
    assert (argv[4] == p);
    assert (CommandTemplate.has_output ("swaybg -o {output} -i {path}"));
    assert (!CommandTemplate.has_output ("swaybg -i {path}"));
    var no_out = CommandTemplate.expand ("swaybg -i {path}", p, null);
    assert (no_out != null && no_out.length == 3 && no_out[2] == p);
});
Test.add_func ("/command-template/multiple", () => {
    var argv = CommandTemplate.expand ("sh -c \"echo {path} {path} {output}\" {path}", "/a b/c", "eDP-1");
    assert (argv != null && argv.length == 4);
    assert (argv[2] == "echo /a b/c /a b/c eDP-1");
    assert (argv[3] == "/a b/c");
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nix develop -c ninja -C build && nix develop -c meson test -C build`
Expected: build fails (CommandTemplate missing).

- [ ] **Step 3: Implement CommandTemplate**

Validate: reject empty/whitespace command; `Shell.parse_argv` catching `ShellError`; then check at least one parsed token contains `{path}`. `substitute` iterates over the token once, appending literal characters until a placeholder matches and skipping it; for `{output}` when `output == null` or empty, substitute nothing. Add the source to `core_sources` and test file to `test_sources` in `meson.build`, register in `test-main.vala`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `nix develop -c ninja -C build && nix develop -c meson test -C build --print-errorlogs`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: add command template parsing and substitution"
```

---

### Task 3: WallpaperItem and LibraryScanner

**Files:**
- Create: `src/library/WallpaperItem.vala`, `src/library/LibraryScanner.vala`, `tests/test-library-scanner.vala`
- Modify: `meson.build`, `tests/test-main.vala`

**Interfaces:**
- Produces:
  - constants `KIND_STATIC = "static"`, `KIND_VIDEO = "video"`
  - `class WallpaperItem : Object { string kind; string path; string input; string display_name; }` (`input` equals `path` for built-in categories)
  - `class DirectoryIssue : Object { string path; string kind; string message; }`
  - `class ScanResult : Object { Gee.ArrayList<WallpaperItem> static_items; Gee.ArrayList<WallpaperItem> video_items; Gee.ArrayList<DirectoryIssue> issues; }`
  - `class LibraryScanner : Object { static bool is_supported_image (string path); static bool is_supported_video (string path); static bool is_supported (string path, string kind); static ScanResult scan (Gee.List<string> static_dirs, Gee.List<string> video_dirs); static Gee.ArrayList<WallpaperItem> scan_category (Gee.List<string> dirs, string kind, Gee.List<DirectoryIssue> issues); }`

- [ ] **Step 1: Write failing tests**

`tests/test-library-scanner.vala` registering:

```vala
Test.add_func ("/scanner/filter-dedupe-sort", () => {
    string root = make_temp_dir ();
    string sdir = Path.build_filename (root, "static");
    string vdir = Path.build_filename (root, "video");
    DirUtils.create_with_parents (Path.build_filename (sdir, "sub"), 0755);
    DirUtils.create_with_parents (Path.build_filename (sdir, ".hidden"), 0755);
    write_file (Path.build_filename (sdir, "b.JPG"), "x");
    write_file (Path.build_filename (sdir, "a.png"), "x");
    write_file (Path.build_filename (sdir, "c.webp"), "x");
    write_file (Path.build_filename (sdir, "note.txt"), "x");
    write_file (Path.build_filename (sdir, ".hidden.png"), "x");
    write_file (Path.build_filename (sdir, "clip.mp4"), "x");
    write_file (Path.build_filename (sdir, "sub", "d.jpeg"), "x");
    write_file (Path.build_filename (sdir, ".hidden", "e.png"), "x");
    write_file (Path.build_filename (vdir, "v.webm"), "x");
    write_file (Path.build_filename (vdir, "img.png"), "x");
    write_file (Path.build_filename (vdir, "2.mp4"), "x");
    var sdirs = new Gee.ArrayList<string> ();
    sdirs.add (sdir); sdirs.add (sdir);                 // duplicate directory
    sdirs.add (Path.build_filename (sdir, "sub"));      // overlapping child directory
    var vdirs = new Gee.ArrayList<string> ();
    vdirs.add (vdir);
    vdirs.add (Path.build_filename (root, "missing"));
    var r = LibraryScanner.scan (sdirs, vdirs);
    assert (r.static_items.size == 4);
    assert (r.static_items.get (0).display_name == "a.png");
    assert (r.static_items.get (1).display_name == "b.JPG");
    assert (r.static_items.get (2).display_name == "c.webp");
    assert (r.static_items.get (3).display_name == "d.jpeg");
    assert (r.static_items.get (0).kind == KIND_STATIC);
    assert (r.static_items.get (0).input == r.static_items.get (0).path);
    assert (r.video_items.size == 2);
    assert (r.video_items.get (0).display_name == "2.mp4");
    assert (r.video_items.get (1).display_name == "v.webm");
    assert (r.issues.size == 1 && r.issues.get (0).message == "目录不存在或不可读");
    assert (!LibraryScanner.is_supported ("/x/a.MP4", KIND_STATIC));
    assert (LibraryScanner.is_supported ("/x/a.MP4", KIND_VIDEO));
    remove_tree (root);
});
Test.add_func ("/scanner/symlink-loop", () => {
    string root = make_temp_dir ();
    string sdir = Path.build_filename (root, "s");
    DirUtils.create_with_parents (sdir, 0755);
    write_file (Path.build_filename (sdir, "a.png"), "x");
    // symlink creating a directory cycle: s/loop -> s
    assert (FileUtils.symlink (sdir, Path.build_filename (sdir, "loop")));
    var sdirs = new Gee.ArrayList<string> ();
    sdirs.add (sdir);
    var vdirs = new Gee.ArrayList<string> ();
    var r = LibraryScanner.scan (sdirs, vdirs);
    assert (r.static_items.size == 1);
    remove_tree (root);
});
```

`FileUtils.symlink` is `FileUtils.symlink (string old, string new)`? Use the GLib API available in Vala (`FileUtils.symlink` or `File.make_symbolic_link`); adjust call if needed.

- [ ] **Step 2: Run tests to verify they fail**

Run: `nix develop -c ninja -C build && nix develop -c meson test -C build`
Expected: build fails (missing LibraryScanner).

- [ ] **Step 3: Implement WallpaperItem and LibraryScanner**

Extension sets are lowercase and compared with `path`'s extension lowercased; extension extraction is manual (`last_index_of_char ('.')`). Recursion uses `File.enumerate_children ("standard::name,standard::type", FileQueryInfoFlags.NONE, null)` with try/catch; skip names starting with `.`; recurse only `FileType.DIRECTORY`. Track visited `Posix.realpath` directory paths per category to break symlink cycles; dedupe items by `Posix.realpath` (fallback to original path when null). Missing/unreadable dirs append a `DirectoryIssue` with `message = "目录不存在或不可读"` and `kind` set. Sort each list by `display_name` case-insensitive then `path`. `display_name` is the basename; `input = path`. Add source and test to meson and `test-main.vala`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `nix develop -c ninja -C build && nix develop -c meson test -C build --print-errorlogs`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: add library scanner for static and video directories"
```

---

### Task 4: ThumbnailCache

**Files:**
- Create: `src/library/ThumbnailCache.vala`, `tests/test-thumbnail-cache.vala`
- Modify: `meson.build`, `tests/test-main.vala`

**Interfaces:**
- Produces: `class ThumbnailCache : Object`:
  - constants `THUMB_WIDTH = 256`, `THUMB_HEIGHT = 144`
  - `string cache_dir { get; construct; }`; `ThumbnailCache (string? cache_dir = null)` (default `Path.build_filename (Environment.get_user_cache_dir (), "wallpaper-picker", "thumbs")`)
  - `static string cache_key (string path, int64 mtime, int64 size, int width = THUMB_WIDTH, int height = THUMB_HEIGHT)` — lowercase hex SHA256 of `path|mtime|size|width|height`
  - `string? cache_file_for (string path)` — `null` if stat fails
  - `string? ensure_thumbnail (string path, bool is_video)` — returns cache path or `null`; callable from worker threads; removes temp files on failure
  - `static bool scale_cover (string src_path, string dest_path, int width, int height)` — write PNG atomically (tmp in same dir + rename), no leftover tmp on failure
  - `static bool extract_video_frame (string src_path, string dest_path, int width, int height, int seconds = 1)` — runs ffmpeg argv (blocking, worker thread only), tmp + rename, temp removed on failure

- [ ] **Step 1: Write failing tests**

`tests/test-thumbnail-cache.vala` registering:

```vala
Test.add_func ("/thumb/cache-key", () => {
    string k = ThumbnailCache.cache_key ("/a.png", 100, 10);
    assert (k == ThumbnailCache.cache_key ("/a.png", 100, 10));
    assert (k.length == 64);
    assert (k != ThumbnailCache.cache_key ("/a.png", 101, 10));
    assert (k != ThumbnailCache.cache_key ("/a.png", 100, 11));
    assert (k != ThumbnailCache.cache_key ("/b.png", 100, 10));
    assert (k != ThumbnailCache.cache_key ("/a.png", 100, 10, 128, 72));
});
Test.add_func ("/thumb/image-cover", () => {
    string root = make_temp_dir ();
    string src = Path.build_filename (root, "wide src.png");
    string dest = Path.build_filename (root, "out.png");
    var pb = new GdkPixbuf.Pixbuf (GdkPixbuf.Colorspace.RGB, false, 8, 400, 100);
    pb.fill (0x336699ff);
    assert (pb.save (src, "png"));
    assert (ThumbnailCache.scale_cover (src, dest, 256, 144));
    var outpb = new GdkPixbuf.Pixbuf.from_file (dest);
    assert (outpb.get_width () == 256 && outpb.get_height () == 144);
    remove_tree (root);
});
Test.add_func ("/thumb/failure-cleans-tmp", () => {
    string root = make_temp_dir ();
    string cache_dir = Path.build_filename (root, "thumbs");
    var cache = new ThumbnailCache (cache_dir);
    string bad = Path.build_filename (root, "broken.png");
    write_file (bad, "not an image");
    assert (cache.ensure_thumbnail (bad, false) == null);
    if (FileUtils.test (cache_dir, FileTest.IS_DIR)) {
        var dir = Dir.open (cache_dir);
        string? name;
        while ((name = dir.read_name ()) != null) assert (!name.contains (".tmp"));
    }
    remove_tree (root);
});
Test.add_func ("/thumb/video-frame", () => {
    string root = make_temp_dir ();
    string vdir = Path.build_filename (root, "dir with space");
    DirUtils.create_with_parents (vdir, 0755);
    string mp4 = Path.build_filename (vdir, "测试 clip.mp4");
    try {
        var proc = new Gio.Subprocess (Gio.SubprocessFlags.NONE, "ffmpeg", "-v", "error", "-f", "lavfi",
            "-i", "testsrc=size=320x240:rate=10:duration=2", "-c:v", "mpeg4", "-pix_fmt", "yuv420p", "-y", mp4);
        assert (proc.wait_check (null));
    } catch (Error e) {
        assert_not_reached ();
    }
    var cache = new ThumbnailCache (Path.build_filename (root, "thumbs"));
    string? thumb = cache.ensure_thumbnail (mp4, true);
    assert (thumb != null);
    var pb = new GdkPixbuf.Pixbuf.from_file (thumb);
    assert (pb.get_width () == 256 && pb.get_height () == 144);
    assert (cache.ensure_thumbnail (mp4, true) == thumb);
    remove_tree (root);
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nix develop -c ninja -C build && nix develop -c meson test -C build`
Expected: build fails (ThumbnailCache missing).

- [ ] **Step 3: Implement ThumbnailCache**

`cache_key` uses `GLib.Checksum.compute_for_string (ChecksumType.SHA256, ...)`. `cache_file_for` queries `Gio.File` `standard::size,time::modified` and builds `Path.build_filename (cache_dir, cache_key (...) + ".png")`. `scale_cover`: `GdkPixbuf.Pixbuf.get_file_info`, compute scale factor `max (width/w, height/h)`, load with `new_from_file_at_scale (src, sw, sh, true)` (never upscaling below target: clamp sw/sh to at least width/height), crop centered via `new_subpixbuf`, save `"png"` to `dest + ".tmp"`, then rename to `dest`; on any failure delete tmp and return false. `extract_video_frame`: build argv `ffmpeg -v error -ss <seconds> -i <src> -frames:v 1 -vf scale=<w>:<h>:force_original_aspect_ratio=increase,crop=<w>:<h> -y <tmp>` where `<tmp>` is `dest + ".tmp"`; spawn via `new Gio.Subprocess (argv, NONE)`, `wait ()`, check successful and tmp exists and non-empty, rename to dest; remove tmp on failure. `ensure_thumbnail`: compute cache path, return if file exists; verify `FileUtils.test (path, IS_REGULAR)`; for images call `scale_cover`, for videos try `extract_video_frame (...seconds: 1)`, fallback seconds 0; return cache path or null. Add to meson and test-main.

- [ ] **Step 4: Run tests to verify they pass**

Run: `nix develop -c ninja -C build && nix develop -c meson test -C build --print-errorlogs`
Expected: all pass. `/thumb/video-frame` needs `ffmpeg` from the dev shell.

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: add thumbnail cache and generators"
```

---

### Task 5: ProcessStateStore and BackendRunner

**Files:**
- Create: `src/backend/ProcessState.vala`, `src/backend/BackendRunner.vala`, `tests/test-backend-runner.vala`
- Modify: `meson.build`, `tests/test-main.vala`

**Interfaces:**
- Produces:
  - `class TrackedProcess : Object { int pid; string output; string backend_id; string[] argv; }`
  - `class ProcessStateStore : Object { string state_path { get; construct; } ProcessStateStore (string? path = null); Gee.ArrayList<TrackedProcess> load (); bool save (Gee.ArrayList<TrackedProcess> processes); }`
  - `class Invocation : Object { string[] argv; string output; }`
  - `class BackendRunner : Object` with `signal void applied (string backend_name)`, `signal void failed (string message)`, constructor `BackendRunner (string? state_path = null)`, and static helpers:
    - `static Gee.ArrayList<Invocation>? plan_invocations (string command, string path, string selected_output, Gee.List<string> outputs, out string? error)`
    - `static bool cmdline_matches (string[] recorded, string[] actual)`
    - `static string[]? read_cmdline (int pid)` — reads `/proc/<pid>/cmdline`, NUL-split, last empty element dropped; `null` if unreadable
    - `void apply (string path, Backend backend, string selected_output, Gee.List<string> outputs)` — queues requests; never emits more than one of `applied`/`failed` per request; requests arriving while busy are queued and only the latest pending request is kept (latest wins)

- [ ] **Step 1: Write failing tests**

`tests/test-backend-runner.vala` registering at least:

```vala
Test.add_func ("/runner/plan", () => {
    var outs = new Gee.ArrayList<string> ();
    outs.add ("DP-1"); outs.add ("eDP-1");
    string? err;
    var inv = BackendRunner.plan_invocations ("swaybg -o {output} -i {path}", "/w/a b.png", "all", outs, out err);
    assert (inv != null && inv.size == 2);
    assert (inv.get (0).output == "DP-1" && inv.get (0).argv[2] == "DP-1" && inv.get (0).argv[4] == "/w/a b.png");
    assert (inv.get (1).output == "eDP-1" && inv.get (1).argv[2] == "eDP-1");
    inv = BackendRunner.plan_invocations ("swaybg -o {output} -i {path}", "/w/a b.png", "DP-1", outs, out err);
    assert (inv != null && inv.size == 1 && inv.get (0).argv[2] == "DP-1");
    inv = BackendRunner.plan_invocations ("swaybg -i {path}", "/w/a.png", "all", outs, out err);
    assert (inv != null && inv.size == 1 && inv.get (0).output == "" && inv.get (0).argv[2] == "/w/a.png");
    inv = BackendRunner.plan_invocations ("swaybg -i {path}", "/w/a.png", "DP-1", outs, out err);
    assert (inv == null && err != null && err.contains ("{output}"));
    var empty = new Gee.ArrayList<string> ();
    inv = BackendRunner.plan_invocations ("swaybg -i {path}", "/w/a.png", "all", empty, out err);
    assert (inv == null && err != null && err.contains ("未找到可用显示器"));
});
Test.add_func ("/runner/cmdline-matches", () => {
    assert (BackendRunner.cmdline_matches ({"a", "b"}, {"a", "b"}));
    assert (!BackendRunner.cmdline_matches ({"a", "b"}, {"a"}));
    assert (!BackendRunner.cmdline_matches ({"a", "b"}, {"a", "c"}));
    assert (BackendRunner.read_cmdline (99999999) == null);
});
Test.add_func ("/runner/state-roundtrip", () => {
    string root = make_temp_dir ();
    string path = Path.build_filename (root, "state.json");
    var store = new ProcessStateStore (path);
    assert (store.load ().is_empty);
    var list = new Gee.ArrayList<TrackedProcess> ();
    list.add (new TrackedProcess () { pid = 1234, output = "DP-1", backend_id = "swaybg", argv = {"swaybg", "-i", "/a b.png"} });
    assert (store.save (list));
    var loaded = new ProcessStateStore (path).load ();
    assert (loaded.size == 1 && loaded.get (0).pid == 1234 && loaded.get (0).argv[2] == "/a b.png");
    write_file (path, "{oops");
    assert (new ProcessStateStore (path).load ().is_empty);
    remove_tree (root);
});
Test.add_func ("/runner/oneshot", () => { /* MainLoop + 5s timeout guard; success emits applied("test"); failure command `sh -c "echo boom >&2; exit 7" {path}` emits failed containing "boom" */ });
Test.add_func ("/runner/persistent-replace", () => { /* seed state.json with pid=Posix.getpid() and argv={"not-our-cmdline"}; apply persistent `sh -c "exec sleep 30" {path}`, wait applied; assert state has 1 process, pid != own pid and alive; apply oneshot; wait applied; assert old pid dead, state empty, no failed signal */ });
Test.add_func ("/runner/rapid-apply", () => { /* while a persistent apply is starting, issue two more apply calls; wait for quiescence; assert only the last request's process remains alive in state.json and earlier ones are dead */ });
```

All MainLoop waits must install a `Timeout.add_seconds (5, ...)` guard and `assert` the expected signal fired.

- [ ] **Step 2: Run tests to verify they fail**

Run: `nix develop -c ninja -C build && nix develop -c meson test -C build`
Expected: build fails (missing BackendRunner/ProcessStateStore).

- [ ] **Step 3: Implement ProcessStateStore and BackendRunner**

`ProcessStateStore` JSON: `{"processes":[{"pid":1234,"output":"DP-1","backend_id":"swaybg","argv":[...]}]}`; corrupt/missing → empty list; save atomically (`File.replace_contents`, create parent dirs). Default paths use `Environment.get_user_cache_dir ()`.

`plan_invocations`: parse the template with `CommandTemplate.expand`; `outputs.is_empty` → error `"未找到可用显示器"`; single output + no `CommandTemplate.has_output` → error `"当前后端未使用 {output}，无法指定显示器"`; `all` + has_output → one invocation per output; `all` without `{output}` → one invocation with `output = ""` and `output = null` passed to expand; single output → one invocation with that output.

`apply` flow (all async callbacks on the main loop, no blocking waits):
1. If busy, replace `pending` (latest wins) and return. Otherwise mark busy.
2. `plan_invocations`; on error emit `failed` and finish request.
3. Terminate tracked processes (in-memory + loaded from state): for each, read cmdline; if `cmdline_matches`, send `Posix.kill (pid, Posix.SIGTERM)`, add to `stopping` pid set, remove from tracked list; else just drop. Send SIGTERM, poll every 100 ms via `Timeout.add (100, ...)` up to 2 s; survivors get `Posix.kill (pid, Posix.SIGKILL)`. Save updated state. Then spawn new invocations.
4. Oneshot: spawn sequentially via `Gio.SubprocessLauncher` (`Gio.SubprocessFlags.STDOUT_PIPE | STDERR_PIPE`, `spawnv`); use `communicate_utf8_async` + `end`; non-zero exit (`!proc.get_successful ()`) → emit `failed` with output name (if any), exit status and first non-empty stderr line and stop; all success → emit `applied (backend.name)`.
5. Persistent: for each invocation spawn with pipes; `pid = int.parse (proc.get_identifier ())`; add `TrackedProcess` (output, backend_id, argv), save state; call `communicate_utf8_async` in background; when it completes, remove from tracked, save state, and if pid not in `stopping` emit `failed` (`"后端已退出（<output>）：<stderr first line>"`; omit parens when output empty). After spawning all invocations emit `applied (backend.name)`.
6. Spawn error (`Error`) → emit `failed ("无法启动后端 <name>：<message>")`.
7. Finish request: clear busy, clear stopping set, and if `pending` exists start it (without emitting for the superseded request).

- [ ] **Step 4: Run tests to verify they pass**

Run: `nix develop -c ninja -C build && nix develop -c meson test -C build --print-errorlogs`
Expected: all pass; cleanup leftover `sleep` processes in tests with `Posix.kill`.

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: add backend runner with persistent process tracking"
```

---

### Task 6: UI foundation — SettingsDialog, BackendEditorDialog, minimal app shell

**Files:**
- Create: `src/ui/BackendEditorDialog.vala`, `src/ui/SettingsDialog.vala`, `src/ui/AppWindow.vala`, `src/main.vala`
- Modify: `meson.build` (add `gtk_dep = dependency('gtk4')`, `adw_dep = dependency('libadwaita-1')`, app executable)

**Interfaces:**
- `class BackendEditorDialog : Adw.Dialog { signal void saved (Backend backend); BackendEditorDialog (Backend? existing = null); }` — draft clone; if `existing == null` draft has `id = Backend.new_id ()`; Save assigns name/command/mode onto draft, emits `saved (draft)`, closes.
- `class SettingsDialog : Adw.PreferencesDialog { signal void changed (bool directories_changed); SettingsDialog (Config config, ConfigStore store); }`
- `class AppWindow : Adw.ApplicationWindow { AppWindow (Adw.Application app, ConfigStore store, Config config); void show_toast (string message); }` (Task 6 version is a minimal shell: header with settings button, content `Adw.StatusPage` title "壁纸" description "在设置中添加壁纸目录". Task 7 replaces its content.)
- `App : Adw.Application` in `src/main.vala` with `application_id = "com.paxseeker.WallpaperPicker"`; on activate creates `ConfigStore`, loads config, creates and presents `AppWindow`, and if `store.last_load_failed` calls `window.show_toast ("配置文件损坏，已使用默认配置")`.

- [ ] **Step 1: Write the settings UI**

`BackendEditorDialog`: `Adw.ToolbarView` with `Adw.HeaderBar` (title "添加后端"/"编辑后端", start Cancel button, end Save button `add_css_class ("suggested-action")`), content `Adw.PreferencesPage` → `Adw.PreferencesGroup` containing `Adw.EntryRow name_row` (title "名称"), `Adw.EntryRow command_row` (title "命令模板"), `Adw.ComboRow mode_row` (title "类型", `Gtk.StringList` `{"执行一次", "常驻进程"}`), and a wrapping error `Gtk.Label` (`add_css_class ("error")`, hidden when empty). Command row tooltip/subtitle hint: use a second description label below the group: "使用 {path} 表示壁纸路径（必填）；可选 {output} 表示显示器，例如 swaybg -o {output} -i {path}". On any change run validation: name stripped non-empty, `CommandTemplate.validate (command, out err)`; Save sensitive only when valid; on invalid show the specific error (name empty → "名称不能为空"). Save: update draft fields, emit `saved`, `close ()`. `present (parent)` is called by SettingsDialog.

`SettingsDialog`: `Adw.PreferencesDialog` title "设置" with one `Adw.PreferencesPage` and three `Adw.PreferencesGroup`s:

- "静态壁纸目录" and "视频壁纸目录": for each path in the respective `Gee.ArrayList<string>` add an `Adw.ActionRow` with title = path, subtitle "目录不存在或不可读" when `!FileUtils.test (path, FileTest.IS_DIR)` or `!FileUtils.test (path, FileTest.IS_READABLE)`, suffix delete button (icon `user-trash-symbolic`, `add_css_class ("flat")`). Last row is an activatable `Adw.ActionRow` titled "添加静态壁纸目录" / "添加视频壁纸目录" with a `list-add-symbolic` prefix; activated opens `Gtk.FileDialog.select_folder` (async, parent = this dialog); on chosen folder append path when not already present, save config, rebuild that group, emit `changed (true)`.
- "后端": rows show name as title, command as subtitle, suffix `Gtk.Label` badge (text "执行一次"/"常驻进程", css `caption` + `dim-label`), prefix `Gtk.CheckButton` (active when `config.active_backend == backend.id`, toggled(true) → `config.set_active_backend (backend.id)`, save, rebuild, emit `changed (false)`), edit button (icon `document-edit-symbolic`) opens `BackendEditorDialog (backend)` and on `saved` copies name/command/mode into that backend (id unchanged), saves, rebuilds, emits `changed (false)`; delete button (`user-trash-symbolic`) calls `config.remove_backend (backend.id)`, saves, rebuilds, emits `changed (false)`. Last row "添加后端" opens `BackendEditorDialog (null)`; on `saved` calls `config.add_backend (draft)` and if `config.active_backend == null` sets it to `draft.id`, saves, rebuilds, emits `changed (false)`. When backends empty, set group description "还没有后端，点击下方添加".

Rebuild helper clears a group's children with `while ((child = group.get_first_child ()) != null) group.remove (child);` then re-adds rows; ignore `store.save` failure by logging `printerr`.

- [ ] **Step 2: Write minimal app shell**

`AppWindow` for this task: `Adw.ToastOverlay` → `Adw.ToolbarView` with `Adw.HeaderBar` (title "壁纸", end settings button icon `emblem-system-symbolic` tooltip "设置"), content `Adw.StatusPage` (icon `preferences-desktop-wallpaper-symbolic` fallback ok, title "壁纸", description "在设置中添加壁纸目录"). Settings button opens `new SettingsDialog (config, store).present (this)`. `set_default_size (1100, 750); set_size_request (640, 420);`. `show_toast` adds `new Adw.Toast (message)` to the `Adw.ToastOverlay`.

`src/main.vala` implements `App : Adw.Application` and `int main (string[] args) { return new App ().run (args); }`.

Update `meson.build`: add gtk/adw deps; `app_sources = files('src/main.vala', 'src/ui/BackendEditorDialog.vala', 'src/ui/SettingsDialog.vala', 'src/ui/AppWindow.vala')`; `executable('wallpaper-picker', app_sources + core_sources, dependencies: core_deps + [gtk_dep, adw_dep])`.

- [ ] **Step 3: Build and verify manually**

Run: `nix develop -c ninja -C build`
Expected: build succeeds. Manual check with an isolated config dir: `XDG_CONFIG_HOME=/tmp/wp-config XDG_CACHE_HOME=/tmp/wp-cache nix develop -c ./build/wallpaper-picker`:
- Open settings; add one static dir and one video dir; add/edit/delete backends; toggle active backend; check `/tmp/wp-config/wallpaper-picker/config.json` updates each change and persists after restarting the app.
- Invalid backend (empty name, command without `{path}`, unbalanced quote) keeps Save disabled and shows the error text.

- [ ] **Step 4: Commit**

```bash
git add -A && git commit -m "feat: add app shell and settings dialogs"
```

---

### Task 7: Main window — tabs, thumbnail wall, output selector, apply flow

**Files:**
- Create: `src/backend/Outputs.vala`, `src/ui/WallpaperTile.vala`
- Modify: `src/ui/AppWindow.vala`, `src/ui/SettingsDialog.vala` (only if signal wiring needs it), `src/main.vala`, `meson.build`
- No new unit tests; core logic is already tested in Tasks 1–5.

**Interfaces:**
- `class Outputs : Object { static Gee.ArrayList<string> list_outputs (); }` — `Gdk.Display.get_default ()`; iterate `get_monitors ()`; name = `Gdk.Monitor.get_connector ()`, fallback `get_description ()`, fallback `"输出 %u"`; skip empty/duplicate; empty list when no display.
- `class WallpaperTile : Gtk.Box { signal void activated (WallpaperItem item); WallpaperItem item { get; construct; } WallpaperTile (WallpaperItem item); void set_thumbnail (string? thumb_path); void set_current (bool current); }`

- [ ] **Step 1: Implement Outputs and WallpaperTile**

`Outputs.list_outputs` as above. Add `src/backend/Outputs.vala` to `app_sources` only (tests stay GTK-free).

`WallpaperTile`: vertical box spacing 6; a `Gtk.Overlay` containing a `Gtk.Picture` (`set_content_fit (Gtk.ContentFit.COVER)`, `set_size_request (220, 124)`, css class `thumb`), a centered placeholder `Gtk.Image` (`image-x-generic-symbolic`, hidden after `set_thumbnail` receives a non-null readable path), and for `item.kind == KIND_VIDEO` a bottom-right "▶" `Gtk.Label` (css `osd` + `caption`); below the overlay an ellipsized `Gtk.Label` (`item.display_name`, `Pango.EllipsizeMode.END`, `max_width_chars = 24`). Root tooltip = `item.path`; root css class `tile`; add `Gtk.GestureClick` whose `released` emits `activated (item)`. `set_thumbnail (null)` leaves the placeholder visible; `set_thumbnail (path)` calls `picture.set_filename (path)` and hides the placeholder. `set_current (bool)` toggles css class `current` on the root.

- [ ] **Step 2: Implement AppWindow main wall**

Fields: `Config config`, `ConfigStore store`, `BackendRunner runner`, `ThumbnailCache thumbnails`, `Gee.ArrayList<string> outputs`, `Adw.ToastOverlay toast_overlay`, `Adw.ViewStack view_stack`, `Gtk.DropDown output_dropdown`, `Gtk.Spinner spinner`, `Gtk.Label backend_label`, `string current_path = ""`, `string pending_path = ""`, `int scan_generation = 0`, `bool updating_outputs = false`, `ThreadPool<ThumbJob> thumb_pool`, and per-kind view state for `KIND_STATIC` / `KIND_VIDEO`: `Gtk.Stack page_stack`, `Gtk.FlowBox flow`, `Gee.HashMap<string, WallpaperTile> tiles`, `Adw.StatusPage no_dirs_page`, `Adw.StatusPage no_items_page`, `Gtk.ScrolledWindow scroll`.

Layout:
- `Adw.ToolbarView` top bar `Adw.HeaderBar`: pack_start `add_button` (icon `folder-new-symbolic`, tooltip "添加壁纸目录") and `output_dropdown`; title widget `Adw.ViewSwitcher` bound to `view_stack` (`set_policy (Adw.ViewSwitcherPolicy.WIDE)`); pack_end `settings_button` (icon `emblem-system-symbolic`), `spinner` (invisible unless scanning), `backend_label` (css `dim-label`, ellipsized).
- `Adw.ViewStack view_stack` with two pages named `KIND_STATIC` / `KIND_VIDEO`, titles "静态壁纸" / "视频壁纸", icons `image-x-generic-symbolic` / `video-x-generic-symbolic`. Each page is a `Gtk.Stack` (`page_stack`) with children: `"grid"` = `Gtk.ScrolledWindow` (hscrollbar policy NEVER) wrapping the `Gtk.FlowBox` (`set_homogeneous (true)`, `set_selection_mode (Gtk.SelectionMode.NONE)`, row/column spacing 12, margins 16, min children per line 1, max 16, `set_valign (Gtk.Align.START)`), `"no_dirs"` = `Adw.StatusPage` title "还没有静态壁纸目录"/"还没有视频壁纸目录" with pill suggested-action button "添加静态壁纸目录"/"添加视频壁纸目录" calling `add_directory (kind)`, `"no_items"` = `Adw.StatusPage` title "静态壁纸目录里没有找到图片"/"视频壁纸目录里没有找到视频" with button "打开设置" calling `open_settings ()`.
- Root: `toast_overlay.set_child (toolbar_view)`; `set_content (toast_overlay)`. Install CSS via `Gtk.CssProvider.load_from_string` + `Gtk.StyleContext.add_provider_for_display` with: `.tile { padding: 6px; border-radius: 12px; } .tile:hover { background: alpha(currentColor, 0.08); } .tile.current { background: alpha(@accent_bg_color, 0.28); } .thumb { border-radius: 8px; background: alpha(currentColor, 0.06); }`.

Behavior:
- `add_directory (string kind)`: `Gtk.FileDialog` select_folder async; on chosen path: target list = `config.static_directories` or `config.video_directories`; if not contained append, `store.save (config)`, `rescan ()`.
- Header `add_button` click → `add_directory (view_stack.get_visible_child_name () == KIND_VIDEO ? KIND_VIDEO : KIND_STATIC)`.
- `open_settings ()`: creates `SettingsDialog (config, store)`, connects `changed ((dirs) => { update_backend_label (); refresh_outputs (); if (dirs) rescan (); })`, `present (this)`.
- `update_backend_label ()`: active backend → `"后端：" + active.name`, else `"未选择后端"`.
- `refresh_outputs ()`: `outputs = Outputs.list_outputs ()`; rebuild `Gtk.StringList` `["全部显示器"] + outputs`; if `config.selected_output != "all" && !outputs.contains (config.selected_output)` set it to `"all"` and `store.save (config)`; set selected index with `updating_outputs = true` guard; connect `notify::selected`: when not guarded, map index 0 → `"all"`, index i → `outputs[i-1]`, store in config, save. Call on window `map` and on `Gdk.Display.get_default ().get_monitors ()`'s `items-changed` signal.
- `rescan ()`: `int gen = ++scan_generation;` clear each category's tiles and flow children (`flow.remove_all ()` available in GTK 4.12+; otherwise remove children in a loop); spinner visible; spawn a background `Thread` that calls `LibraryScanner.scan (config.static_directories, config.video_directories)` and on `Idle.add` checks `gen == scan_generation`, then populates: for each category, if dirs empty → show `"no_dirs"`, else if items empty → show `"no_items"`, else show `"grid"`; create `WallpaperTile` per item, insert into `flow` and `tiles` map, and enqueue thumbnails. Hide spinner in the Idle callback.
- Thumbnail jobs: `private class ThumbJob : Object { WallpaperItem item; int generation; }` and `new ThreadPool<ThumbJob>.with_owned_data ((job) => { string? t = thumbnails.ensure_thumbnail (job.item.path, job.item.kind == KIND_VIDEO); Idle.add (() => { if (job.generation == scan_generation) { var tile = tiles_for (job.item.kind).tiles.get (job.item.path); if (tile != null) { tile.set_thumbnail (t); } } return false; }); }, 2, false)`; only enqueue when generation matches.
- Tile activated → `apply_item (item)`: backend = `config.get_active_backend ()`; if null → `show_toast ("请先在设置中添加后端")`; else `pending_path = item.path; runner.apply (item.path, backend, config.selected_output, outputs);`.
- Runner wiring: `runner.applied.connect ((name) => { if (pending_path != "") set_current_tile (pending_path); show_toast ("已应用：" + name); });` `runner.failed.connect ((msg) => show_toast (msg));` `set_current_tile (path)` sets `current_path = path` and updates `set_current` on all tiles in both categories.
- `open_settings` button in header and `no_items` pages.
- Note: `ThreadPool` callback with `Idle.add` may outlive a window; acceptable for this app. Do not add a spinner per tile.

- [ ] **Step 3: Build**

Run: `nix develop -c ninja -C build`
Expected: build succeeds.

- [ ] **Step 4: Manual verification under niri**

Run `XDG_CONFIG_HOME=/tmp/wp-config XDG_CACHE_HOME=/tmp/wp-cache nix develop -c ./build/wallpaper-picker` (or real config) and verify:
- Add `~/Pictures/wallpapers` as static dir and `~/Pictures/wallpapers/video` as video dir (via header button or settings); two tabs show thumbnails; static tab shows no videos and video tab no images; video tiles show ▶ badge; first load generates thumbnails (spinner visible), second run loads from `/tmp/wp-cache/wallpaper-picker/thumbs/` quickly; `/tmp/wp-config/wallpaper-picker/config.json` contains both lists.
- Applying with `wallpaper daemon` on single output `eDP-1` and on `DP-1`, then `all`; applying with `swaybg` (persistent) — old persistent process is gone (`pgrep -a swaybg` shows only the new one); toasts appear; failed backend command (e.g. command `sh -c "echo boom >&2; exit 1" {path}`, oneshot) shows error toast; template without `{output}` + single output shows the `{output}` toast; deleting all backends then clicking a tile shows "请先在设置中添加后端".
- Resize window and confirm FlowBox reflows; empty states appear when a category has no directories or an empty directory.
- Close app and verify a persistent backend it started (e.g. `swaybg`) is still running; reopen and apply another wallpaper — old process is killed via state.json; `pgrep` shows no duplicates.

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: add thumbnail wall, output selector and apply flow"
```

---

### Task 8: Packaging, README, final acceptance

**Files:**
- Create: `README.md`
- Modify: `flake.nix` if needed for packaging (`doCheck = false` if the sandbox cannot run process/ffmpeg tests)

- [ ] **Step 1: Verify flake package builds**

Run: `nix build .#` (or `nix build .#default`)
Expected: `result/bin/wallpaper-picker` exists. Solve Nix build issues within the existing derivation (inputs already listed in Task 1); tests run via `nix-shell`, not in the sandboxed build. (Deferred/skipped if offline: user instructed not to run `nix build` due network issues; verify later when network is available.)

- [ ] **Step 2: Write README.md (Chinese, concise)**

Cover: what it does (local static/video thumbnail wall, Vala + GTK4 + libadwaita), requirements (NixOS/niri/Wayland, `ffmpeg` for video thumbnails), development (`nix-shell`, meson/ninja/test commands, GSettings schema shellHook and `unset LD_LIBRARY_PATH` note), usage (tabs, add dirs, output selector, click to apply, settings, backend editor), config/state/cache file paths, backend command template docs (`{path}` required, `{output}` optional, no shell, per-output rules table, presets), persistent process behavior (killed before next apply, kept on app exit, state.json verified via `/proc/<pid>/cmdline`), limitations (only static/video categories; custom categories/scripts are future work per spec §12), manual acceptance checklist.

- [ ] **Step 3: Final regression run**

Run: `nix develop -c meson test -C build --print-errorlogs && nix develop -c ninja -C build`
Expected: all unit tests pass and binary builds. Run the manual acceptance checklist from Task 7 / spec §9.2 once more on the final binary.

- [ ] **Step 4: Commit**

```bash
git add -A && git commit -m "docs: add README and finalize packaging"
```
