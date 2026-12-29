using WallpaperPicker;

namespace WallpaperPickerTests {

public static void add_thumbnail_cache_tests () {
    Test.add_func ("/thumb/cache-key", () => {
        string k = ThumbnailCache.cache_key ("/a.png", 100, 10);
        assert (k == ThumbnailCache.cache_key ("/a.png", 100, 10));
        assert (k.length == 64);
        assert (k != ThumbnailCache.cache_key ("/a.png", 101, 10));
        assert (k != ThumbnailCache.cache_key ("/a.png", 100, 11));
        assert (k != ThumbnailCache.cache_key ("/b.png", 100, 10));
        assert (k != ThumbnailCache.cache_key ("/a.png", 100, 10, 128, 72));
    });

    Test.add_func ("/thumb/image-cover", () => {
        string root = make_temp_dir ();
        string src = Path.build_filename (root, "wide src.png");
        string dest = Path.build_filename (root, "out.png");
        var pb = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 400, 100);
        pb.fill (0x336699ff);
        try {
            assert (pb.save (src, "png"));
            assert (ThumbnailCache.scale_cover (src, dest, 256, 144));
            var outpb = new Gdk.Pixbuf.from_file (dest);
            assert (outpb.get_width () == 256 && outpb.get_height () == 144);
        } catch (Error e) {
            assert_not_reached ();
        }
        remove_tree (root);
    });

    Test.add_func ("/thumb/failure-cleans-tmp", () => {
        string root = make_temp_dir ();
        string cache_dir = Path.build_filename (root, "thumbs");
        var cache = new ThumbnailCache (cache_dir);
        string bad = Path.build_filename (root, "broken.png");
        write_file (bad, "not an image");
        assert (cache.ensure_thumbnail (bad, false) == null);
        if (FileUtils.test (cache_dir, FileTest.IS_DIR)) {
            var dir = Dir.open (cache_dir);
            string? name;
            while ((name = dir.read_name ()) != null) {
                assert (!name.contains (".tmp"));
            }
        }
        remove_tree (root);
    });

    Test.add_func ("/thumb/video-frame", () => {
        string root = make_temp_dir ();
        string vdir = Path.build_filename (root, "dir with space");
        DirUtils.create_with_parents (vdir, 0755);
        string mp4 = Path.build_filename (vdir, "测试 clip.mp4");
        try {
            var proc = new Subprocess (SubprocessFlags.NONE, "ffmpeg", "-v", "error", "-f", "lavfi",
                "-i", "testsrc=size=320x240:rate=10:duration=2", "-c:v", "mpeg4", "-pix_fmt", "yuv420p", "-y", mp4);
            assert (proc.wait_check (null));
        } catch (Error e) {
            assert_not_reached ();
        }
        var cache = new ThumbnailCache (Path.build_filename (root, "thumbs"));
        string? thumb = cache.ensure_thumbnail (mp4, true);
        assert (thumb != null);
        try {
            var pb = new Gdk.Pixbuf.from_file (thumb);
            assert (pb.get_width () == 256 && pb.get_height () == 144);
        } catch (Error e) {
            assert_not_reached ();
        }
        assert (cache.ensure_thumbnail (mp4, true) == thumb);
        remove_tree (root);
    });
}

}
