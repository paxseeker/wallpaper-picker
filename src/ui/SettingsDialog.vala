namespace WallpaperPicker {

public class SettingsDialog : Adw.PreferencesDialog {
    public signal void changed (bool directories_changed);

    private Config config;
    private ConfigStore store;
    private BackendRunner runner;
    private Adw.PreferencesGroup appearance_group;
    private Adw.PreferencesGroup static_group;
    private Adw.PreferencesGroup video_group;
    private Adw.PreferencesGroup bindings_group;
    private Adw.PreferencesGroup backend_group;
    private Gee.HashMap<string, Gtk.Button> stop_buttons =
        new Gee.HashMap<string, Gtk.Button> ();
    private bool updating_bindings = false;

    public SettingsDialog (Config config, ConfigStore store, BackendRunner runner) {
        this.config = config;
        this.store = store;
        this.runner = runner;
        this.title = "设置";

        runner.stop_completed.connect ((backend_id, success, message) => {
            var button = stop_buttons.get (backend_id);
            if (button != null) {
                button.set_sensitive (true);
            }
            string name = backend_id;
            var backend = find_backend (backend_id);
            if (backend != null) {
                name = backend.name;
            }
            add_toast (new Adw.Toast (success
                ? "已停止后端：" + name : message));
        });

        var page = new Adw.PreferencesPage ();

        appearance_group = new Adw.PreferencesGroup ();
        appearance_group.set_title ("外观");
        static_group = new Adw.PreferencesGroup ();
        static_group.set_title ("静态壁纸目录");
        video_group = new Adw.PreferencesGroup ();
        video_group.set_title ("视频壁纸目录");
        bindings_group = new Adw.PreferencesGroup ();
        bindings_group.set_title ("类型绑定");
        backend_group = new Adw.PreferencesGroup ();
        backend_group.set_title ("后端");

        page.add (appearance_group);
        page.add (static_group);
        page.add (video_group);
        page.add (bindings_group);
        page.add (backend_group);
        this.add (page);

        rebuild_appearance_group ();
        rebuild_static_group ();
        rebuild_video_group ();
        rebuild_bindings_group ();
        rebuild_backend_group ();
    }

    private void rebuild_appearance_group () {
        clear_group (appearance_group);
        var row = new Adw.ComboRow ();
        row.set_title ("主题");
        string[] names = {"跟随系统", "浅色", "深色"};
        row.set_model (new Gtk.StringList (names));
        row.set_selected ((uint) config.theme);
        row.notify["selected"].connect (() => {
            uint selected = row.get_selected ();
            AppTheme theme = AppTheme.SYSTEM;
            if (selected == 1) {
                theme = AppTheme.LIGHT;
            } else if (selected == 2) {
                theme = AppTheme.DARK;
            }
            if (theme == config.theme) {
                return;
            }
            config.theme = theme;
            apply_theme (theme);
            persist ();
        });
        appearance_group.add (row);
    }

    private static void collect_rows (Gtk.Widget widget, Gee.ArrayList<Gtk.Widget> rows) {
        Gtk.Widget? child = widget.get_first_child ();
        while (child != null) {
            Gtk.Widget? next = child.get_next_sibling ();
            if (child is Adw.PreferencesRow) {
                rows.add (child);
            } else {
                collect_rows (child, rows);
            }
            child = next;
        }
    }

    private static void clear_group (Adw.PreferencesGroup group) {
        var rows = new Gee.ArrayList<Gtk.Widget> ();
        collect_rows (group, rows);
        foreach (var row in rows) {
            group.remove (row);
        }
    }

    private static bool is_readable_directory (string path) {
        return FileUtils.test (path, FileTest.IS_DIR)
            && Posix.access (path, Posix.R_OK | Posix.X_OK) == 0;
    }

    private void persist () {
        if (!store.save (config)) {
            printerr ("无法保存设置\n");
        }
    }

    private void rebuild_static_group () {
        rebuild_directory_group (static_group, config.static_directories, KIND_STATIC);
    }

    private void rebuild_video_group () {
        rebuild_directory_group (video_group, config.video_directories, KIND_VIDEO);
    }

    private void rebuild_directory_group (Adw.PreferencesGroup group,
                                          Gee.ArrayList<string> dirs,
                                          string kind) {
        clear_group (group);

        foreach (var dir in dirs) {
            group.add (create_directory_row (dirs, kind, dir));
        }

        var add_row = new Adw.ActionRow ();
        add_row.set_title (kind == KIND_STATIC ? "添加静态壁纸目录" : "添加视频壁纸目录");
        add_row.add_prefix (new Gtk.Image.from_icon_name ("list-add-symbolic"));
        add_row.set_activatable (true);
        add_row.activated.connect (() => {
            choose_directory (dirs, kind);
        });
        group.add (add_row);
    }

    private Adw.ActionRow create_directory_row (Gee.ArrayList<string> dirs,
                                                string kind, string dir_path) {
        var row = new Adw.ActionRow ();
        row.set_title (dir_path);
        if (!is_readable_directory (dir_path)) {
            row.set_subtitle ("目录不存在或不可读");
        }

        var delete_button = new Gtk.Button.from_icon_name ("user-trash-symbolic");
        delete_button.add_css_class ("flat");
        delete_button.set_valign (Gtk.Align.CENTER);
        delete_button.set_tooltip_text ("移除目录");
        delete_button.clicked.connect (() => {
            dirs.remove (dir_path);
            persist ();
            if (kind == KIND_STATIC) {
                rebuild_static_group ();
            } else {
                rebuild_video_group ();
            }
            changed (true);
        });
        row.add_suffix (delete_button);
        return row;
    }

    private void choose_directory (Gee.ArrayList<string> dirs, string kind) {
        var dialog = new Gtk.FileDialog ();
        dialog.set_title (kind == KIND_STATIC ? "选择静态壁纸目录" : "选择视频壁纸目录");
        dialog.set_modal (true);
        Gtk.Window? parent = this.get_root () as Gtk.Window;
        dialog.select_folder.begin (parent, null, (obj, res) => {
            try {
                var folder = dialog.select_folder.end (res);
                if (folder == null) {
                    return;
                }
                string? path = folder.get_path ();
                if (path == null || path == "" || dirs.contains (path)) {
                    return;
                }
                dirs.add (path);
                persist ();
                if (kind == KIND_STATIC) {
                    rebuild_static_group ();
                } else {
                    rebuild_video_group ();
                }
                changed (true);
            } catch (Error e) {
                // 用户取消选择
            }
        });
    }

    private void rebuild_bindings_group () {
        clear_group (bindings_group);
        updating_bindings = true;
        add_binding_row (KIND_STATIC, "静态壁纸后端");
        add_binding_row (KIND_VIDEO, "视频壁纸后端");
        updating_bindings = false;
    }

    private void add_binding_row (string kind, string title) {
        var names = new Gee.ArrayList<string> ();
        names.add ("未绑定");
        foreach (var backend in config.backends) {
            names.add (backend.name);
        }

        string[] model_items = new string[names.size];
        for (int i = 0; i < names.size; i++) {
            model_items[i] = names.get (i);
        }

        var row = new Adw.ComboRow ();
        row.set_title (title);
        row.set_model (new Gtk.StringList (model_items));

        uint selected = 0;
        var bound = config.get_backend_for_kind (kind);
        if (bound != null) {
            for (int i = 0; i < config.backends.size; i++) {
                if (config.backends.get (i).id == bound.id) {
                    selected = (uint) (i + 1);
                    break;
                }
            }
        }
        row.set_selected (selected);

        row.notify["selected"].connect (() => {
            if (updating_bindings) {
                return;
            }
            uint index = row.get_selected ();
            if (index == 0 || index > config.backends.size) {
                config.set_backend_for_kind (kind, null);
            } else {
                config.set_backend_for_kind (kind, config.backends.get ((int) index - 1).id);
            }
            persist ();
            changed (false);
        });

        bindings_group.add (row);
    }

    private Backend? find_backend (string backend_id) {
        foreach (var backend in config.backends) {
            if (backend.id == backend_id) {
                return backend;
            }
        }
        return null;
    }

    private void rebuild_backend_group () {
        clear_group (backend_group);
        stop_buttons.clear ();
        backend_group.set_description (config.backends.size == 0
            ? "还没有后端，点击下方添加"
            : "管理可用于应用壁纸的后端命令");

        foreach (var backend in config.backends) {
            backend_group.add (create_backend_row (backend));
        }

        var add_row = new Adw.ActionRow ();
        add_row.set_title ("添加后端");
        add_row.add_prefix (new Gtk.Image.from_icon_name ("list-add-symbolic"));
        add_row.set_activatable (true);
        add_row.activated.connect (() => {
            var editor = new BackendEditorDialog (null);
            editor.saved.connect ((created) => {
                config.add_backend (created);
                persist ();
                rebuild_backend_group ();
                rebuild_bindings_group ();
                changed (false);
            });
            editor.present (this);
        });
        backend_group.add (add_row);
    }

    private Adw.ActionRow create_backend_row (Backend current) {
        string backend_id = current.id;
        var row = new Adw.ActionRow ();
        row.set_title (current.name);
        row.set_subtitle (current.command);
        row.set_subtitle_lines (1);

        if (current.stop_command.strip () != "") {
            var stop_button = new Gtk.Button.from_icon_name (
                "media-playback-stop-symbolic");
            stop_button.add_css_class ("flat");
            stop_button.set_valign (Gtk.Align.CENTER);
            stop_button.set_tooltip_text ("停止后端");
            stop_button.clicked.connect (() => {
                stop_button.set_sensitive (false);
                var target = find_backend (backend_id);
                string stop_command = target != null ? target.stop_command : "";
                runner.stop_backend (backend_id, stop_command);
            });
            stop_buttons.set (backend_id, stop_button);
            row.add_suffix (stop_button);
        }

        var edit_button = new Gtk.Button.from_icon_name ("document-edit-symbolic");
        edit_button.add_css_class ("flat");
        edit_button.set_valign (Gtk.Align.CENTER);
        edit_button.set_tooltip_text ("编辑");
        edit_button.clicked.connect (() => {
            var editor = new BackendEditorDialog (current);
            editor.saved.connect ((edited) => {
                current.name = edited.name;
                current.command = edited.command;
                current.clear_command = edited.clear_command;
                current.daemon_command = edited.daemon_command;
                current.stop_command = edited.stop_command;
                persist ();
                rebuild_backend_group ();
                rebuild_bindings_group ();
                changed (false);
            });
            editor.present (this);
        });
        row.add_suffix (edit_button);

        var delete_button = new Gtk.Button.from_icon_name ("user-trash-symbolic");
        delete_button.add_css_class ("flat");
        delete_button.set_valign (Gtk.Align.CENTER);
        delete_button.set_tooltip_text ("删除");
        delete_button.clicked.connect (() => {
            config.remove_backend (backend_id);
            persist ();
            rebuild_backend_group ();
            rebuild_bindings_group ();
            changed (false);
        });
        row.add_suffix (delete_button);

        return row;
    }
}

}
