namespace WallpaperPickerTests {

public string make_temp_dir () {
    try {
        return DirUtils.make_tmp ("wallpaper-picker-test-XXXXXX");
    } catch (FileError e) {
        assert_not_reached ();
    }
}

public void write_file (string path, string content) {
    try {
        FileUtils.set_contents (path, content);
    } catch (FileError e) {
        assert_not_reached ();
    }
}

public void remove_tree (string path) {
    if (FileUtils.test (path, FileTest.IS_DIR)) {
        try {
            var dir = Dir.open (path);
            string? name;
            while ((name = dir.read_name ()) != null) {
                remove_tree (Path.build_filename (path, name));
            }
        } catch (FileError e) {
        }
        DirUtils.remove (path);
    } else if (FileUtils.test (path, FileTest.EXISTS)) {
        try {
            File.new_for_path (path).delete (null);
        } catch (Error e) {
        }
    }
}

}
