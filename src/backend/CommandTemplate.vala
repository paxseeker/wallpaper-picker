namespace WallpaperPicker {

public class CommandTemplate : Object {
    public const string PATH_PLACEHOLDER = "{path}";
    public const string OUTPUT_PLACEHOLDER = "{output}";

    public static string[]? parse_argv (string command) {
        try {
            string[] argv;
            Shell.parse_argv (command, out argv);
            return argv;
        } catch (ShellError e) {
            return null;
        }
    }

    public static bool validate (string command, out string? error) {
        error = null;
        if (command.strip () == "") {
            error = "命令模板不能为空";
            return false;
        }
        var argv = parse_argv (command);
        if (argv == null || argv.length == 0) {
            error = "命令模板引号或转义不完整";
            return false;
        }
        foreach (var token in argv) {
            if (token.contains (PATH_PLACEHOLDER)) {
                return true;
            }
        }
        error = "命令模板必须包含 {path}";
        return false;
    }

    public static bool validate_clear (string command, out string? error) {
        error = null;
        if (command.strip () == "") {
            return true;
        }
        var argv = parse_argv (command);
        if (argv == null || argv.length == 0) {
            error = "命令模板引号或转义不完整";
            return false;
        }
        foreach (var token in argv) {
            if (token.contains (PATH_PLACEHOLDER)) {
                error = "清理命令不支持 {path}";
                return false;
            }
        }
        return true;
    }

    public static bool validate_no_placeholders (string command, out string? error) {
        error = null;
        if (command.strip () == "") {
            return true;
        }
        var argv = parse_argv (command);
        if (argv == null || argv.length == 0) {
            error = "命令模板引号或转义不完整";
            return false;
        }
        foreach (var token in argv) {
            if (token.contains (PATH_PLACEHOLDER)
                || token.contains (OUTPUT_PLACEHOLDER)) {
                error = "该命令不支持占位符";
                return false;
            }
        }
        return true;
    }

    public static bool has_output (string command) {
        var argv = parse_argv (command);
        if (argv == null) {
            return false;
        }
        foreach (var token in argv) {
            if (token.contains (OUTPUT_PLACEHOLDER)) {
                return true;
            }
        }
        return false;
    }

    public static string[]? expand (string command, string path, string? output) {
        var argv = parse_argv (command);
        if (argv == null) {
            return null;
        }
        var result = new string[argv.length];
        for (int i = 0; i < argv.length; i++) {
            result[i] = substitute (argv[i], path, output);
        }
        return result;
    }

    public static string substitute (string token, string path, string? output) {
        var builder = new StringBuilder ();
        int i = 0;
        int length = token.length;
        while (i < length) {
            if (matches_at (token, i, PATH_PLACEHOLDER)) {
                builder.append (path);
                i += PATH_PLACEHOLDER.length;
            } else if (matches_at (token, i, OUTPUT_PLACEHOLDER)) {
                if (output != null) {
                    builder.append (output);
                }
                i += OUTPUT_PLACEHOLDER.length;
            } else {
                builder.append_c (token[i]);
                i++;
            }
        }
        return builder.str;
    }

    private static bool matches_at (string text, int position, string needle) {
        if (position + needle.length > text.length) {
            return false;
        }
        for (int j = 0; j < needle.length; j++) {
            if (text[position + j] != needle[j]) {
                return false;
            }
        }
        return true;
    }
}

}
