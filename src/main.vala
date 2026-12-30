namespace WallpaperPicker {

public class App : Adw.Application {
    public App () {
        Object (
            application_id: "com.paxseeker.WallpaperPicker",
            flags: ApplicationFlags.DEFAULT_FLAGS);
    }

    protected override void activate () {
        var store = new ConfigStore ();
        var config = store.load ();
        apply_theme (config.theme);
        var window = new AppWindow (this, store, config);
        window.present ();
        if (store.last_load_failed) {
            window.show_toast ("配置文件损坏，已使用默认配置");
        }
    }
}

}

public static int main (string[] args) {
    return new WallpaperPicker.App ().run (args);
}
