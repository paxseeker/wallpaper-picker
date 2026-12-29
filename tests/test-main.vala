public static int main (string[] args) {
    Test.init (ref args);
    WallpaperPickerTests.add_config_store_tests ();
    WallpaperPickerTests.add_command_template_tests ();
    WallpaperPickerTests.add_library_scanner_tests ();
    WallpaperPickerTests.add_thumbnail_cache_tests ();
    WallpaperPickerTests.add_backend_runner_tests ();
    return Test.run ();
}
