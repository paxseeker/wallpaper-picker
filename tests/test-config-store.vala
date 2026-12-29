using WallpaperPicker;

namespace WallpaperPickerTests {

public static void add_config_store_tests () {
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
}

}
