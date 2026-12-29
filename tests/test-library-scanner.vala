using WallpaperPicker;

namespace WallpaperPickerTests {

public static void add_library_scanner_tests () {
    Test.add_func ("/scanner/filter-dedupe-sort", () => {
        string root = make_temp_dir ();
        string sdir = Path.build_filename (root, "static");
        string vdir = Path.build_filename (root, "video");
        DirUtils.create_with_parents (Path.build_filename (sdir, "sub"), 0755);
        DirUtils.create_with_parents (Path.build_filename (sdir, ".hidden"), 0755);
        write_file (Path.build_filename (sdir, "b.JPG"), "x");
        write_file (Path.build_filename (sdir, "a.png"), "x");
        write_file (Path.build_filename (sdir, "c.webp"), "x");
        write_file (Path.build_filename (sdir, "note.txt"), "x");
        write_file (Path.build_filename (sdir, ".hidden.png"), "x");
        write_file (Path.build_filename (sdir, "clip.mp4"), "x");
        write_file (Path.build_filename (sdir, "sub", "d.jpeg"), "x");
        write_file (Path.build_filename (sdir, ".hidden", "e.png"), "x");
        write_file (Path.build_filename (vdir, "v.webm"), "x");
        write_file (Path.build_filename (vdir, "img.png"), "x");
        write_file (Path.build_filename (vdir, "2.mp4"), "x");

        var sdirs = new Gee.ArrayList<string> ();
        sdirs.add (sdir);
        sdirs.add (sdir);
        sdirs.add (Path.build_filename (sdir, "sub"));
        var vdirs = new Gee.ArrayList<string> ();
        vdirs.add (vdir);
        vdirs.add (Path.build_filename (root, "missing"));

        var r = LibraryScanner.scan (sdirs, vdirs);
        assert (r.static_items.size == 4);
        assert (r.static_items.get (0).display_name == "a.png");
        assert (r.static_items.get (1).display_name == "b.JPG");
        assert (r.static_items.get (2).display_name == "c.webp");
        assert (r.static_items.get (3).display_name == "d.jpeg");
        assert (r.static_items.get (0).kind == KIND_STATIC);
        assert (r.static_items.get (0).input == r.static_items.get (0).path);
        assert (r.video_items.size == 2);
        assert (r.video_items.get (0).display_name == "2.mp4");
        assert (r.video_items.get (1).display_name == "v.webm");
        assert (r.issues.size == 1 && r.issues.get (0).message == "目录不存在或不可读");
        assert (!LibraryScanner.is_supported ("/x/a.MP4", KIND_STATIC));
        assert (LibraryScanner.is_supported ("/x/a.MP4", KIND_VIDEO));
        remove_tree (root);
    });

    Test.add_func ("/scanner/symlink-loop", () => {
        string root = make_temp_dir ();
        string sdir = Path.build_filename (root, "s");
        DirUtils.create_with_parents (sdir, 0755);
        write_file (Path.build_filename (sdir, "a.png"), "x");
        assert (FileUtils.symlink (sdir, Path.build_filename (sdir, "loop")) == 0);
        var sdirs = new Gee.ArrayList<string> ();
        sdirs.add (sdir);
        var vdirs = new Gee.ArrayList<string> ();
        var r = LibraryScanner.scan (sdirs, vdirs);
        assert (r.static_items.size == 1);
        remove_tree (root);
    });
}

}
