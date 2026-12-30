using WallpaperPicker;

namespace WallpaperPickerTests {

private Backend make_test_backend (string id, string name, string command, BackendMode mode) {
    var backend = new Backend ();
    backend.id = id;
    backend.name = name;
    backend.command = command;
    backend.mode = mode;
    return backend;
}

private void add_test_backends (Config config) {
    config.add_backend (make_test_backend (
        "swaybg", "swaybg", "swaybg -o {output} -i {path}", BackendMode.PERSISTENT));
    config.add_backend (make_test_backend (
        "wallpaper-daemon", "wallpaper daemon", "wallpaper set {path} {output}",
        BackendMode.ONESHOT));
    config.add_backend (make_test_backend (
        "zpaper", "zpaper", "zpaper -o {output} -i {path}", BackendMode.PERSISTENT));
}

public static void add_config_store_tests () {
    Test.add_func ("/config/default", () => {
        var c = Config.create_default ();
        assert (c.static_directories.is_empty);
        assert (c.video_directories.is_empty);
        assert (c.selected_output == "all");
        assert (c.backends.is_empty);
        assert (c.backend_bindings.is_empty);
        assert (c.get_backend_for_kind (KIND_STATIC) == null);
        assert (c.get_backend_for_kind (KIND_VIDEO) == null);
        var parsed = ConfigStore.parse (ConfigStore.serialize (c));
        assert (parsed != null && parsed.backends.is_empty && parsed.backend_bindings.is_empty);
        assert (parsed.get_backend_for_kind (KIND_STATIC) == null);
        assert (parsed.get_backend_for_kind (KIND_VIDEO) == null);
    });

    Test.add_func ("/config/bindings", () => {
        var c = Config.create_default ();
        add_test_backends (c);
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
        add_test_backends (c);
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
        add_test_backends (c);
        c.set_backend_for_kind (KIND_STATIC, "swaybg");
        c.set_backend_for_kind (KIND_VIDEO, "wallpaper-daemon");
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
        add_test_backends (c);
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
        var empty = ConfigStore.parse (base_json + ",\"active_backend\":\"\"}");
        assert (empty != null && empty.get_backend_for_kind (KIND_STATIC) == null && empty.get_backend_for_kind (KIND_VIDEO) == null);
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

    Test.add_func ("/config/bindings-invalid-load", () => {
        string root = make_temp_dir ();
        string path = Path.build_filename (root, "config.json");
        write_file (path, "{\"static_directories\":[],\"video_directories\":[],\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\"}],\"backend_bindings\":{\"static\":1}}");
        var store = new ConfigStore (path);
        var loaded = store.load ();
        assert (store.last_load_failed);
        assert (loaded.backends.is_empty && loaded.backend_bindings.is_empty);
        assert (loaded.get_backend_for_kind (KIND_STATIC) == null);
        assert (loaded.get_backend_for_kind (KIND_VIDEO) == null);
        remove_tree (root);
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

    Test.add_func ("/config/lifecycle-fields", () => {
        var backend = make_test_backend (
            "zpaper", "zpaper", "zpaper -i {path} -o {output}", BackendMode.ONESHOT);
        backend.clear_command = "zpaper -i \"\" -o {output}";
        backend.daemon_command = "zpaper";
        backend.stop_command = "sh -c \"kill $(cat /tmp/zpaper.pid)\"";
        var copy = backend.clone ();
        assert (copy.clear_command == backend.clear_command);
        assert (copy.daemon_command == backend.daemon_command);
        assert (copy.stop_command == backend.stop_command);

        var c = Config.create_default ();
        c.add_backend (backend);
        c.set_backend_for_kind (KIND_STATIC, "zpaper");
        var json = ConfigStore.serialize (c);
        assert (json.contains ("clear_command"));
        assert (json.contains ("daemon_command"));
        assert (json.contains ("stop_command"));
        var parsed = ConfigStore.parse (json);
        assert (parsed != null && parsed.backends.size == 1);
        var loaded = parsed.backends.get (0);
        assert (loaded.clear_command == backend.clear_command);
        assert (loaded.daemon_command == backend.daemon_command);
        assert (loaded.stop_command == backend.stop_command);

        var legacy = ConfigStore.parse (
            "{\"static_directories\":[],\"video_directories\":[],\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\"}]}");
        assert (legacy != null && legacy.backends.size == 1);
        var old = legacy.backends.get (0);
        assert (old.clear_command == "" && old.daemon_command == "" && old.stop_command == "");

        var invalid = ConfigStore.parse (
            "{\"static_directories\":[],\"video_directories\":[],\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\",\"clear_command\":1}]}");
        assert (invalid == null);
        var invalid2 = ConfigStore.parse (
            "{\"static_directories\":[],\"video_directories\":[],\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\",\"daemon_command\":{}}]}");
        assert (invalid2 == null);
        var invalid3 = ConfigStore.parse (
            "{\"static_directories\":[],\"video_directories\":[],\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\",\"stop_command\":[]}]}");
        assert (invalid3 == null);
    });

    Test.add_func ("/config/theme-default", () => {
        var c = Config.create_default ();
        assert (c.theme == AppTheme.SYSTEM);
        string json = ConfigStore.serialize (c);
        assert (json.contains ("\"theme\""));
        var parsed = ConfigStore.parse (json);
        assert (parsed != null && parsed.theme == AppTheme.SYSTEM);
        string reserialized = ConfigStore.serialize (parsed);
        assert (reserialized.contains ("\"theme\""));
        assert (reserialized.contains ("\"system\""));
    });

    Test.add_func ("/config/theme-roundtrip", () => {
        string[] themes = {"system", "light", "dark"};
        AppTheme[] expected = {AppTheme.SYSTEM, AppTheme.LIGHT, AppTheme.DARK};
        for (int i = 0; i < themes.length; i++) {
            string json = "{\"static_directories\":[],\"video_directories\":[],\"theme\":\"" + themes[i] + "\"}";
            var parsed = ConfigStore.parse (json);
            assert (parsed != null && parsed.theme == expected[i]);
            string reserialized = ConfigStore.serialize (parsed);
            assert (reserialized.contains ("\"theme\""));
            assert (reserialized.contains ("\"" + themes[i] + "\""));
        }
    });

    Test.add_func ("/config/theme-legacy-and-invalid", () => {
        var legacy = ConfigStore.parse (
            "{\"static_directories\":[],\"video_directories\":[],\"backends\":[{\"id\":\"a\",\"name\":\"A\",\"command\":\"cmd {path}\",\"mode\":\"oneshot\"}]}");
        assert (legacy != null && legacy.theme == AppTheme.SYSTEM);
        assert (ConfigStore.serialize (legacy).contains ("\"system\""));
        assert (ConfigStore.parse (
            "{\"static_directories\":[],\"video_directories\":[],\"theme\":\"blue\"}") == null);
        assert (ConfigStore.parse (
            "{\"static_directories\":[],\"video_directories\":[],\"theme\":1}") == null);
        assert (ConfigStore.parse (
            "{\"static_directories\":[],\"video_directories\":[],\"theme\":{}}") == null);
    });

    Test.add_func ("/config/store-missing-save-corrupt", () => {
        string dir = make_temp_dir ();
        string path = Path.build_filename (dir, "sub", "config.json");
        var store = new ConfigStore (path);
        var c = store.load ();
        assert (!store.last_load_failed && c.backends.is_empty && c.backend_bindings.is_empty);
        c.static_directories.add ("/x");
        assert (store.save (c));
        assert (new ConfigStore (path).load ().static_directories.get (0) == "/x");
        write_file (path, "{broken");
        var bad = new ConfigStore (path);
        var fallback = bad.load ();
        assert (bad.last_load_failed && fallback.backends.is_empty
                && fallback.backend_bindings.is_empty);
        remove_tree (dir);
    });
}

}
