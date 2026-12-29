namespace WallpaperPicker {

public class AppWindow : Adw.ApplicationWindow {
    private ConfigStore store;
    private Config config;
    private Adw.ToastOverlay toast_overlay;

    public AppWindow (Adw.Application app, ConfigStore store, Config config) {
        Object (application: app);
        this.store = store;
        this.config = config;

        set_title ("壁纸");
        set_default_size (1100, 750);
        set_size_request (640, 420);

        toast_overlay = new Adw.ToastOverlay ();
        var toolbar_view = new Adw.ToolbarView ();
        var header = new Adw.HeaderBar ();

        var settings_button = new Gtk.Button.from_icon_name ("emblem-system-symbolic");
        settings_button.set_tooltip_text ("设置");
        settings_button.clicked.connect (() => {
            open_settings ();
        });
        header.pack_end (settings_button);
        toolbar_view.add_top_bar (header);

        var status = new Adw.StatusPage ();
        status.set_icon_name ("preferences-desktop-wallpaper-symbolic");
        status.set_title ("壁纸");
        status.set_description ("在设置中添加壁纸目录");
        toolbar_view.set_content (status);

        toast_overlay.set_child (toolbar_view);
        set_content (toast_overlay);
    }

    private void open_settings () {
        var dialog = new SettingsDialog (config, store);
        dialog.present (this);
    }

    public void show_toast (string message) {
        var toast = new Adw.Toast (message);
        toast_overlay.add_toast (toast);
    }
}

}
