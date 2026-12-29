public static int main (string[] args) {
    Test.init (ref args);
    WallpaperPickerTests.add_config_store_tests ();
    WallpaperPickerTests.add_command_template_tests ();
    return Test.run ();
}
