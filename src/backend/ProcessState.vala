namespace WallpaperPicker {

public enum TrackedRole {
    WALLPAPER,
    DAEMON
}

public class TrackedProcess : Object {
    public int pid = 0;
    public string output = "";
    public string backend_id = "";
    public string[] argv = new string[0];
    public TrackedRole role = TrackedRole.WALLPAPER;
}

public class ProcessStateStore : Object {
    public string state_path { get; construct; }

    public ProcessStateStore (string? path = null) {
        string resolved = path ?? Path.build_filename (
            Environment.get_user_cache_dir (), "wallpaper-picker", "state.json");
        Object (state_path: resolved);
    }

    public Gee.ArrayList<TrackedProcess> load () {
        var processes = new Gee.ArrayList<TrackedProcess> ();
        if (!FileUtils.test (state_path, FileTest.EXISTS)) {
            return processes;
        }
        string content;
        try {
            FileUtils.get_contents (state_path, out content);
        } catch (Error e) {
            return processes;
        }

        var parser = new Json.Parser ();
        try {
            parser.load_from_data (content, -1);
        } catch (Error e) {
            return processes;
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
            return processes;
        }
        var obj = root.get_object ();
        if (obj == null || !obj.has_member ("processes")) {
            return processes;
        }
        var node = obj.get_member ("processes");
        if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
            return processes;
        }
        var array = node.get_array ();
        if (array == null) {
            return processes;
        }

        for (uint i = 0; i < array.get_length (); i++) {
            var element = array.get_element (i);
            if (element == null || element.get_node_type () != Json.NodeType.OBJECT) {
                return new Gee.ArrayList<TrackedProcess> ();
            }
            var entry = element.get_object ();
            if (entry == null) {
                return new Gee.ArrayList<TrackedProcess> ();
            }
            var tracked = parse_entry (entry);
            if (tracked == null) {
                return new Gee.ArrayList<TrackedProcess> ();
            }
            processes.add (tracked);
        }
        return processes;
    }

    public bool save (Gee.ArrayList<TrackedProcess> processes) {
        string data = serialize (processes);
        try {
            string dir = Path.get_dirname (state_path);
            if (dir != "" && dir != ".") {
                DirUtils.create_with_parents (dir, 0755);
            }
            var file = File.new_for_path (state_path);
            string? new_etag;
            file.replace_contents (
                data.data, null, false, FileCreateFlags.REPLACE_DESTINATION,
                out new_etag);
            return true;
        } catch (Error e) {
            printerr ("无法保存进程状态 %s：%s\n", state_path, e.message);
            return false;
        }
    }

    private static string serialize (Gee.ArrayList<TrackedProcess> processes) {
        var builder = new Json.Builder ();
        builder.begin_object ();
        builder.set_member_name ("processes");
        builder.begin_array ();
        foreach (var tracked in processes) {
            builder.begin_object ();
            builder.set_member_name ("pid");
            builder.add_int_value ((int64) tracked.pid);
            builder.set_member_name ("output");
            builder.add_string_value (tracked.output);
            builder.set_member_name ("backend_id");
            builder.add_string_value (tracked.backend_id);
            builder.set_member_name ("argv");
            builder.begin_array ();
            foreach (var arg in tracked.argv) {
                builder.add_string_value (arg);
            }
            builder.end_array ();
            builder.set_member_name ("role");
            builder.add_string_value (tracked.role == TrackedRole.DAEMON
                ? "daemon" : "wallpaper");
            builder.end_object ();
        }
        builder.end_array ();
        builder.end_object ();

        var generator = new Json.Generator ();
        generator.set_root (builder.get_root ());
        var buffer = new StringBuilder ();
        generator.to_gstring (buffer);
        return buffer.str;
    }

    private static TrackedProcess? parse_entry (Json.Object entry) {
        var tracked = new TrackedProcess ();

        var pid_node = entry.get_member ("pid");
        if (pid_node == null || pid_node.get_node_type () != Json.NodeType.VALUE
            || pid_node.get_value_type () != typeof (int64)) {
            return null;
        }
        int64 pid = pid_node.get_int ();
        if (pid <= 0 || pid > int.MAX) {
            return null;
        }
        tracked.pid = (int) pid;

        if (!read_string (entry, "output", out tracked.output)) {
            return null;
        }
        if (!read_string (entry, "backend_id", out tracked.backend_id)) {
            return null;
        }

        var argv_node = entry.get_member ("argv");
        if (argv_node == null || argv_node.get_node_type () != Json.NodeType.ARRAY) {
            return null;
        }
        var argv_array = argv_node.get_array ();
        if (argv_array == null) {
            return null;
        }
        var args = new string[argv_array.get_length ()];
        for (uint i = 0; i < argv_array.get_length (); i++) {
            var element = argv_array.get_element (i);
            if (element == null || element.get_node_type () != Json.NodeType.VALUE
                || element.get_value_type () != typeof (string)) {
                return null;
            }
            var arg = element.get_string ();
            if (arg == null) {
                return null;
            }
            args[i] = arg;
        }
        tracked.argv = args;

        if (entry.has_member ("role")) {
            string role;
            if (!read_string (entry, "role", out role)) {
                return null;
            }
            if (role == "daemon") {
                tracked.role = TrackedRole.DAEMON;
            } else if (role == "wallpaper") {
                tracked.role = TrackedRole.WALLPAPER;
            } else {
                return null;
            }
        }
        return tracked;
    }

    private static bool read_string (Json.Object obj, string member, out string value) {
        value = "";
        var node = obj.get_member (member);
        if (node == null || node.get_node_type () != Json.NodeType.VALUE
            || node.get_value_type () != typeof (string)) {
            return false;
        }
        var text = node.get_string ();
        if (text == null) {
            return false;
        }
        value = text;
        return true;
    }
}

}
