namespace WallpaperPicker {

public enum BackendMode {
    ONESHOT,
    PERSISTENT
}

public enum AppTheme {
    SYSTEM,
    LIGHT,
    DARK
}

public class Backend : Object {
    public string id = "";
    public string name = "";
    public string command = "";
    public BackendMode mode = BackendMode.ONESHOT;
    public string clear_command = "";
    public string daemon_command = "";
    public string stop_command = "";

    public Backend clone () {
        var copy = new Backend ();
        copy.id = id;
        copy.name = name;
        copy.command = command;
        copy.mode = mode;
        copy.clear_command = clear_command;
        copy.daemon_command = daemon_command;
        copy.stop_command = stop_command;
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
    public AppTheme theme = AppTheme.SYSTEM;
    public Gee.HashMap<string, string> backend_bindings = new Gee.HashMap<string, string> ();
    public Gee.ArrayList<Backend> backends = new Gee.ArrayList<Backend> ();

    public static Config create_default () {
        return new Config ();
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
