namespace WallpaperPicker {

public class LibraryScanner : Object {
    public static bool is_supported_image (string path) {
        switch (get_extension (path)) {
            case "jpg":
            case "jpeg":
            case "png":
            case "webp":
            case "bmp":
            case "gif":
                return true;
            default:
                return false;
        }
    }

    public static bool is_supported_video (string path) {
        switch (get_extension (path)) {
            case "mp4":
            case "webm":
            case "mkv":
            case "mov":
            case "m4v":
                return true;
            default:
                return false;
        }
    }

    public static bool is_supported (string path, string kind) {
        if (kind == KIND_STATIC) {
            return is_supported_image (path);
        }
        if (kind == KIND_VIDEO) {
            return is_supported_video (path);
        }
        return false;
    }

    public static ScanResult scan (Gee.List<string> static_dirs,
                                   Gee.List<string> video_dirs) {
        var result = new ScanResult ();
        result.static_items = scan_category (static_dirs, KIND_STATIC, result.issues);
        result.video_items = scan_category (video_dirs, KIND_VIDEO, result.issues);
        return result;
    }

    public static Gee.ArrayList<WallpaperItem> scan_category (Gee.List<string> dirs,
                                                              string kind,
                                                              Gee.List<DirectoryIssue> issues) {
        var items = new Gee.ArrayList<WallpaperItem> ();
        var seen_items = new Gee.HashSet<string> ();
        var visited_dirs = new Gee.HashSet<string> ();

        foreach (var dir in dirs) {
            if (dir == "") {
                continue;
            }
            if (!FileUtils.test (dir, FileTest.IS_DIR)
                || Posix.access (dir, Posix.R_OK | Posix.X_OK) != 0) {
                var issue = new DirectoryIssue ();
                issue.path = dir;
                issue.kind = kind;
                issue.message = "目录不存在或不可读";
                issues.add (issue);
                continue;
            }
            scan_directory (dir, kind, items, seen_items, visited_dirs);
        }

        items.sort ((a, b) => {
            int cmp = a.display_name.casefold ().collate (b.display_name.casefold ());
            if (cmp != 0) {
                return cmp;
            }
            return strcmp (a.path, b.path);
        });
        return items;
    }

    private static void scan_directory (string dir,
                                        string kind,
                                        Gee.ArrayList<WallpaperItem> items,
                                        Gee.HashSet<string> seen_items,
                                        Gee.HashSet<string> visited_dirs) {
        string? real_dir = Posix.realpath (dir);
        string dir_key = real_dir ?? dir;
        if (visited_dirs.contains (dir_key)) {
            return;
        }
        visited_dirs.add (dir_key);

        FileEnumerator enumerator;
        try {
            enumerator = File.new_for_path (dir).enumerate_children (
                "standard::name,standard::type", FileQueryInfoFlags.NONE, null);
        } catch (Error e) {
            return;
        }

        try {
            FileInfo? info;
            while ((info = enumerator.next_file (null)) != null) {
                string? name = info.get_name ();
                if (name == null || name == "" || name.has_prefix (".")) {
                    continue;
                }
                string child = Path.build_filename (dir, name);
                if (info.get_file_type () == FileType.DIRECTORY) {
                    scan_directory (child, kind, items, seen_items, visited_dirs);
                    continue;
                }
                if (!is_supported (name, kind)) {
                    continue;
                }
                string item_key = Posix.realpath (child) ?? child;
                if (seen_items.contains (item_key)) {
                    continue;
                }
                seen_items.add (item_key);

                var item = new WallpaperItem ();
                item.kind = kind;
                item.path = child;
                item.input = child;
                item.display_name = name;
                items.add (item);
            }
        } catch (Error e) {
        }

        try {
            enumerator.close (null);
        } catch (Error e) {
        }
    }

    private static string get_extension (string path) {
        string name = Path.get_basename (path);
        int dot = name.last_index_of_char ('.');
        if (dot <= 0) {
            return "";
        }
        return name.substring (dot + 1).down ();
    }
}

}
