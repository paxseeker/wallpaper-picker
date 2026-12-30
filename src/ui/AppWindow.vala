namespace WallpaperPicker {

public class AppWindow : Adw.ApplicationWindow {
    private class ThumbJob : Object {
        public WallpaperItem item;
        public int generation = 0;
    }

    private class CategoryView : Object {
        public string kind = "";
        public Gtk.Stack page_stack;
        public Gtk.FlowBox flow;
        public Gee.HashMap<string, WallpaperTile> tiles = new Gee.HashMap<string, WallpaperTile> ();
        public Adw.StatusPage no_dirs_page;
        public Adw.StatusPage no_items_page;
        public Gtk.ScrolledWindow scroll;
    }

    private Config config;
    private ConfigStore store;
    private BackendRunner runner;
    private ThumbnailCache thumbnails;
    private Gee.ArrayList<string> outputs = new Gee.ArrayList<string> ();
    private Adw.ToastOverlay toast_overlay;
    private Adw.ViewStack view_stack;
    private Gtk.DropDown output_dropdown;
    private Gtk.Spinner spinner;
    private Gtk.Label backend_label;
    private string current_path = "";
    private int scan_generation = 0;
    private bool updating_outputs = false;
    private ThreadPool<ThumbJob>? thumb_pool = null;
    private Gee.HashMap<string, CategoryView> categories = new Gee.HashMap<string, CategoryView> ();
    private static bool css_installed = false;

    public AppWindow (Adw.Application app, ConfigStore store, Config config) {
        Object (application: app);
        this.store = store;
        this.config = config;

        set_title ("壁纸");
        set_icon_name ("com.paxseeker.WallpaperPicker");
        set_default_size (1100, 750);
        set_size_request (640, 420);

        runner = new BackendRunner ();
        thumbnails = new ThumbnailCache ();

        install_css ();
        build_ui ();
        connect_runner ();
        setup_thumbnail_pool ();

        update_backend_label ();
        refresh_outputs ();
        rescan ();

        map.connect (() => {
            refresh_outputs ();
        });
        var display = Gdk.Display.get_default ();
        if (display != null) {
            var monitors = display.get_monitors ();
            if (monitors != null) {
                monitors.items_changed.connect ((position, removed, added) => {
                    refresh_outputs ();
                });
            }
        }
    }

    private static void install_css () {
        if (css_installed) {
            return;
        }
        var display = Gdk.Display.get_default ();
        if (display == null) {
            return;
        }
        var provider = new Gtk.CssProvider ();
        provider.load_from_string (
            ".tile { padding: 6px; border-radius: 12px; } " +
            ".tile:hover { background: alpha(currentColor, 0.08); } " +
            ".tile.current { background: alpha(@accent_bg_color, 0.28); } " +
            ".thumb { border-radius: 8px; background: alpha(currentColor, 0.06); }");
        Gtk.StyleContext.add_provider_for_display (
            display, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        css_installed = true;
    }

    private void build_ui () {
        toast_overlay = new Adw.ToastOverlay ();
        var toolbar_view = new Adw.ToolbarView ();
        var header = new Adw.HeaderBar ();

        var add_button = new Gtk.Button.from_icon_name ("folder-new-symbolic");
        add_button.set_tooltip_text ("添加壁纸目录");
        add_button.clicked.connect (() => {
            string kind = view_stack.get_visible_child_name () == KIND_VIDEO
                ? KIND_VIDEO : KIND_STATIC;
            add_directory (kind);
        });
        header.pack_start (add_button);

        string[] initial_outputs = {"全部显示器"};
        output_dropdown = new Gtk.DropDown (new Gtk.StringList (initial_outputs), null);
        output_dropdown.set_tooltip_text ("显示器");
        output_dropdown.notify["selected"].connect (() => {
            on_output_selected ();
        });
        header.pack_start (output_dropdown);

        view_stack = new Adw.ViewStack ();
        var switcher = new Adw.ViewSwitcher ();
        switcher.set_stack (view_stack);
        switcher.set_policy (Adw.ViewSwitcherPolicy.WIDE);
        header.set_title_widget (switcher);

        var settings_button = new Gtk.Button.from_icon_name ("emblem-system-symbolic");
        settings_button.set_tooltip_text ("设置");
        settings_button.clicked.connect (() => {
            open_settings ();
        });
        header.pack_end (settings_button);

        spinner = new Gtk.Spinner ();
        spinner.set_visible (false);
        spinner.set_valign (Gtk.Align.CENTER);
        header.pack_end (spinner);

        backend_label = new Gtk.Label ("未选择后端");
        backend_label.add_css_class ("dim-label");
        backend_label.set_ellipsize (Pango.EllipsizeMode.END);
        backend_label.set_max_width_chars (18);
        header.pack_end (backend_label);

        toolbar_view.add_top_bar (header);
        toolbar_view.set_content (view_stack);

        add_category_page (KIND_STATIC, "静态壁纸", "image-x-generic-symbolic",
            "还没有静态壁纸目录", "添加静态壁纸目录",
            "静态壁纸目录里没有找到图片");
        add_category_page (KIND_VIDEO, "视频壁纸", "video-x-generic-symbolic",
            "还没有视频壁纸目录", "添加视频壁纸目录",
            "视频壁纸目录里没有找到视频");

        view_stack.notify["visible-child-name"].connect (() => {
            update_backend_label ();
        });

        toast_overlay.set_child (toolbar_view);
        set_content (toast_overlay);
    }

    private CategoryView add_category_page (string kind, string title, string icon_name,
                                            string no_dirs_title, string add_button_label,
                                            string no_items_title) {
        var category = new CategoryView ();
        category.kind = kind;
        category.page_stack = new Gtk.Stack ();

        category.scroll = new Gtk.ScrolledWindow ();
        category.scroll.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        category.scroll.set_vexpand (true);

        category.flow = new Gtk.FlowBox ();
        category.flow.set_homogeneous (true);
        category.flow.set_selection_mode (Gtk.SelectionMode.NONE);
        category.flow.set_row_spacing (12);
        category.flow.set_column_spacing (12);
        category.flow.set_margin_top (16);
        category.flow.set_margin_bottom (16);
        category.flow.set_margin_start (16);
        category.flow.set_margin_end (16);
        category.flow.set_min_children_per_line (1);
        category.flow.set_max_children_per_line (16);
        category.flow.set_valign (Gtk.Align.START);
        category.scroll.set_child (category.flow);

        category.no_dirs_page = new Adw.StatusPage ();
        category.no_dirs_page.set_icon_name (icon_name);
        category.no_dirs_page.set_title (no_dirs_title);
        var add_button = new Gtk.Button.with_label (add_button_label);
        add_button.add_css_class ("pill");
        add_button.add_css_class ("suggested-action");
        add_button.set_halign (Gtk.Align.CENTER);
        add_button.clicked.connect (() => {
            add_directory (kind);
        });
        category.no_dirs_page.set_child (add_button);

        category.no_items_page = new Adw.StatusPage ();
        category.no_items_page.set_icon_name (icon_name);
        category.no_items_page.set_title (no_items_title);
        var open_settings_button = new Gtk.Button.with_label ("打开设置");
        open_settings_button.set_halign (Gtk.Align.CENTER);
        open_settings_button.clicked.connect (() => {
            open_settings ();
        });
        category.no_items_page.set_child (open_settings_button);

        category.page_stack.add_named (category.scroll, "grid");
        category.page_stack.add_named (category.no_dirs_page, "no_dirs");
        category.page_stack.add_named (category.no_items_page, "no_items");

        view_stack.add_titled_with_icon (category.page_stack, kind, title, icon_name);
        categories.set (kind, category);
        return category;
    }

    private void connect_runner () {
        runner.applied.connect ((path, name) => {
            set_current_tile (path);
            show_toast ("已应用：" + name);
        });
        runner.failed.connect ((path, message) => {
            show_toast (message);
        });
        runner.warning.connect ((message) => {
            show_toast (message);
        });
    }

    private void setup_thumbnail_pool () {
        try {
            thumb_pool = new ThreadPool<ThumbJob>.with_owned_data ((job) => {
                string? thumb = thumbnails.ensure_thumbnail (
                    job.item.path, job.item.kind == KIND_VIDEO);
                Idle.add (() => {
                    if (job.generation == scan_generation) {
                        var category = categories.get (job.item.kind);
                        if (category != null) {
                            var tile = category.tiles.get (job.item.path);
                            if (tile != null) {
                                tile.set_thumbnail (thumb);
                            }
                        }
                    }
                    return false;
                });
            }, 2, false);
        } catch (ThreadError e) {
            printerr ("无法创建缩略图线程池：%s\n", e.message);
        }
    }

    private void update_backend_label () {
        string kind = view_stack.get_visible_child_name () == KIND_VIDEO
            ? KIND_VIDEO : KIND_STATIC;
        string prefix = kind == KIND_VIDEO ? "视频后端：" : "静态后端：";
        var backend = config.get_backend_for_kind (kind);
        string text = backend != null ? prefix + backend.name : prefix + "未绑定";
        backend_label.set_text (text);
        backend_label.set_tooltip_text (text);
    }

    private static string[] to_strv (Gee.List<string> items) {
        var array = new string[items.size];
        for (int i = 0; i < items.size; i++) {
            array[i] = items.get (i);
        }
        return array;
    }

    private void refresh_outputs () {
        outputs = Outputs.list_outputs ();

        var names = new Gee.ArrayList<string> ();
        names.add ("全部显示器");
        foreach (var output in outputs) {
            names.add (output);
        }

        updating_outputs = true;
        output_dropdown.set_model (new Gtk.StringList (to_strv (names)));

        uint selected_index = 0;
        if (config.selected_output != "all") {
            int index = outputs.index_of (config.selected_output);
            if (index < 0) {
                config.selected_output = "all";
                store.save (config);
            } else {
                selected_index = (uint) (index + 1);
            }
        }
        output_dropdown.set_selected (selected_index);
        updating_outputs = false;
    }

    private void on_output_selected () {
        if (updating_outputs) {
            return;
        }
        uint index = output_dropdown.get_selected ();
        string selected = "all";
        if (index > 0 && index <= outputs.size) {
            selected = outputs.get ((int) (index - 1));
        }
        if (config.selected_output != selected) {
            config.selected_output = selected;
            store.save (config);
        }
    }

    private void add_directory (string kind) {
        var dialog = new Gtk.FileDialog ();
        dialog.set_title (kind == KIND_VIDEO ? "选择视频壁纸目录" : "选择静态壁纸目录");
        dialog.set_modal (true);
        dialog.select_folder.begin (this, null, (obj, res) => {
            try {
                var folder = dialog.select_folder.end (res);
                if (folder == null) {
                    return;
                }
                string? path = folder.get_path ();
                if (path == null || path == "") {
                    return;
                }
                var target = kind == KIND_VIDEO
                    ? config.video_directories : config.static_directories;
                if (target.contains (path)) {
                    return;
                }
                target.add (path);
                store.save (config);
                rescan ();
            } catch (Error e) {
                // 用户取消选择
            }
        });
    }

    private void open_settings () {
        var dialog = new SettingsDialog (config, store, runner);
        dialog.changed.connect ((directories_changed) => {
            update_backend_label ();
            refresh_outputs ();
            if (directories_changed) {
                rescan ();
            }
        });
        dialog.present (this);
    }

    private void rescan () {
        int generation = ++scan_generation;
        foreach (var category in categories.values) {
            category.tiles.clear ();
            category.flow.remove_all ();
        }
        spinner.set_visible (true);
        spinner.start ();

        var static_dirs = new Gee.ArrayList<string> ();
        static_dirs.add_all (config.static_directories);
        var video_dirs = new Gee.ArrayList<string> ();
        video_dirs.add_all (config.video_directories);

        new Thread<void> ("wallpaper-scan", () => {
            var result = LibraryScanner.scan (static_dirs, video_dirs);
            Idle.add (() => {
                if (generation == scan_generation) {
                    populate (result);
                    spinner.stop ();
                    spinner.set_visible (false);
                }
                return false;
            });
        });
    }

    private void populate (ScanResult result) {
        populate_category (categories.get (KIND_STATIC), result.static_items);
        populate_category (categories.get (KIND_VIDEO), result.video_items);
    }

    private void populate_category (CategoryView category, Gee.List<WallpaperItem> items) {
        category.tiles.clear ();
        category.flow.remove_all ();

        var dirs = category.kind == KIND_VIDEO
            ? config.video_directories : config.static_directories;
        if (dirs.size == 0) {
            category.page_stack.set_visible_child_name ("no_dirs");
            return;
        }
        if (items.size == 0) {
            category.page_stack.set_visible_child_name ("no_items");
            return;
        }

        category.page_stack.set_visible_child_name ("grid");
        int generation = scan_generation;
        foreach (var item in items) {
            var tile = new WallpaperTile (item);
            tile.activated.connect ((clicked_item) => {
                apply_item (clicked_item);
            });
            if (item.path == current_path) {
                tile.set_current (true);
            }
            category.tiles.set (item.path, tile);
            category.flow.append (tile);

            var job = new ThumbJob ();
            job.item = item;
            job.generation = generation;
            if (thumb_pool != null) {
                try {
                    thumb_pool.add (job);
                } catch (ThreadError e) {
                    printerr ("无法加入缩略图任务：%s\n", e.message);
                }
            }
        }
    }

    private void apply_item (WallpaperItem item) {
        var backend = config.get_backend_for_kind (item.kind);
        if (backend == null) {
            string type_name = item.kind == KIND_VIDEO ? "视频壁纸" : "静态壁纸";
            show_toast ("请先在设置中为" + type_name + "选择后端");
            return;
        }
        var cleanup_backends = new Gee.ArrayList<Backend> ();
        var seen_ids = new Gee.HashSet<string> ();
        string[] kinds = {KIND_STATIC, KIND_VIDEO};
        foreach (var kind in kinds) {
            var bound = config.get_backend_for_kind (kind);
            if (bound == null || bound.id == backend.id
                || bound.clear_command.strip () == ""
                || seen_ids.contains (bound.id)) {
                continue;
            }
            seen_ids.add (bound.id);
            cleanup_backends.add (bound);
        }
        runner.apply (item.path, backend, config.selected_output, outputs,
            cleanup_backends);
    }

    private void set_current_tile (string path) {
        current_path = path;
        foreach (var category in categories.values) {
            foreach (var tile in category.tiles.values) {
                tile.set_current (tile.item.path == path);
            }
        }
    }

    public void show_toast (string message) {
        toast_overlay.dismiss_all ();
        var toast = new Adw.Toast (message);
        toast.set_use_markup (false);
        toast_overlay.add_toast (toast);
    }
}

}
