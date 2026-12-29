namespace WallpaperPicker {

public class Outputs : Object {
    public static Gee.ArrayList<string> list_outputs () {
        var result = new Gee.ArrayList<string> ();
        var display = Gdk.Display.get_default ();
        if (display == null) {
            return result;
        }
        var monitors = display.get_monitors ();
        if (monitors == null) {
            return result;
        }

        uint count = monitors.get_n_items ();
        for (uint i = 0; i < count; i++) {
            var monitor = monitors.get_item (i) as Gdk.Monitor;
            if (monitor == null) {
                continue;
            }
            string name = "";
            var connector = monitor.get_connector ();
            if (connector != null) {
                name = connector;
            }
            if (name.strip () == "") {
                var description = monitor.get_description ();
                if (description != null) {
                    name = description;
                }
            }
            if (name.strip () == "") {
                name = "输出 %u".printf (i + 1);
            }
            if (name.strip () == "" || result.contains (name)) {
                continue;
            }
            result.add (name);
        }
        return result;
    }
}

}
