using WallpaperPicker;

namespace WallpaperPickerTests {

public static void add_command_template_tests () {
    Test.add_func ("/command-template/validate", () => {
        string? err;
        assert (CommandTemplate.validate ("swaybg -i {path}", out err));
        assert (err == null);
        assert (!CommandTemplate.validate ("swaybg -i", out err));
        assert (!CommandTemplate.validate ("   ", out err));
        assert (!CommandTemplate.validate ("sh -c \"unterminated {path}", out err));
    });

    Test.add_func ("/command-template/parse", () => {
        var argv = CommandTemplate.parse_argv ("sh -c \"echo hello world\"");
        assert (argv != null && argv.length == 3 && argv[2] == "echo hello world");
        assert (CommandTemplate.parse_argv ("sh -c \"oops") == null);
    });

    Test.add_func ("/command-template/expand", () => {
        string p = "/tmp/a b/'q'$x/-{output}/{path}中文.png";
        var argv = CommandTemplate.expand ("swaybg -o {output} -i {path}", p, "DP-1");
        assert (argv != null && argv.length == 5);
        assert (argv[2] == "DP-1");
        assert (argv[4] == p);
        assert (CommandTemplate.has_output ("swaybg -o {output} -i {path}"));
        assert (!CommandTemplate.has_output ("swaybg -i {path}"));
        var no_out = CommandTemplate.expand ("swaybg -i {path}", p, null);
        assert (no_out != null && no_out.length == 3 && no_out[2] == p);
    });

    Test.add_func ("/command-template/multiple", () => {
        var argv = CommandTemplate.expand ("sh -c \"echo {path} {path} {output}\" {path}", "/a b/c", "eDP-1");
        assert (argv != null && argv.length == 4);
        assert (argv[2] == "echo /a b/c /a b/c eDP-1");
        assert (argv[3] == "/a b/c");
    });

    Test.add_func ("/command-template/optional-validation", () => {
        string? err;
        assert (CommandTemplate.validate_clear ("", out err));
        assert (err == null);
        assert (CommandTemplate.validate_clear ("   ", out err));
        assert (CommandTemplate.validate_clear ("wallpaper clear {output}", out err));
        assert (CommandTemplate.validate_clear ("wallpaper clear --all", out err));
        assert (!CommandTemplate.validate_clear ("echo {path}", out err));
        assert (err != null);
        assert (!CommandTemplate.validate_clear ("sh -c \"unterminated", out err));
        assert (err != null);

        assert (CommandTemplate.validate_no_placeholders ("", out err));
        assert (err == null);
        assert (CommandTemplate.validate_no_placeholders ("zpaper", out err));
        assert (CommandTemplate.validate_no_placeholders (
            "sh -c \"kill $(cat /tmp/pid)\"", out err));
        assert (!CommandTemplate.validate_no_placeholders ("zpaper -o {output}", out err));
        assert (err != null);
        assert (!CommandTemplate.validate_no_placeholders ("zpaper {path}", out err));
        assert (err != null);
        assert (!CommandTemplate.validate_no_placeholders ("sh -c \"unterminated", out err));
        assert (err != null);
    });
}

}
