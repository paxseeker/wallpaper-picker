namespace WallpaperPicker {

public class BackendEditorDialog : Adw.Dialog {
    public signal void saved (Backend backend);

    private Backend draft;
    private bool is_new;
    private Adw.EntryRow name_row;
    private Adw.EntryRow command_row;
    private Adw.ComboRow mode_row;
    private Adw.EntryRow clear_row;
    private Adw.EntryRow daemon_row;
    private Adw.EntryRow stop_row;
    private Gtk.Label error_label;
    private Gtk.Button save_button;

    public BackendEditorDialog (Backend? existing = null) {
        is_new = existing == null;
        draft = is_new ? new Backend () : existing.clone ();
        if (is_new) {
            draft.id = Backend.new_id ();
        }

        this.title = is_new ? "添加后端" : "编辑后端";
        this.set_content_width (600);
        this.set_content_height (640);

        var toolbar_view = new Adw.ToolbarView ();

        var header = new Adw.HeaderBar ();
        var cancel_button = new Gtk.Button.with_label ("取消");
        cancel_button.clicked.connect (() => {
            this.close ();
        });
        header.pack_start (cancel_button);

        save_button = new Gtk.Button.with_label ("保存");
        save_button.add_css_class ("suggested-action");
        save_button.clicked.connect (() => {
            this.save ();
        });
        header.pack_end (save_button);
        toolbar_view.add_top_bar (header);

        var page = new Adw.PreferencesPage ();
        var group = new Adw.PreferencesGroup ();
        group.set_title ("后端");
        group.set_description (
            "使用 {path} 表示壁纸路径（必填）；可选 {output} 表示显示器，例如 swaybg -o {output} -i {path}。运行方式只描述命令本身是否持续运行，不是指它创建的 daemon 是否常驻。");

        name_row = new Adw.EntryRow ();
        name_row.set_title ("名称");
        name_row.set_text (draft.name);
        name_row.changed.connect (() => {
            validate (true);
        });
        group.add (name_row);

        command_row = new Adw.EntryRow ();
        command_row.set_title ("命令模板");
        command_row.set_text (draft.command);
        command_row.changed.connect (() => {
            validate (true);
        });
        group.add (command_row);

        mode_row = new Adw.ComboRow ();
        mode_row.set_title ("运行方式");
        string[] mode_names = {"执行后退出", "保持运行"};
        var modes = new Gtk.StringList (mode_names);
        mode_row.set_model (modes);
        mode_row.set_selected (draft.mode == BackendMode.PERSISTENT ? 1 : 0);
        group.add (mode_row);

        page.add (group);

        var lifecycle_group = new Adw.PreferencesGroup ();
        lifecycle_group.set_title ("生命周期命令（可选）");
        lifecycle_group.set_description (
            "清理命令模板：切换壁纸时对其他后端在当前显示器执行，只支持 {output}。\n" +
            "守护命令：填写后应用前检查该进程是否运行，不存在则先启动；留空表示主命令会自行启动后台服务。可直接填程序名或后台启动命令，例如 zpaper、wallpaper daemon --background。\n" +
            "停止命令：由停止按钮执行，例如 pkill -x wallpaper 或 sh -c 'kill $(cat $XDG_RUNTIME_DIR/zpaper.pid)'。\n" +
            "命令按参数解析，不经过 shell；守护命令和停止命令不支持占位符。");

        clear_row = new Adw.EntryRow ();
        clear_row.set_title ("清理命令模板");
        clear_row.set_text (draft.clear_command);
        clear_row.changed.connect (() => {
            validate (true);
        });
        lifecycle_group.add (clear_row);

        daemon_row = new Adw.EntryRow ();
        daemon_row.set_title ("守护命令");
        daemon_row.set_text (draft.daemon_command);
        daemon_row.changed.connect (() => {
            validate (true);
        });
        lifecycle_group.add (daemon_row);

        stop_row = new Adw.EntryRow ();
        stop_row.set_title ("停止命令");
        stop_row.set_text (draft.stop_command);
        stop_row.changed.connect (() => {
            validate (true);
        });
        lifecycle_group.add (stop_row);

        page.add (lifecycle_group);

        var scrolled = new Gtk.ScrolledWindow ();
        scrolled.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_vexpand (true);
        scrolled.set_child (page);
        toolbar_view.set_content (scrolled);

        error_label = new Gtk.Label ("");
        error_label.add_css_class ("error");
        error_label.set_wrap (true);
        error_label.set_margin_top (8);
        error_label.set_margin_bottom (8);
        error_label.set_margin_start (12);
        error_label.set_margin_end (12);
        error_label.set_visible (false);
        toolbar_view.add_bottom_bar (error_label);

        this.set_child (toolbar_view);
        validate (false);
    }

    private void validate (bool show_error) {
        string name = name_row.get_text ().strip ();
        string command = command_row.get_text ();
        string? error = null;
        if (name == "") {
            error = "名称不能为空";
        } else if (!CommandTemplate.validate (command, out error)) {
        } else if (!CommandTemplate.validate_clear (
                       clear_row.get_text (), out error)) {
        } else if (!CommandTemplate.validate_no_placeholders (
                       daemon_row.get_text (), out error)) {
        } else if (!CommandTemplate.validate_no_placeholders (
                       stop_row.get_text (), out error)) {
        }

        bool valid = error == null || error == "";
        save_button.set_sensitive (valid);
        if (valid) {
            error_label.set_text ("");
            error_label.set_visible (false);
        } else if (show_error) {
            error_label.set_text (error);
            error_label.set_visible (true);
        }
    }

    private void save () {
        string name = name_row.get_text ().strip ();
        string command = command_row.get_text ().strip ();
        string? error;
        if (name == "" || !CommandTemplate.validate (command, out error)
            || !CommandTemplate.validate_clear (clear_row.get_text (), out error)
            || !CommandTemplate.validate_no_placeholders (
                daemon_row.get_text (), out error)
            || !CommandTemplate.validate_no_placeholders (
                stop_row.get_text (), out error)) {
            validate (true);
            return;
        }
        draft.name = name;
        draft.command = command;
        draft.mode = mode_row.get_selected () == 1
            ? BackendMode.PERSISTENT : BackendMode.ONESHOT;
        draft.clear_command = clear_row.get_text ().strip ();
        draft.daemon_command = daemon_row.get_text ().strip ();
        draft.stop_command = stop_row.get_text ().strip ();
        saved (draft);
        this.close ();
    }
}

}
