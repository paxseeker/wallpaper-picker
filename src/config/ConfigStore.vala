namespace WallpaperPicker {

public class ConfigStore : Object {
    public string config_path { get; construct; }
    public bool last_load_failed { get; private set; default = false; }

    public ConfigStore (string? path = null) {
        string resolved = path ?? Path.build_filename (
            Environment.get_user_config_dir (), "wallpaper-picker", "config.json");
        Object (config_path: resolved);
    }

    public Config load () {
        last_load_failed = false;

        if (!FileUtils.test (config_path, FileTest.EXISTS)) {
            return Config.create_default ();
        }
        if (!FileUtils.test (config_path, FileTest.IS_REGULAR)) {
            last_load_failed = true;
            return Config.create_default ();
        }

        string content;
        try {
            FileUtils.get_contents (config_path, out content);
        } catch (Error e) {
            printerr ("无法读取配置 %s：%s\n", config_path, e.message);
            last_load_failed = true;
            return Config.create_default ();
        }

        var parsed = parse (content);
        if (parsed == null) {
            last_load_failed = true;
            return Config.create_default ();
        }
        return parsed;
    }

    public bool save (Config config) {
        string data = serialize (config);
        try {
            string dir = Path.get_dirname (config_path);
            if (dir != "" && dir != ".") {
                DirUtils.create_with_parents (dir, 0755);
            }
            var file = File.new_for_path (config_path);
            string? new_etag;
            file.replace_contents (
                data.data, null, false, FileCreateFlags.REPLACE_DESTINATION,
                out new_etag);
            return true;
        } catch (Error e) {
            printerr ("无法保存配置 %s：%s\n", config_path, e.message);
            return false;
        }
    }

    public static string serialize (Config config) {
        var builder = new Json.Builder ();
        builder.begin_object ();

        builder.set_member_name ("static_directories");
        builder.begin_array ();
        foreach (var dir in config.static_directories) {
            builder.add_string_value (dir);
        }
        builder.end_array ();

        builder.set_member_name ("video_directories");
        builder.begin_array ();
        foreach (var dir in config.video_directories) {
            builder.add_string_value (dir);
        }
        builder.end_array ();

        builder.set_member_name ("selected_output");
        builder.add_string_value (config.selected_output);

        builder.set_member_name ("active_backend");
        if (config.active_backend != null) {
            builder.add_string_value (config.active_backend);
        } else {
            builder.add_null_value ();
        }

        builder.set_member_name ("backends");
        builder.begin_array ();
        foreach (var backend in config.backends) {
            builder.begin_object ();
            builder.set_member_name ("id");
            builder.add_string_value (backend.id);
            builder.set_member_name ("name");
            builder.add_string_value (backend.name);
            builder.set_member_name ("command");
            builder.add_string_value (backend.command);
            builder.set_member_name ("mode");
            builder.add_string_value (backend.mode == BackendMode.PERSISTENT ? "persistent" : "oneshot");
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

    public static Config? parse (string json) {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (json, -1);
        } catch (Error e) {
            return null;
        }

        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
            return null;
        }
        var obj = root.get_object ();
        if (obj == null) {
            return null;
        }

        var config = Config.create_default ();

        config.static_directories.clear ();
        if (!read_string_array (obj, "static_directories", config.static_directories)) {
            return null;
        }

        config.video_directories.clear ();
        if (!read_string_array (obj, "video_directories", config.video_directories)) {
            return null;
        }

        if (obj.has_member ("selected_output")) {
            string value;
            if (!read_string (obj, "selected_output", out value) || value == "") {
                return null;
            }
            config.selected_output = value;
        }

        if (obj.has_member ("backends")) {
            var node = obj.get_member ("backends");
            if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
                return null;
            }
            var array = node.get_array ();
            if (array == null) {
                return null;
            }
            var backends = new Gee.ArrayList<Backend> ();
            for (uint i = 0; i < array.get_length (); i++) {
                var element = array.get_element (i);
                if (element == null || element.get_node_type () != Json.NodeType.OBJECT) {
                    return null;
                }
                var backend_obj = element.get_object ();
                if (backend_obj == null) {
                    return null;
                }
                var backend = parse_backend (backend_obj);
                if (backend == null) {
                    return null;
                }
                backends.add (backend);
            }
            config.backends = backends;
        }

        if (obj.has_member ("active_backend")) {
            var node = obj.get_member ("active_backend");
            if (node == null) {
                return null;
            }
            var node_type = node.get_node_type ();
            if (node_type == Json.NodeType.NULL) {
                config.active_backend = null;
            } else if (node_type == Json.NodeType.VALUE
                       && node.get_value_type () == typeof (string)) {
                var value = node.get_string ();
                config.active_backend = (value == null || value == "") ? null : value;
            } else {
                return null;
            }
        }

        if (config.active_backend != null && config.find_backend (config.active_backend) == null) {
            config.active_backend = config.backends.size > 0
                ? config.backends.get (0).id : null;
        }

        return config;
    }

    private static bool read_string_array (Json.Object obj, string member,
                                           Gee.ArrayList<string> target) {
        if (!obj.has_member (member)) {
            return true;
        }
        var node = obj.get_member (member);
        if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
            return false;
        }
        var array = node.get_array ();
        if (array == null) {
            return false;
        }
        for (uint i = 0; i < array.get_length (); i++) {
            var element = array.get_element (i);
            if (element == null || element.get_node_type () != Json.NodeType.VALUE
                || element.get_value_type () != typeof (string)) {
                return false;
            }
            var value = element.get_string ();
            if (value == null) {
                return false;
            }
            target.add (value);
        }
        return true;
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

    private static Backend? parse_backend (Json.Object obj) {
        var backend = new Backend ();

        if (!read_string (obj, "id", out backend.id) || backend.id == "") {
            return null;
        }
        if (!read_string (obj, "name", out backend.name) || backend.name == "") {
            return null;
        }
        if (!read_string (obj, "command", out backend.command)) {
            return null;
        }

        string mode;
        if (!read_string (obj, "mode", out mode)) {
            return null;
        }
        if (mode == "oneshot") {
            backend.mode = BackendMode.ONESHOT;
        } else if (mode == "persistent") {
            backend.mode = BackendMode.PERSISTENT;
        } else {
            return null;
        }
        return backend;
    }
}

}
