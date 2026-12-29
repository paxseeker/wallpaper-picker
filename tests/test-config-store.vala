using WallpaperPicker;

namespace WallpaperPickerTests {

public static void add_config_store_tests () {
    Test.add_func ("/config/default", () => {
        var c = Config.create_default ();
        assert (c.static_directories.is_empty);
        assert (c.video_directories.is_empty);
        assert (c.selected_output == "all");
        assert (c.backends.size == 3);
        assert (c.get_backend_for_kind (KIND_STATIC) == c.find_backend ("wallpaper-daemon"));
        assert (c.get_backend_for_kind (KIND_VIDEO) == c.find_backend ("wallpaper-daemon"));
        assert (c.get_backend_for_kind (KIND_VIDEO).name == "wallpaper daemon");
        assert (c.find_backend ("swaybg").command == "swaybg -o {output} -i {path}");
        assert (c.find_backend ("zpaper").mode == BackendMode.PERSISTENT);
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
        var extra = new Backend ();
        extra.id = "extra";
        extra.name = "Extra";
        extra.command = "cmd {path}";
        c.add_backend (extra);
        assert (c.get_backend_for_kind (KIND_STATIC).id == "swaybg");
        assert (c.get_backend_for_kind (KIND_VIDEO).id == "swaybg");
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
        assert (p.backends.size == 3);
        assert (p.get_backend_for_kind (KIND_STATIC).id == c.get_backend_for_kind (KIND_STATIC).id);
        assert (p.get_backend_for_kind (KIND_VIDEO).id == c.get_backend_for_kind (KIND_VIDEO).id);
        assert (p.backends.get (0).mode == BackendMode.ONESHOT);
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
}

}
