namespace WallpaperPicker {

public class BackendEditorDialog : Adw.Dialog {
    public signal void saved (Backend backend);

    private Backend draft;
    private bool is_new;
    private Adw.EntryRow name_row;
    private Adw.EntryRow command_row;
    private Adw.ComboRow mode_row;
    private Gtk.Label error_label;
    private Gtk.Button save_button;

    public BackendEditorDialog (Backend? existing = null) {
        is_new = existing == null;
        draft = is_new ? new Backend () : existing.clone ();
        if (is_new) {
            draft.id = Backend.new_id ();
        }

        this.title = is_new ? "添加后端" : "编辑后端";
        this.set_content_width (560);
        this.set_content_height (460);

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
            "使用 {path} 表示壁纸路径（必填）；可选 {output} 表示显示器，例如 swaybg -o {output} -i {path}");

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
        mode_row.set_title ("类型");
        string[] mode_names = {"执行一次", "常驻进程"};
        var modes = new Gtk.StringList (mode_names);
        mode_row.set_model (modes);
        mode_row.set_selected (draft.mode == BackendMode.PERSISTENT ? 1 : 0);
        group.add (mode_row);

        page.add (group);
        toolbar_view.set_content (page);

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
        } else {
            CommandTemplate.validate (command, out error);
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
        if (name == "" || !CommandTemplate.validate (command, out error)) {
            validate (true);
            return;
        }
        draft.name = name;
        draft.command = command;
        draft.mode = mode_row.get_selected () == 1
            ? BackendMode.PERSISTENT : BackendMode.ONESHOT;
        saved (draft);
        this.close ();
    }
}

}
