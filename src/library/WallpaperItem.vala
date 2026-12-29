namespace WallpaperPicker {

public const string KIND_STATIC = "static";
public const string KIND_VIDEO = "video";

public class WallpaperItem : Object {
    public string kind = "";
    public string path = "";
    public string input = "";
    public string display_name = "";
}

public class DirectoryIssue : Object {
    public string path = "";
    public string kind = "";
    public string message = "";
}

public class ScanResult : Object {
    public Gee.ArrayList<WallpaperItem> static_items = new Gee.ArrayList<WallpaperItem> ();
    public Gee.ArrayList<WallpaperItem> video_items = new Gee.ArrayList<WallpaperItem> ();
    public Gee.ArrayList<DirectoryIssue> issues = new Gee.ArrayList<DirectoryIssue> ();
}

}
