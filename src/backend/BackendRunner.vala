namespace WallpaperPicker {

public class Invocation : Object {
    public string[] argv = new string[0];
    public string output = "";
}

public class BackendRunner : Object {
    public signal void applied (string path, string backend_name);
    public signal void failed (string path, string message);
    public signal void warning (string message);
    public signal void stop_completed (string backend_id, bool success, string message);

    private enum OpKind {
        NONE,
        APPLY,
        STOP
    }

    private class Request : Object {
        public string path = "";
        public Backend backend;
        public string selected_output = "all";
        public Gee.ArrayList<string> outputs = new Gee.ArrayList<string> ();
        public Gee.ArrayList<Backend> cleanup_backends = new Gee.ArrayList<Backend> ();
    }

    private class CleanupInvocation : Object {
        public string backend_name = "";
        public string[] argv = new string[0];
    }

    private class StopRequest : Object {
        public string backend_id = "";
        public string stop_command = "";
    }

    private ProcessStateStore store;
    private Gee.ArrayList<TrackedProcess> tracked = new Gee.ArrayList<TrackedProcess> ();
    private Gee.HashSet<int> stopping_pids = new Gee.HashSet<int> ();
    private OpKind op_kind = OpKind.NONE;
    private Request? pending = null;
    private Request? current_request = null;
    private Gee.ArrayList<Invocation>? current_invocations = null;
    private Gee.ArrayList<string>? current_warnings = null;
    private Gee.ArrayList<CleanupInvocation>? current_cleanups = null;
    private int current_cleanup_index = 0;
    private Gee.ArrayList<StopRequest> stop_queue = new Gee.ArrayList<StopRequest> ();
    private Subprocess? active_proc = null;
    private uint active_timeout_id = 0;
    private int flow_id = 0;
    private int step_id = 0;
    private int cleanup_timeout_ms;
    private int oneshot_timeout_ms;
    private int stop_timeout_ms;

    public BackendRunner (string? state_path = null,
                          int cleanup_timeout_ms = 3000,
                          int oneshot_timeout_ms = 10000,
                          int stop_timeout_ms = 5000) {
        this.store = new ProcessStateStore (state_path);
        this.cleanup_timeout_ms = cleanup_timeout_ms;
        this.oneshot_timeout_ms = oneshot_timeout_ms;
        this.stop_timeout_ms = stop_timeout_ms;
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

    public static Gee.ArrayList<Invocation>? plan_clear_invocations (
        string command, string selected_output, Gee.List<string> outputs,
        out string? error) {
        error = null;
        var result = new Gee.ArrayList<Invocation> ();
        if (command.strip () == "") {
            return result;
        }
        if (!CommandTemplate.validate_clear (command, out error)) {
            return null;
        }
        var argv = CommandTemplate.parse_argv (command);
        if (argv == null || argv.length == 0) {
            error = "清理命令无效";
            return null;
        }

        bool has_output = CommandTemplate.has_output (command);
        if (has_output) {
            if (selected_output == "all") {
                if (outputs.size == 0) {
                    error = "未找到可用显示器";
                    return null;
                }
                foreach (var output in outputs) {
                    var expanded = CommandTemplate.expand (command, "", output);
                    if (expanded == null) {
                        error = "清理命令无效";
                        return null;
                    }
                    var invocation = new Invocation ();
                    invocation.argv = expanded;
                    invocation.output = output;
                    result.add (invocation);
                }
            } else {
                var expanded = CommandTemplate.expand (
                    command, "", selected_output);
                if (expanded == null) {
                    error = "清理命令无效";
                    return null;
                }
                var invocation = new Invocation ();
                invocation.argv = expanded;
                invocation.output = selected_output;
                result.add (invocation);
            }
        } else {
            var expanded = CommandTemplate.expand (command, "", null);
            if (expanded == null) {
                error = "清理命令无效";
                return null;
            }
            var invocation = new Invocation ();
            invocation.argv = expanded;
            invocation.output = "";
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

    public static bool daemon_argv_matches (string[] recorded, string[] actual) {
        if (recorded.length == 0 || actual.length < recorded.length) {
            return false;
        }
        for (int i = 1; i < recorded.length; i++) {
            if (recorded[i] != actual[i]) {
                return false;
            }
        }
        if (recorded[0] == actual[0]) {
            return true;
        }
        if (recorded[0].has_prefix ("/") && actual[0].has_prefix ("/")) {
            string? resolved_recorded = Posix.realpath (recorded[0]);
            string r = resolved_recorded ?? recorded[0];
            string? resolved_actual = Posix.realpath (actual[0]);
            string a = resolved_actual ?? actual[0];
            return r == a;
        }
        return Path.get_basename (recorded[0]) == Path.get_basename (actual[0]);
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

    public static int find_existing_daemon (string[] argv) {
        if (argv.length == 0) {
            return 0;
        }
        int self = (int) Posix.getpid ();
        try {
            var dir = Dir.open ("/proc");
            string? name;
            while ((name = dir.read_name ()) != null) {
                if (name.length == 0 || name[0] < '0' || name[0] > '9') {
                    continue;
                }
                int pid = int.parse (name);
                if (pid <= 1 || pid == self) {
                    continue;
                }
                try {
                    var info = File.new_for_path (
                        "/proc/%d".printf (pid)).query_info (
                        FileAttribute.UNIX_UID, FileQueryInfoFlags.NONE, null);
                    if (info.get_attribute_uint32 (FileAttribute.UNIX_UID)
                        != (uint32) Posix.getuid ()) {
                        continue;
                    }
                } catch (Error e) {
                    continue;
                }
                var actual = read_cmdline (pid);
                if (actual == null) {
                    continue;
                }
                if (daemon_argv_matches (argv, actual)) {
                    return pid;
                }
            }
        } catch (FileError e) {
            return 0;
        }
        return 0;
    }

    public void apply (string path, Backend backend, string selected_output,
                       Gee.List<string> outputs,
                       Gee.List<Backend>? cleanup_backends = null) {
        var request = new Request ();
        request.path = path;
        request.backend = backend.clone ();
        request.selected_output = selected_output;
        foreach (var output in outputs) {
            request.outputs.add (output);
        }
        if (cleanup_backends != null) {
            foreach (var cleanup in cleanup_backends) {
                request.cleanup_backends.add (cleanup.clone ());
            }
        }

        if (op_kind == OpKind.NONE) {
            op_kind = OpKind.APPLY;
            start_request (request);
        } else {
            pending = request;
        }
    }

    public void stop_backend (string backend_id, string stop_command) {
        var stop = new StopRequest ();
        stop.backend_id = backend_id;
        stop.stop_command = stop_command;

        if (op_kind == OpKind.STOP) {
            stop_queue.add (stop);
            return;
        }
        if (op_kind == OpKind.APPLY) {
            cancel_apply ();
        }
        op_kind = OpKind.STOP;
        stop_queue.add (stop);
        run_next_stop ();
    }

    private void cancel_apply () {
        bool had_work = current_request != null || pending != null;
        flow_id++;
        step_id++;
        clear_timer ();
        kill_active_process ();
        pending = null;
        clear_current ();
        if (had_work) {
            warning ("已取消正在进行的操作");
        }
    }

    private void clear_timer () {
        if (active_timeout_id != 0) {
            Source.remove (active_timeout_id);
            active_timeout_id = 0;
        }
    }

    private void kill_active_process () {
        var proc = active_proc;
        active_proc = null;
        if (proc != null) {
            terminate_subprocess (proc);
        }
    }

    private void terminate_subprocess (Subprocess proc) {
        proc.send_signal (Posix.Signal.TERM);
        string? identifier = proc.get_identifier ();
        int pid = identifier != null ? int.parse (identifier) : 0;
        Timeout.add (400, () => {
            if (pid > 1 && read_cmdline (pid) != null) {
                proc.force_exit ();
            }
            return false;
        });
    }

    private void clear_current () {
        current_request = null;
        current_invocations = null;
        current_warnings = null;
        current_cleanups = null;
        current_cleanup_index = 0;
    }

    private void run_next_stop () {
        if (stop_queue.is_empty) {
            op_kind = OpKind.NONE;
            start_pending ();
            return;
        }
        flow_id++;
        step_id++;
        clear_timer ();
        kill_active_process ();
        var stop = stop_queue.get (0);
        stop_queue.remove_at (0);
        run_stop_command (stop);
    }

    private void start_pending () {
        if (pending == null) {
            return;
        }
        var next = pending;
        pending = null;
        op_kind = OpKind.APPLY;
        start_request (next);
    }

    private void finish_stop (string backend_id, bool success, string message) {
        active_timeout_id = 0;
        stop_completed (backend_id, success, message);
        run_next_stop ();
    }

    private void run_stop_command (StopRequest stop) {
        int flow = flow_id;
        if (stop.stop_command.strip () == "") {
            stop_tracked_for_backend (stop, true, "");
            return;
        }
        string? error;
        if (!CommandTemplate.validate_no_placeholders (stop.stop_command, out error)) {
            stop_tracked_for_backend (
                stop, false, "停止命令无效：" + (error ?? "无法解析"));
            return;
        }
        var argv = CommandTemplate.parse_argv (stop.stop_command);
        if (argv == null || argv.length == 0) {
            stop_tracked_for_backend (stop, false, "停止命令无效");
            return;
        }

        var launcher = new SubprocessLauncher (
            SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        Subprocess proc;
        try {
            proc = launcher.spawnv (argv);
        } catch (Error e) {
            stop_tracked_for_backend (
                stop, false, "无法启动停止命令：" + e.message);
            return;
        }

        active_proc = proc;
        step_id++;
        int step = step_id;
        uint timer_id = 0;
        timer_id = Timeout.add (stop_timeout_ms, () => {
            if (flow != flow_id || step != step_id) {
                return false;
            }
            if (active_timeout_id == timer_id) {
                active_timeout_id = 0;
            }
            step_id++;
            if (active_proc == proc) {
                active_proc = null;
            }
            terminate_subprocess (proc);
            stop_tracked_for_backend (stop, false, "停止命令超时");
            return false;
        });
        active_timeout_id = timer_id;

        proc.communicate_utf8_async.begin (null, null, (obj, res) => {
            string? stdout_buf = null;
            string? stderr_buf = null;
            try {
                proc.communicate_utf8_async.end (
                    res, out stdout_buf, out stderr_buf);
            } catch (Error e) {
            }
            if (flow != flow_id || step != step_id) {
                return;
            }
            if (active_timeout_id == timer_id) {
                active_timeout_id = 0;
            }
            if (active_proc == proc) {
                active_proc = null;
            }
            if (proc.get_successful ()) {
                stop_tracked_for_backend (stop, true, "");
                return;
            }
            string message = "停止命令失败";
            string line = first_line (stderr_buf);
            if (line != "") {
                message += "：" + line;
            }
            stop_tracked_for_backend (stop, false, message);
        });
    }

    private void stop_tracked_for_backend (StopRequest stop, bool success,
                                           string message) {
        var to_stop = new Gee.ArrayList<int> ();
        for (int i = tracked.size - 1; i >= 0; i--) {
            var tracked_process = tracked.get (i);
            if (tracked_process.backend_id != stop.backend_id) {
                continue;
            }
            var actual = read_cmdline (tracked_process.pid);
            if (actual != null && tracked_process.pid > 1
                && tracked_process.pid != (int) Posix.getpid ()
                && cmdline_matches (tracked_process.argv, actual)) {
                Posix.kill (tracked_process.pid, Posix.Signal.TERM);
                stopping_pids.add (tracked_process.pid);
                to_stop.add (tracked_process.pid);
            }
            tracked.remove_at (i);
        }
        save_state ();

        if (to_stop.size == 0) {
            finish_stop (stop.backend_id, success, message);
            return;
        }

        int flow = flow_id;
        int64 start_us = get_monotonic_time ();
        active_timeout_id = Timeout.add (100, () => {
            if (flow != flow_id) {
                active_timeout_id = 0;
                return false;
            }
            var remaining = new Gee.ArrayList<int> ();
            foreach (var pid in to_stop) {
                if (read_cmdline (pid) != null) {
                    remaining.add (pid);
                }
            }
            if (remaining.size == 0 || get_monotonic_time () - start_us >= 2000000) {
                active_timeout_id = 0;
                foreach (var pid in remaining) {
                    Posix.kill (pid, Posix.Signal.KILL);
                }
                finish_stop (stop.backend_id, success, message);
                return false;
            }
            to_stop = remaining;
            return true;
        });
    }

    private void start_request (Request request) {
        flow_id++;
        step_id++;
        clear_timer ();
        active_proc = null;
        int flow = flow_id;

        string? error;
        var invocations = plan_invocations (
            request.backend.command, request.path, request.selected_output,
            request.outputs, out error);
        if (invocations == null) {
            failed (request.path, error ?? "无法生成后端命令");
            finish_apply ();
            return;
        }

        merge_state ();

        var warnings = new Gee.ArrayList<string> ();
        var to_stop = new Gee.ArrayList<int> ();
        for (int i = tracked.size - 1; i >= 0; i--) {
            var tracked_process = tracked.get (i);
            if (tracked_process.role != TrackedRole.WALLPAPER) {
                continue;
            }
            var actual = read_cmdline (tracked_process.pid);
            if (actual != null && tracked_process.pid > 1
                && tracked_process.pid != (int) Posix.getpid ()
                && cmdline_matches (tracked_process.argv, actual)) {
                Posix.kill (tracked_process.pid, Posix.Signal.TERM);
                stopping_pids.add (tracked_process.pid);
                to_stop.add (tracked_process.pid);
            }
            tracked.remove_at (i);
        }

        if (to_stop.size == 0) {
            save_state ();
            prepare_request (request, invocations, warnings);
            return;
        }

        int64 start_us = get_monotonic_time ();
        active_timeout_id = Timeout.add (100, () => {
            if (flow != flow_id) {
                return false;
            }
            var remaining = new Gee.ArrayList<int> ();
            foreach (var pid in to_stop) {
                if (read_cmdline (pid) != null) {
                    remaining.add (pid);
                }
            }
            if (remaining.size == 0 || get_monotonic_time () - start_us >= 2000000) {
                active_timeout_id = 0;
                foreach (var pid in remaining) {
                    Posix.kill (pid, Posix.Signal.KILL);
                }
                save_state ();
                prepare_request (request, invocations, warnings);
                return false;
            }
            to_stop = remaining;
            return true;
        });
    }

    private void prepare_request (Request request,
                                  Gee.ArrayList<Invocation> invocations,
                                  Gee.ArrayList<string> warnings) {
        current_request = request;
        current_invocations = invocations;
        current_warnings = warnings;
        ensure_daemon ();
    }

    private void ensure_daemon () {
        var request = current_request;
        var warnings = current_warnings;
        int flow = flow_id;
        string command = request.backend.daemon_command;
        if (command.strip () == "") {
            run_cleanups (flow);
            return;
        }
        string? daemon_error;
        if (!CommandTemplate.validate_no_placeholders (command, out daemon_error)
            || CommandTemplate.parse_argv (command) == null) {
            warnings.add ("守护命令无效：%s（%s）".printf (
                request.backend.name, daemon_error ?? "无法解析"));
            run_cleanups (flow);
            return;
        }
        string[] argv = CommandTemplate.parse_argv (command);

        foreach (var tracked_process in tracked) {
            if (tracked_process.role != TrackedRole.DAEMON
                || tracked_process.backend_id != request.backend.id) {
                continue;
            }
            var actual = read_cmdline (tracked_process.pid);
            if (actual != null && tracked_process.pid > 1
                && tracked_process.pid != (int) Posix.getpid ()
                && cmdline_matches (tracked_process.argv, actual)) {
                run_cleanups (flow);
                return;
            }
        }

        if (find_existing_daemon (argv) > 0) {
            run_cleanups (flow);
            return;
        }

        var launcher = new SubprocessLauncher (
            SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        Subprocess proc;
        try {
            proc = launcher.spawnv (argv);
        } catch (Error e) {
            warnings.add ("无法启动守护命令 %s：%s".printf (
                request.backend.name, e.message));
            run_cleanups (flow);
            return;
        }
        string? identifier = proc.get_identifier ();
        if (identifier == null) {
            warnings.add ("无法启动守护命令 %s：无法获取进程 ID".printf (
                request.backend.name));
            run_cleanups (flow);
            return;
        }
        int pid = int.parse (identifier);
        stopping_pids.remove (pid);
        active_proc = proc;

        bool decided = false;
        uint timer_id = 0;
        timer_id = Timeout.add (500, () => {
            if (flow != flow_id) {
                return false;
            }
            if (active_timeout_id == timer_id) {
                active_timeout_id = 0;
            }
            if (decided) {
                return false;
            }
            decided = true;
            if (active_proc == proc) {
                active_proc = null;
            }
            var tracked_process = new TrackedProcess ();
            tracked_process.pid = pid;
            tracked_process.output = "";
            tracked_process.backend_id = request.backend.id;
            var actual = read_cmdline (pid);
            tracked_process.argv = actual != null ? actual : argv;
            tracked_process.role = TrackedRole.DAEMON;
            tracked.add (tracked_process);
            save_state ();
            run_cleanups (flow);
            return false;
        });
        active_timeout_id = timer_id;

        proc.communicate_utf8_async.begin (null, null, (obj, res) => {
            string? stdout_buf = null;
            string? stderr_buf = null;
            try {
                proc.communicate_utf8_async.end (
                    res, out stdout_buf, out stderr_buf);
            } catch (Error e) {
            }
            if (!decided) {
                if (flow != flow_id) {
                    return;
                }
                decided = true;
                if (active_timeout_id == timer_id) {
                    active_timeout_id = 0;
                }
                if (active_proc == proc) {
                    active_proc = null;
                }
                if (!proc.get_successful ()) {
                    string message = "守护命令失败";
                    string line = first_line (stderr_buf);
                    if (line != "") {
                        message += "：" + line;
                    }
                    warnings.add (message);
                }
                run_cleanups (flow);
                return;
            }
            remove_tracked (pid);
            stopping_pids.remove (pid);
            save_state ();
        });
    }

    private void run_cleanups (int flow) {
        if (flow != flow_id) {
            return;
        }
        var request = current_request;
        var warnings = current_warnings;
        current_cleanups = new Gee.ArrayList<CleanupInvocation> ();
        foreach (var backend in request.cleanup_backends) {
            if (backend.id == request.backend.id
                || backend.clear_command.strip () == "") {
                continue;
            }
            string? error;
            var invocations = plan_clear_invocations (
                backend.clear_command, request.selected_output,
                request.outputs, out error);
            if (invocations == null) {
                warnings.add ("清理命令无效（%s）：%s".printf (
                    backend.name, error ?? "无法解析"));
                continue;
            }
            foreach (var invocation in invocations) {
                var cleanup = new CleanupInvocation ();
                cleanup.backend_name = backend.name;
                cleanup.argv = invocation.argv;
                current_cleanups.add (cleanup);
            }
        }
        current_cleanup_index = 0;
        run_next_cleanup (flow);
    }

    private void run_next_cleanup (int flow) {
        if (flow != flow_id) {
            return;
        }
        var cleanups = current_cleanups;
        var warnings = current_warnings;
        if (current_cleanup_index >= cleanups.size) {
            spawn_invocations (flow, current_request, current_invocations, warnings);
            return;
        }
        var current = cleanups.get (current_cleanup_index);
        current_cleanup_index++;
        var launcher = new SubprocessLauncher (
            SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        Subprocess proc;
        try {
            proc = launcher.spawnv (current.argv);
        } catch (Error e) {
            warnings.add ("清理命令启动失败（%s）：%s".printf (
                current.backend_name, e.message));
            run_next_cleanup (flow);
            return;
        }

        active_proc = proc;
        step_id++;
        int step = step_id;
        uint timer_id = 0;
        timer_id = Timeout.add (cleanup_timeout_ms, () => {
            if (flow != flow_id || step != step_id) {
                return false;
            }
            if (active_timeout_id == timer_id) {
                active_timeout_id = 0;
            }
            step_id++;
            if (active_proc == proc) {
                active_proc = null;
            }
            terminate_subprocess (proc);
            warnings.add ("清理命令超时（%s）".printf (current.backend_name));
            run_next_cleanup (flow);
            return false;
        });
        active_timeout_id = timer_id;

        proc.communicate_utf8_async.begin (null, null, (obj, res) => {
            string? stdout_buf = null;
            string? stderr_buf = null;
            try {
                proc.communicate_utf8_async.end (
                    res, out stdout_buf, out stderr_buf);
            } catch (Error e) {
            }
            if (flow != flow_id || step != step_id) {
                return;
            }
            if (active_timeout_id == timer_id) {
                active_timeout_id = 0;
            }
            if (active_proc == proc) {
                active_proc = null;
            }
            if (!proc.get_successful ()) {
                string message = "清理命令失败（%s）".printf (
                    current.backend_name);
                string line = first_line (stderr_buf);
                if (line != "") {
                    message += "：" + line;
                }
                warnings.add (message);
            }
            run_next_cleanup (flow);
        });
    }

    private void emit_warnings (Gee.ArrayList<string> warnings) {
        foreach (var message in warnings) {
            warning (message);
        }
    }

    private void emit_success (Request request, Gee.ArrayList<string> warnings) {
        applied (request.path, request.backend.name);
        emit_warnings (warnings);
    }

    private void emit_failure (Request request, string message,
                               Gee.ArrayList<string> warnings) {
        failed (request.path, message);
        emit_warnings (warnings);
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

    private void spawn_invocations (int flow, Request request,
                                    Gee.ArrayList<Invocation> invocations,
                                    Gee.ArrayList<string> warnings) {
        if (flow != flow_id) {
            return;
        }
        if (request.backend.mode == BackendMode.PERSISTENT) {
            bool all_ok = true;
            foreach (var invocation in invocations) {
                if (!start_persistent_one (request, invocation, warnings)) {
                    all_ok = false;
                    break;
                }
            }
            if (all_ok) {
                emit_success (request, warnings);
            }
            finish_apply ();
        } else {
            run_oneshot (flow, request, invocations, 0, warnings);
        }
    }

    private void run_oneshot (int flow, Request request,
                              Gee.ArrayList<Invocation> invocations,
                              int index,
                              Gee.ArrayList<string> warnings) {
        if (flow != flow_id) {
            return;
        }
        if (index >= invocations.size) {
            emit_success (request, warnings);
            finish_apply ();
            return;
        }

        var invocation = invocations.get (index);
        var launcher = new SubprocessLauncher (
            SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        Subprocess proc;
        try {
            proc = launcher.spawnv (invocation.argv);
        } catch (Error e) {
            emit_failure (request, "无法启动后端 %s：%s".printf (
                request.backend.name, e.message), warnings);
            finish_apply ();
            return;
        }

        active_proc = proc;
        step_id++;
        int step = step_id;
        uint timer_id = 0;
        timer_id = Timeout.add (oneshot_timeout_ms, () => {
            if (flow != flow_id || step != step_id) {
                return false;
            }
            if (active_timeout_id == timer_id) {
                active_timeout_id = 0;
            }
            step_id++;
            if (active_proc == proc) {
                active_proc = null;
            }
            terminate_subprocess (proc);
            emit_failure (request,
                "后端 %s 执行超时：命令未退出；若命令会持续运行，请将运行方式改为“保持运行”或配置守护命令".printf (
                    request.backend.name), warnings);
            finish_apply ();
            return false;
        });
        active_timeout_id = timer_id;

        proc.communicate_utf8_async.begin (null, null, (obj, res) => {
            string? stdout_buf = null;
            string? stderr_buf = null;
            try {
                proc.communicate_utf8_async.end (res, out stdout_buf, out stderr_buf);
            } catch (Error e) {
            }
            if (flow != flow_id || step != step_id) {
                return;
            }
            if (active_timeout_id == timer_id) {
                active_timeout_id = 0;
            }
            if (active_proc == proc) {
                active_proc = null;
            }

            if (!proc.get_successful ()) {
                emit_failure (request, format_failure (
                    request.backend.name, invocation.output, proc, stderr_buf),
                    warnings);
                finish_apply ();
                return;
            }
            run_oneshot (flow, request, invocations, index + 1, warnings);
        });
    }

    private bool start_persistent_one (Request request, Invocation invocation,
                                       Gee.ArrayList<string> warnings) {
        var launcher = new SubprocessLauncher (
            SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        Subprocess proc;
        try {
            proc = launcher.spawnv (invocation.argv);
        } catch (Error e) {
            emit_failure (request, "无法启动后端 %s：%s".printf (
                request.backend.name, e.message), warnings);
            return false;
        }

        string? identifier = proc.get_identifier ();
        if (identifier == null) {
            emit_failure (request, "无法启动后端 %s：无法获取进程 ID".printf (
                request.backend.name), warnings);
            return false;
        }
        int pid = int.parse (identifier);
        stopping_pids.remove (pid);

        var tracked_process = new TrackedProcess ();
        tracked_process.pid = pid;
        tracked_process.output = invocation.output;
        tracked_process.backend_id = request.backend.id;
        tracked_process.argv = invocation.argv;
        tracked_process.role = TrackedRole.WALLPAPER;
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

    private void finish_apply () {
        clear_timer ();
        clear_current ();
        op_kind = OpKind.NONE;
        start_pending ();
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
