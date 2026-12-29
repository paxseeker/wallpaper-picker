namespace WallpaperPicker {

public class ThumbnailCache : Object {
    public const int THUMB_WIDTH = 256;
    public const int THUMB_HEIGHT = 144;

    public string cache_dir { get; construct; }

    public ThumbnailCache (string? cache_dir = null) {
        string resolved = cache_dir ?? Path.build_filename (
            Environment.get_user_cache_dir (), "wallpaper-picker", "thumbs");
        Object (cache_dir: resolved);
    }

    public static string cache_key (string path, int64 mtime, int64 size,
                                    int width = THUMB_WIDTH, int height = THUMB_HEIGHT) {
        string data = "%s|%s|%s|%d|%d".printf (
            path, mtime.to_string (), size.to_string (), width, height);
        return Checksum.compute_for_string (ChecksumType.SHA256, data);
    }

    public string? cache_file_for (string path) {
        try {
            var file = File.new_for_path (path);
            var info = file.query_info (
                "standard::size,time::modified", FileQueryInfoFlags.NONE, null);
            int64 size = (int64) info.get_size ();
            int64 mtime = (int64) info.get_attribute_uint64 ("time::modified");
            string key_path = Posix.realpath (path) ?? path;
            string key = cache_key (key_path, mtime, size);
            return Path.build_filename (cache_dir, key + ".png");
        } catch (Error e) {
            return null;
        }
    }

    public string? ensure_thumbnail (string path, bool is_video) {
        if (!FileUtils.test (path, FileTest.IS_REGULAR)) {
            return null;
        }
        string? cache_path = cache_file_for (path);
        if (cache_path == null) {
            return null;
        }
        if (FileUtils.test (cache_path, FileTest.IS_REGULAR)) {
            return cache_path;
        }
        try {
            DirUtils.create_with_parents (cache_dir, 0755);
        } catch (FileError e) {
            return null;
        }

        bool ok;
        if (is_video) {
            ok = extract_video_frame (path, cache_path, THUMB_WIDTH, THUMB_HEIGHT, 1);
            if (!ok) {
                ok = extract_video_frame (path, cache_path, THUMB_WIDTH, THUMB_HEIGHT, 0);
            }
        } else {
            ok = scale_cover (path, cache_path, THUMB_WIDTH, THUMB_HEIGHT);
        }
        return ok ? cache_path : null;
    }

    public static bool scale_cover (string src_path, string dest_path,
                                    int width, int height) {
        string tmp_path = dest_path + ".tmp.png";
        bool ok = false;

        try {
            int src_w;
            int src_h;
            var format = Gdk.Pixbuf.get_file_info (src_path, out src_w, out src_h);
            if (format == null || src_w <= 0 || src_h <= 0) {
                throw new FileError.FAILED ("无法读取图片尺寸");
            }

            double scale = double.max (
                (double) width / (double) src_w,
                (double) height / (double) src_h);
            int scaled_w = int.max (width, (int) Math.ceil ((double) src_w * scale));
            int scaled_h = int.max (height, (int) Math.ceil ((double) src_h * scale));

            var scaled = new Gdk.Pixbuf.from_file_at_scale (
                src_path, scaled_w, scaled_h, true);
            int actual_w = scaled.get_width ();
            int actual_h = scaled.get_height ();
            int crop_w = int.min (width, actual_w);
            int crop_h = int.min (height, actual_h);
            int crop_x = (actual_w - crop_w) / 2;
            int crop_y = (actual_h - crop_h) / 2;

            var cropped = new Gdk.Pixbuf.subpixbuf (
                scaled, crop_x, crop_y, crop_w, crop_h);
            if (crop_w != width || crop_h != height) {
                cropped = cropped.scale_simple (width, height, Gdk.InterpType.BILINEAR);
            }

            string dir = Path.get_dirname (dest_path);
            if (dir != "" && dir != ".") {
                DirUtils.create_with_parents (dir, 0755);
            }
            ok = cropped.save (tmp_path, "png");
            if (ok) {
                ok = FileUtils.rename (tmp_path, dest_path) == 0;
            }
        } catch (Error e) {
            ok = false;
        }

        if (!ok) {
            FileUtils.unlink (tmp_path);
        }
        return ok;
    }

    public static bool extract_video_frame (string src_path, string dest_path,
                                            int width, int height, int seconds = 1) {
        string tmp_path = dest_path + ".tmp.png";
        bool ok = false;

        try {
            string video_filter = "scale=%d:%d:force_original_aspect_ratio=increase,crop=%d:%d".printf (
                width, height, width, height);
            var proc = new Subprocess (
                SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE,
                "ffmpeg", "-v", "error",
                "-ss", seconds.to_string (),
                "-i", src_path,
                "-frames:v", "1",
                "-vf", video_filter,
                "-y", tmp_path);
            proc.wait (null);
            ok = proc.get_successful () && file_is_non_empty (tmp_path);
            if (ok) {
                ok = FileUtils.rename (tmp_path, dest_path) == 0;
            }
        } catch (Error e) {
            ok = false;
        }

        if (!ok) {
            FileUtils.unlink (tmp_path);
        }
        return ok;
    }

    private static bool file_is_non_empty (string path) {
        try {
            var info = File.new_for_path (path).query_info (
                "standard::size,standard::type", FileQueryInfoFlags.NONE, null);
            return info.get_file_type () == FileType.REGULAR && info.get_size () > 0;
        } catch (Error e) {
            return false;
        }
    }
}

}
