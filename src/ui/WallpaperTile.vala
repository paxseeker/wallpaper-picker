namespace WallpaperPicker {

public class WallpaperTile : Gtk.Box {
    public signal void activated (WallpaperItem item);

    public WallpaperItem item { get; construct; }

    private Gtk.Picture picture;
    private Gtk.Image placeholder;
    private Gtk.Label video_badge;

    public WallpaperTile (WallpaperItem item) {
        Object (item: item);
    }

    construct {
        set_orientation (Gtk.Orientation.VERTICAL);
        set_spacing (6);
        add_css_class ("tile");
        set_tooltip_text (item.path);

        var overlay = new Gtk.Overlay ();

        picture = new Gtk.Picture ();
        picture.set_content_fit (Gtk.ContentFit.COVER);
        picture.set_size_request (220, 124);
        picture.add_css_class ("thumb");
        overlay.set_child (picture);

        placeholder = new Gtk.Image.from_icon_name ("image-x-generic-symbolic");
        placeholder.set_pixel_size (48);
        placeholder.set_halign (Gtk.Align.CENTER);
        placeholder.set_valign (Gtk.Align.CENTER);
        placeholder.set_hexpand (true);
        placeholder.set_vexpand (true);
        placeholder.add_css_class ("dim-label");
        overlay.add_overlay (placeholder);

        if (item.kind == KIND_VIDEO) {
            video_badge = new Gtk.Label ("▶");
            video_badge.add_css_class ("osd");
            video_badge.add_css_class ("caption");
            video_badge.set_halign (Gtk.Align.END);
            video_badge.set_valign (Gtk.Align.END);
            video_badge.set_margin_end (6);
            video_badge.set_margin_bottom (6);
            overlay.add_overlay (video_badge);
        }

        append (overlay);

        var name_label = new Gtk.Label (item.display_name);
        name_label.set_ellipsize (Pango.EllipsizeMode.END);
        name_label.set_max_width_chars (24);
        name_label.set_halign (Gtk.Align.CENTER);
        append (name_label);

        var click = new Gtk.GestureClick ();
        click.released.connect ((n_press, x, y) => {
            activated (item);
        });
        add_controller (click);
    }

    public void set_thumbnail (string? thumb_path) {
        if (thumb_path != null && thumb_path != ""
            && FileUtils.test (thumb_path, FileTest.IS_REGULAR)) {
            picture.set_filename (thumb_path);
            placeholder.set_visible (false);
        } else {
            picture.set_filename (null);
            placeholder.set_visible (true);
        }
    }

    public void set_current (bool current) {
        if (current) {
            add_css_class ("current");
        } else {
            remove_css_class ("current");
        }
    }
}

}
