namespace WallpaperPicker {

public enum BackendMode {
    ONESHOT,
    PERSISTENT
}

public class Backend : Object {
    public string id = "";
    public string name = "";
    public string command = "";
    public BackendMode mode = BackendMode.ONESHOT;

    public Backend clone () {
        var copy = new Backend ();
        copy.id = id;
        copy.name = name;
        copy.command = command;
        copy.mode = mode;
        return copy;
    }

    public static string new_id () {
        return Uuid.string_random ();
    }
}

public class Config : Object {
    public Gee.ArrayList<string> static_directories = new Gee.ArrayList<string> ();
    public Gee.ArrayList<string> video_directories = new Gee.ArrayList<string> ();
    public string selected_output = "all";
    public Gee.HashMap<string, string> backend_bindings = new Gee.HashMap<string, string> ();
    public Gee.ArrayList<Backend> backends = new Gee.ArrayList<Backend> ();

    public static Config create_default () {
        var config = new Config ();

        var swaybg = new Backend ();
        swaybg.id = "swaybg";
        swaybg.name = "swaybg";
        swaybg.command = "swaybg -o {output} -i {path}";
        swaybg.mode = BackendMode.PERSISTENT;
        config.backends.add (swaybg);

        var daemon = new Backend ();
        daemon.id = "wallpaper-daemon";
        daemon.name = "wallpaper daemon";
        daemon.command = "wallpaper set {path} {output}";
        daemon.mode = BackendMode.ONESHOT;
        config.backends.add (daemon);

        var zpaper = new Backend ();
        zpaper.id = "zpaper";
        zpaper.name = "zpaper";
        zpaper.command = "zpaper -o {output} -i {path}";
        zpaper.mode = BackendMode.PERSISTENT;
        config.backends.add (zpaper);

        config.set_backend_for_kind (KIND_STATIC, daemon.id);
        config.set_backend_for_kind (KIND_VIDEO, daemon.id);
        return config;
    }

    public Backend? find_backend (string? id) {
        if (id == null) {
            return null;
        }
        foreach (var backend in backends) {
            if (backend.id == id) {
                return backend;
            }
        }
        return null;
    }

    public Backend? get_backend_for_kind (string kind) {
        string? backend_id = backend_bindings.get (kind);
        if (backend_id == null || backend_id == "") {
            return null;
        }
        return find_backend (backend_id);
    }

    public void set_backend_for_kind (string kind, string? backend_id) {
        if (backend_id == null || backend_id == "") {
            backend_bindings.unset (kind);
            return;
        }
        if (find_backend (backend_id) != null) {
            backend_bindings.set (kind, backend_id);
        }
    }

    public void add_backend (Backend backend) {
        backends.add (backend);
    }

    public void remove_backend (string id) {
        int index = -1;
        for (int i = 0; i < backends.size; i++) {
            if (backends.get (i).id == id) {
                index = i;
                break;
            }
        }
        if (index < 0) {
            return;
        }
        backends.remove_at (index);

        var kinds = new Gee.ArrayList<string> ();
        foreach (var entry in backend_bindings.entries) {
            if (entry.value == id) {
                kinds.add (entry.key);
            }
        }
        foreach (var kind in kinds) {
            backend_bindings.unset (kind);
        }
    }
}

}
