namespace WallpaperPicker {

public void apply_theme (AppTheme theme) {
    var manager = Adw.StyleManager.get_default ();
    switch (theme) {
        case AppTheme.LIGHT:
            manager.set_color_scheme (Adw.ColorScheme.FORCE_LIGHT);
            break;
        case AppTheme.DARK:
            manager.set_color_scheme (Adw.ColorScheme.FORCE_DARK);
            break;
        default:
            manager.set_color_scheme (Adw.ColorScheme.DEFAULT);
            break;
    }
}

}
