namespace WallpaperPicker {

public class Invocation : Object {
    public string[] argv = new string[0];
    public string output = "";
}

public class BackendRunner : Object {
    public signal void applied (string path, string backend_name);
    public signal void failed (string path, string message);

    private class Request : Object {
        public string path = "";
        public Backend backend;
        public string selected_output = "all";
        public Gee.ArrayList<string> outputs = new Gee.ArrayList<string> ();
    }

    private ProcessStateStore store;
    private Gee.ArrayList<TrackedProcess> tracked = new Gee.ArrayList<TrackedProcess> ();
    private Gee.HashSet<int> stopping_pids = new Gee.HashSet<int> ();
    private bool busy = false;
    private Request? pending = null;

    public BackendRunner (string? state_path = null) {
        store = new ProcessStateStore (state_path);
    }

    public static Gee.ArrayList<Invocation>? plan_invocations (
        string command, string path, string selected_output,
        Gee.List<string> outputs, out string? error) {
        error = null;

        if (outputs.size == 0) {
            error = "未找到可用显示器";
            return null;
        }

        bool has_output = CommandTemplate.has_output (command);
        var result = new Gee.ArrayList<Invocation> ();

        if (selected_output == "all") {
            if (has_output) {
                foreach (var output in outputs) {
                    var argv = CommandTemplate.expand (command, path, output);
                    if (argv == null) {
                        error = "命令模板无效";
                        return null;
                    }
                    var invocation = new Invocation ();
                    invocation.argv = argv;
                    invocation.output = output;
                    result.add (invocation);
                }
            } else {
                var argv = CommandTemplate.expand (command, path, null);
                if (argv == null) {
                    error = "命令模板无效";
                    return null;
                }
                var invocation = new Invocation ();
                invocation.argv = argv;
                invocation.output = "";
                result.add (invocation);
            }
        } else {
            if (!has_output) {
                error = "当前后端未使用 {output}，无法指定显示器";
                return null;
            }
            var argv = CommandTemplate.expand (command, path, selected_output);
            if (argv == null) {
                error = "命令模板无效";
                return null;
            }
            var invocation = new Invocation ();
            invocation.argv = argv;
            invocation.output = selected_output;
            result.add (invocation);
        }
        return result;
    }

    public static bool cmdline_matches (string[] recorded, string[] actual) {
        if (recorded.length == 0 || recorded.length != actual.length) {
            return false;
        }
        for (int i = 0; i < recorded.length; i++) {
            if (recorded[i] != actual[i]) {
                return false;
            }
        }
        return true;
    }

    public static string[]? read_cmdline (int pid) {
        if (pid <= 0) {
            return null;
        }
        string path = "/proc/%d/cmdline".printf (pid);
        uint8[] contents;
        try {
            var file = File.new_for_path (path);
            string? etag;
            file.load_contents (null, out contents, out etag);
        } catch (Error e) {
            return null;
        }
        if (contents.length == 0) {
            return null;
        }

        var args = new Gee.ArrayList<string> ();
        var builder = new StringBuilder ();
        for (int i = 0; i < contents.length; i++) {
            if (contents[i] == 0) {
                if (builder.len > 0) {
                    args.add (builder.str);
                    builder = new StringBuilder ();
                }
            } else {
                builder.append_c ((char) contents[i]);
            }
        }
        if (builder.len > 0) {
            args.add (builder.str);
        }
        if (args.is_empty) {
            return null;
        }

        var result = new string[args.size];
        for (int i = 0; i < args.size; i++) {
            result[i] = args.get (i);
        }
        return result;
    }

    public void apply (string path, Backend backend, string selected_output,
                       Gee.List<string> outputs) {
        var request = new Request ();
        request.path = path;
        request.backend = backend.clone ();
        request.selected_output = selected_output;
        foreach (var output in outputs) {
            request.outputs.add (output);
        }

        if (busy) {
            pending = request;
            return;
        }
        busy = true;
        start_request (request);
    }

    private void start_request (Request request) {
        string? error;
        var invocations = plan_invocations (
            request.backend.command, request.path, request.selected_output,
            request.outputs, out error);
        if (invocations == null) {
            failed (request.path, error ?? "无法生成后端命令");
            finish_request ();
            return;
        }

        merge_state ();

        var to_stop = new Gee.ArrayList<int> ();
        foreach (var tracked_process in tracked) {
            var actual = read_cmdline (tracked_process.pid);
            if (actual != null && tracked_process.pid > 1
                && tracked_process.pid != (int) Posix.getpid ()
                && cmdline_matches (tracked_process.argv, actual)) {
                Posix.kill (tracked_process.pid, Posix.SIGTERM);
                stopping_pids.add (tracked_process.pid);
                to_stop.add (tracked_process.pid);
            }
        }
        tracked.clear ();

        if (to_stop.size == 0) {
            save_state ();
            spawn_invocations (request, invocations);
            return;
        }

        int64 start_us = get_monotonic_time ();
        Timeout.add (100, () => {
            var remaining = new Gee.ArrayList<int> ();
            foreach (var pid in to_stop) {
                if (read_cmdline (pid) != null) {
                    remaining.add (pid);
                }
            }
            if (remaining.size == 0 || get_monotonic_time () - start_us >= 2000000) {
                foreach (var pid in remaining) {
                    Posix.kill (pid, Posix.SIGKILL);
                }
                save_state ();
                spawn_invocations (request, invocations);
                return false;
            }
            to_stop = remaining;
            return true;
        });
    }

    private void merge_state () {
        foreach (var saved in store.load ()) {
            bool exists = false;
            foreach (var mine in tracked) {
                if (mine.pid == saved.pid) {
                    exists = true;
                    break;
                }
            }
            if (!exists) {
                tracked.add (saved);
            }
        }
    }

    private void spawn_invocations (Request request, Gee.ArrayList<Invocation> invocations) {
        if (request.backend.mode == BackendMode.PERSISTENT) {
            bool all_ok = true;
            foreach (var invocation in invocations) {
                if (!start_persistent_one (request, invocation)) {
                    all_ok = false;
                    break;
                }
            }
            if (all_ok) {
                applied (request.path, request.backend.name);
            }
            finish_request ();
        } else {
            run_oneshot (request, invocations, 0);
        }
    }

    private void run_oneshot (Request request, Gee.ArrayList<Invocation> invocations, int index) {
        if (index >= invocations.size) {
            applied (request.path, request.backend.name);
            finish_request ();
            return;
        }

        var invocation = invocations.get (index);
        var launcher = new SubprocessLauncher (
            SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        Subprocess proc;
        try {
            proc = launcher.spawnv (invocation.argv);
        } catch (Error e) {
            failed (request.path, "无法启动后端 %s：%s".printf (request.backend.name, e.message));
            finish_request ();
            return;
        }

        proc.communicate_utf8_async.begin (null, null, (obj, res) => {
            string? stdout_buf = null;
            string? stderr_buf = null;
            try {
                proc.communicate_utf8_async.end (res, out stdout_buf, out stderr_buf);
            } catch (Error e) {
            }

            if (!proc.get_successful ()) {
                failed (request.path, format_failure (
                    request.backend.name, invocation.output, proc, stderr_buf));
                finish_request ();
                return;
            }
            run_oneshot (request, invocations, index + 1);
        });
    }

    private bool start_persistent_one (Request request, Invocation invocation) {
        var launcher = new SubprocessLauncher (
            SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        Subprocess proc;
        try {
            proc = launcher.spawnv (invocation.argv);
        } catch (Error e) {
            failed (request.path, "无法启动后端 %s：%s".printf (request.backend.name, e.message));
            return false;
        }

        string? identifier = proc.get_identifier ();
        if (identifier == null) {
            failed (request.path, "无法启动后端 %s：无法获取进程 ID".printf (request.backend.name));
            return false;
        }
        int pid = int.parse (identifier);
        stopping_pids.remove (pid);

        var tracked_process = new TrackedProcess ();
        tracked_process.pid = pid;
        tracked_process.output = invocation.output;
        tracked_process.backend_id = request.backend.id;
        tracked_process.argv = invocation.argv;
        tracked.add (tracked_process);
        save_state ();

        string output = invocation.output;
        proc.communicate_utf8_async.begin (null, null, (obj, res) => {
            string? stdout_buf = null;
            string? stderr_buf = null;
            try {
                proc.communicate_utf8_async.end (res, out stdout_buf, out stderr_buf);
            } catch (Error e) {
            }

            remove_tracked (pid);
            save_state ();
            if (stopping_pids.remove (pid)) {
                return;
            }

            string message = output != ""
                ? "后端已退出（%s）".printf (output)
                : "后端已退出";
            string line = first_line (stderr_buf);
            if (line != "") {
                message += "：" + line;
            }
            failed (request.path, message);
        });
        return true;
    }

    private void finish_request () {
        if (pending != null) {
            var next = pending;
            pending = null;
            start_request (next);
        } else {
            busy = false;
        }
    }

    private void remove_tracked (int pid) {
        for (int i = tracked.size - 1; i >= 0; i--) {
            if (tracked.get (i).pid == pid) {
                tracked.remove_at (i);
            }
        }
    }

    private void save_state () {
        if (!store.save (tracked)) {
            printerr ("无法保存后端进程状态\n");
        }
    }

    private static string first_line (string? text) {
        if (text == null) {
            return "";
        }
        foreach (var line in text.split ("\n")) {
            string trimmed = line.strip ();
            if (trimmed != "") {
                return trimmed;
            }
        }
        return "";
    }

    private static string format_failure (string backend_name, string output,
                                          Subprocess proc, string? stderr_buf) {
        string exit_desc;
        if (proc.get_if_signaled ()) {
            exit_desc = "被信号 %d 终止".printf (proc.get_term_sig ());
        } else {
            exit_desc = "退出码 %d".printf (proc.get_exit_status ());
        }
        string message = output != ""
            ? "后端 %s 在 %s 上执行失败（%s）".printf (backend_name, output, exit_desc)
            : "后端 %s 执行失败（%s）".printf (backend_name, exit_desc);
        string line = first_line (stderr_buf);
        if (line != "") {
            message += "：" + line;
        }
        return message;
    }
}

}
