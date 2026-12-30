using WallpaperPicker;

namespace WallpaperPickerTests {

private class RunnerProbe : Object {
    public BackendRunner runner;
    public MainLoop loop;
    public string? last_path = null;
    public string? last_applied = null;
    public string? last_failed = null;
    public int applied_count = 0;
    public int failed_count = 0;
    public bool timed_out = false;
    public Gee.ArrayList<string> warnings = new Gee.ArrayList<string> ();

    public RunnerProbe (BackendRunner runner) {
        this.runner = runner;
        this.loop = new MainLoop ();
        runner.applied.connect ((path, name) => {
            applied_count++;
            last_path = path;
            last_applied = name;
            loop.quit ();
        });
        runner.failed.connect ((path, msg) => {
            failed_count++;
            last_path = path;
            last_failed = msg;
            loop.quit ();
        });
        runner.warning.connect ((msg) => {
            warnings.add (msg);
        });
    }

    public void apply_and_wait (string path, Backend backend, string selected_output,
                                Gee.List<string> outputs,
                                Gee.List<Backend>? cleanup_backends = null) {
        timed_out = false;
        last_path = null;
        last_applied = null;
        last_failed = null;
        warnings.clear ();
        int before = applied_count + failed_count;

        uint tid = 0;
        tid = Timeout.add_seconds (6, () => {
            timed_out = true;
            tid = 0;
            loop.quit ();
            return false;
        });
        Idle.add (() => {
            runner.apply (path, backend, selected_output, outputs, cleanup_backends);
            return false;
        });
        loop.run ();
        if (tid != 0) {
            Source.remove (tid);
            tid = 0;
        }
        assert (!timed_out);
        assert (applied_count + failed_count == before + 1);
    }
}

private string make_script (string root, string name, string content) {
    string path = Path.build_filename (root, name);
    write_file (path, content);
    assert (Posix.chmod (path, 0755) == 0);
    return path;
}

private BackendRunner make_runner (int cleanup_ms = 3000,
                                   int observe_ms = 100,
                                   int stop_ms = 5000,
                                   int daemon_ms = 100) {
    return new BackendRunner (cleanup_ms, observe_ms, stop_ms, daemon_ms);
}

private void spin_wait (int ms) {
    var loop = new MainLoop ();
    bool fired = false;
    Timeout.add (ms, () => {
        fired = true;
        loop.quit ();
        return false;
    });
    loop.run ();
    assert (fired);
}

private class StopProbe : Object {
    public MainLoop loop = new MainLoop ();
    public bool done = false;
    public bool success = false;
    public string message = "";

    public StopProbe (BackendRunner runner, string target_id) {
        runner.stop_completed.connect ((backend_id, ok, msg) => {
            if (backend_id == target_id) {
                done = true;
                success = ok;
                message = msg;
                loop.quit ();
            }
        });
    }

    public void stop_and_wait (BackendRunner runner, string backend_id, string command) {
        done = false;
        success = false;
        message = "";
        bool timed_out = false;
        uint tid = 0;
        tid = Timeout.add_seconds (6, () => {
            timed_out = true;
            tid = 0;
            loop.quit ();
            return false;
        });
        Idle.add (() => {
            runner.stop_backend (backend_id, command);
            return false;
        });
        loop.run ();
        if (tid != 0) {
            Source.remove (tid);
            tid = 0;
        }
        assert (!timed_out);
        assert (done);
    }
}

private string read_text (string path) {
    string contents = "";
    if (FileUtils.test (path, FileTest.EXISTS)) {
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
        }
    }
    return contents;
}

private void wait_until_gone (int pid) {
    for (int i = 0; i < 100; i++) {
        if (BackendRunner.read_cmdline (pid) == null) {
            return;
        }
        Thread.usleep (20000);
    }
    assert (BackendRunner.read_cmdline (pid) == null);
}

private void wait_for_file (string path) {
    for (int i = 0; i < 100; i++) {
        if (read_text (path) != "") {
            return;
        }
        Thread.usleep (20000);
    }
    assert (read_text (path) != "");
}

private int count_nonempty_lines (string text) {
    int count = 0;
    foreach (var line in text.split ("\n")) {
        if (line.strip () != "") {
            count++;
        }
    }
    return count;
}

private void wait_for_lines (string path, int expected) {
    for (int i = 0; i < 100; i++) {
        if (count_nonempty_lines (read_text (path)) >= expected) {
            return;
        }
        Thread.usleep (20000);
    }
    assert (count_nonempty_lines (read_text (path)) >= expected);
}

private int count_substring (string text, string needle) {
    int count = 0;
    int start = 0;
    while (true) {
        int index = text.index_of (needle, start);
        if (index < 0) {
            break;
        }
        count++;
        start = index + needle.length;
    }
    return count;
}

public static void add_backend_runner_tests () {
    Test.add_func ("/runner/plan", () => {
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");
        outs.add ("eDP-1");
        string? err;
        var inv = BackendRunner.plan_invocations (
            "swaybg -o {output} -i {path}", "/w/a b.png", "all", outs, out err);
        assert (inv != null && inv.size == 2);
        assert (inv.get (0).output == "DP-1" && inv.get (0).argv[2] == "DP-1"
                && inv.get (0).argv[4] == "/w/a b.png");
        assert (inv.get (1).output == "eDP-1" && inv.get (1).argv[2] == "eDP-1");

        inv = BackendRunner.plan_invocations (
            "swaybg -o {output} -i {path}", "/w/a b.png", "DP-1", outs, out err);
        assert (inv != null && inv.size == 1 && inv.get (0).argv[2] == "DP-1");

        inv = BackendRunner.plan_invocations (
            "swaybg -i {path}", "/w/a.png", "all", outs, out err);
        assert (inv != null && inv.size == 1 && inv.get (0).output == ""
                && inv.get (0).argv[2] == "/w/a.png");

        inv = BackendRunner.plan_invocations (
            "swaybg -i {path}", "/w/a.png", "DP-1", outs, out err);
        assert (inv == null && err != null && err.contains ("{output}"));

        var empty = new Gee.ArrayList<string> ();
        inv = BackendRunner.plan_invocations (
            "swaybg -i {path}", "/w/a.png", "all", empty, out err);
        assert (inv == null && err != null && err.contains ("未找到可用显示器"));
    });

    Test.add_func ("/runner/daemon-argv-matches", () => {
        string[] bare = {"zpaper"};
        string[] path = {"/nix/store/abc/bin/zpaper"};
        string[] with_arg = {"/nix/store/abc/bin/zpaper", "--config"};
        assert (BackendRunner.daemon_argv_matches (bare, bare));
        assert (BackendRunner.daemon_argv_matches (bare, path));
        assert (BackendRunner.daemon_argv_matches (bare, with_arg));
        assert (!BackendRunner.daemon_argv_matches (with_arg, path));
        string[] abs = {"wallpaper", "daemon", "--background"};
        string[] ext = {"/nix/store/abc/bin/wallpaper", "daemon", "--background"};
        assert (BackendRunner.daemon_argv_matches (abs, ext));
        string[] foreground = {"/nix/store/abc/bin/wallpaper", "daemon"};
        assert (BackendRunner.daemon_argv_matches (foreground, ext));
        assert (!BackendRunner.daemon_argv_matches (abs, foreground));
        string[] other = {"/nix/store/abc/bin/wallpaper", "set", "/w/a.png"};
        assert (!BackendRunner.daemon_argv_matches (foreground, other));
        string[] abs_a = {"/bin/zpaper"};
        string[] abs_b = {"/usr/bin/zpaper"};
        assert (!BackendRunner.daemon_argv_matches (abs_a, abs_b));
    });

    Test.add_func ("/runner/oneshot", () => {
        var runner = make_runner ();
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var ok = new Backend ();
        ok.id = "ok";
        ok.name = "ok";
        ok.command = "/bin/sh -c \"echo ok\" {path}";
        ok.mode = BackendMode.ONESHOT;
        probe.apply_and_wait ("/w/a.png", ok, "all", outs);
        assert (probe.last_applied == "ok" && probe.last_failed == null);
        assert (probe.last_path == "/w/a.png");

        var bad = new Backend ();
        bad.id = "bad";
        bad.name = "bad";
        bad.command = "/bin/sh -c \"echo boom >&2; exit 7\" {path}";
        // 旧配置里的 mode 已被忽略，快速失败的命令必须报错。
        bad.mode = BackendMode.PERSISTENT;
        probe.apply_and_wait ("/w/a.png", bad, "all", outs);
        assert (probe.last_path == "/w/a.png");
        assert (probe.last_failed != null && probe.last_failed.contains ("boom"));
        assert (probe.last_failed.contains ("7"));
        assert (probe.last_applied == null);

        var missing = new Backend ();
        missing.id = "missing";
        missing.name = "missing";
        missing.command = "definitely-not-a-real-command-xyz {path}";
        missing.mode = BackendMode.ONESHOT;
        probe.apply_and_wait ("/w/a.png", missing, "all", outs);
        assert (probe.last_failed != null && probe.last_failed.contains ("无法启动后端"));
    });

    Test.add_func ("/runner/auto-detect", () => {
        string root = make_temp_dir ();
        string pid_file = Path.build_filename (root, "persist.pid");
        string log = Path.build_filename (root, "log");
        string script = make_script (root, "wp-persist",
            "#!/bin/sh\necho $$ > '" + pid_file +
            "'\ntrap 'exit 0' TERM\nwhile true; do sleep 0.05; done\n");
        var runner = make_runner ();
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var long_running = new Backend ();
        long_running.id = "long";
        long_running.name = "Long";
        long_running.command = "\"%s\" {path}".printf (script);
        // 旧配置里的 mode 已被忽略：观察期内未退出即视为常驻成功。
        long_running.mode = BackendMode.ONESHOT;

        probe.apply_and_wait ("/w/a.png", long_running, "all", outs);
        assert (probe.last_applied == "Long" && probe.last_failed == null);
        wait_for_file (pid_file);
        int pid = int.parse (read_text (pid_file).strip ());
        assert (pid > 0);
        assert (BackendRunner.read_cmdline (pid) != null);
        Posix.kill (pid, Posix.Signal.KILL);
        wait_until_gone (pid);

        string slow_exit = make_script (root, "wp-slow-exit",
            "#!/bin/sh\nsleep 0.35\necho late >&2\nexit 7\n");
        var slow = new Backend ();
        slow.id = "slow";
        slow.name = "Slow";
        slow.command = "\"%s\" {path}".printf (slow_exit);
        int failed_before = probe.failed_count;
        probe.apply_and_wait ("/w/b.png", slow, "all", outs);
        assert (probe.last_applied == "Slow" && probe.last_failed == null);
        spin_wait (450);
        assert (probe.failed_count == failed_before);

        string multi_script = make_script (root, "wp-multi",
            "#!/bin/sh\necho \"$$ $2\" >> '" + log +
            "'\ntrap 'exit 0' TERM\nwhile true; do sleep 0.05; done\n");
        var multi = new Backend ();
        multi.id = "multi";
        multi.name = "Multi";
        multi.command = "\"%s\" %s {output}".printf (multi_script, "{path}");
        multi.mode = BackendMode.ONESHOT;
        outs.add ("eDP-1");
        probe.apply_and_wait ("/w/c.png", multi, "all", outs);
        assert (probe.last_applied == "Multi" && probe.last_failed == null);
        wait_for_lines (log, 2);
        string multi_log = read_text (log);
        assert (multi_log.contains (" DP-1"));
        assert (multi_log.contains (" eDP-1"));
        foreach (var line in multi_log.split ("\n")) {
            string trimmed = line.strip ();
            if (trimmed == "") {
                continue;
            }
            int space = trimmed.index_of (" ");
            int multi_pid = int.parse (space > 0 ? trimmed.substring (0, space) : trimmed);
            if (multi_pid > 1) {
                Posix.kill (multi_pid, Posix.Signal.KILL);
                wait_until_gone (multi_pid);
            }
        }
        remove_tree (root);
    });

    Test.add_func ("/runner/rapid-apply", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        var runner = make_runner ();
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");
        var loop = new MainLoop ();
        var applied_paths = new Gee.ArrayList<string> ();
        string? failed_msg = null;
        bool timed_out = false;

        runner.applied.connect ((path, name) => {
            applied_paths.add (path);
            if (applied_paths.size >= 2) {
                loop.quit ();
            }
        });
        runner.failed.connect ((path, msg) => {
            failed_msg = msg;
            loop.quit ();
        });
        uint tid = 0;
        tid = Timeout.add_seconds (5, () => {
            timed_out = true;
            tid = 0;
            loop.quit ();
            return false;
        });

        var a = new Backend ();
        a.id = "a";
        a.name = "A";
        a.command = "/bin/sh -c \"echo p1 >> " + log + "\" {path}";
        a.mode = BackendMode.ONESHOT;
        var b = new Backend ();
        b.id = "b";
        b.name = "B";
        b.command = "/bin/sh -c \"echo p2 >> " + log + "\" {path}";
        b.mode = BackendMode.ONESHOT;
        var c = new Backend ();
        c.id = "c";
        c.name = "C";
        c.command = "/bin/sh -c \"echo p3 >> " + log + "\" {path}";
        c.mode = BackendMode.ONESHOT;
        var d = new Backend ();
        d.id = "d";
        d.name = "D";
        d.command = "/bin/sh -c \"echo p4 >> " + log + "\" {path}";
        d.mode = BackendMode.ONESHOT;

        Idle.add (() => {
            runner.apply ("/rapid/p1.png", a, "all", outs);
            runner.apply ("/rapid/p2.png", b, "all", outs);
            runner.apply ("/rapid/p3.png", c, "all", outs);
            runner.apply ("/rapid/p4.png", d, "all", outs);
            return false;
        });
        loop.run ();
        if (tid != 0) {
            Source.remove (tid);
        }
        if (!timed_out) {
            spin_wait (100);
        }
        assert (!timed_out);
        assert (failed_msg == null);
        assert (applied_paths.size == 2);
        assert (applied_paths.get (0) == "/rapid/p1.png");
        assert (applied_paths.get (1) == "/rapid/p4.png");
        string text = read_text (log);
        assert (text.contains ("p1"));
        assert (text.contains ("p4"));
        assert (!text.contains ("p2"));
        assert (!text.contains ("p3"));
        remove_tree (root);
    });

    Test.add_func ("/runner/plan-clear-invocations", () => {
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");
        outs.add ("eDP-1");
        string? err;
        var inv = BackendRunner.plan_clear_invocations (
            "wallpaper clear {output}", "all", outs, out err);
        assert (inv != null && inv.size == 2 && err == null);
        assert (inv.get (0).argv[2] == "DP-1" && inv.get (0).output == "DP-1");
        assert (inv.get (1).argv[2] == "eDP-1" && inv.get (1).output == "eDP-1");

        inv = BackendRunner.plan_clear_invocations (
            "wallpaper clear {output}", "eDP-1", outs, out err);
        assert (inv != null && inv.size == 1 && inv.get (0).argv[2] == "eDP-1");

        inv = BackendRunner.plan_clear_invocations (
            "wallpaper clear --all", "all", outs, out err);
        assert (inv != null && inv.size == 1 && inv.get (0).output == "");

        inv = BackendRunner.plan_clear_invocations ("", "all", outs, out err);
        assert (inv != null && inv.size == 0 && err == null);

        inv = BackendRunner.plan_clear_invocations (
            "sh -c \"unterminated", "all", outs, out err);
        assert (inv == null && err != null);

        inv = BackendRunner.plan_clear_invocations (
            "wallpaper clear {path}", "all", outs, out err);
        assert (inv == null && err != null);
    });

    Test.add_func ("/runner/cleanup-order-and-skip", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        var runner = make_runner ();
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");
        outs.add ("eDP-1");

        var target = new Backend ();
        target.id = "target";
        target.name = "Target";
        target.command = "/bin/sh -c \"echo apply >> " + log + "\" {path}";
        target.mode = BackendMode.ONESHOT;

        var other = new Backend ();
        other.id = "other";
        other.name = "Other";
        other.command = "/bin/sh -c \"echo nope >> " + log + "\" {path}";
        other.clear_command =
            "/bin/sh -c \"echo clear-{output} >> " + log + "\"";

        var same_id = new Backend ();
        same_id.id = "target";
        same_id.name = "Same";
        same_id.command = target.command;
        same_id.clear_command =
            "/bin/sh -c \"echo bad >> " + log + "\"";

        var cleanup = new Gee.ArrayList<Backend> ();
        cleanup.add (other);
        cleanup.add (same_id);
        probe.apply_and_wait ("/w/a.png", target, "all", outs, cleanup);
        assert (probe.last_applied == "Target" && probe.last_failed == null);
        assert (probe.warnings.is_empty);
        string text = read_text (log);
        int first = text.index_of ("clear-DP-1");
        int second = text.index_of ("clear-eDP-1");
        int apply = text.index_of ("apply");
        assert (first >= 0 && second > first && apply > second);
        assert (!text.contains ("bad"));
        remove_tree (root);
    });

    Test.add_func ("/runner/cleanup-failure-warns", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        var runner = make_runner ();
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var target = new Backend ();
        target.id = "target";
        target.name = "Target";
        target.command = "/bin/sh -c \"echo apply >> " + log + "\" {path}";
        target.mode = BackendMode.ONESHOT;

        var failing = new Backend ();
        failing.id = "failing";
        failing.name = "Failing";
        failing.command = "/bin/sh -c \"echo nope >> " + log + "\" {path}";
        failing.clear_command =
            "/bin/sh -c \"echo cleanfail >&2; exit 3\"";

        var cleanup = new Gee.ArrayList<Backend> ();
        cleanup.add (failing);
        probe.apply_and_wait ("/w/a.png", target, "all", outs, cleanup);
        assert (probe.last_applied == "Target" && probe.last_failed == null);
        assert (probe.warnings.size == 1);
        bool saw_fail = false;
        foreach (var msg in probe.warnings) {
            if (msg.contains ("cleanfail")) {
                saw_fail = true;
            }
        }
        assert (saw_fail);
        assert (read_text (log).contains ("apply"));
        remove_tree (root);
    });

    Test.add_func ("/runner/daemon-lifecycle", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string pid_file = Path.build_filename (root, "daemon.pid");
        string name = "wp-daemon-" + Path.get_basename (root);
        string script = make_script (root, name,
            "#!/bin/sh\necho $$ > '" + pid_file + "'\n" +
            "echo \"daemon $*\" >> '" + log +
            "'\ntrap 'exit 0' TERM\nwhile true; do sleep 0.05; done\n");

        var runner = make_runner ();
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var backend = new Backend ();
        backend.id = "target";
        backend.name = "Target";
        backend.command = "/bin/sh -c \"echo apply >> " + log + "\" {path}";
        backend.mode = BackendMode.ONESHOT;
        backend.daemon_command = "/bin/sh \"%s\" --arg".printf (script);

        probe.apply_and_wait ("/w/a.png", backend, "all", outs);
        assert (probe.last_applied == "Target" && probe.last_failed == null);
        assert (probe.warnings.is_empty);
        wait_for_file (pid_file);
        int daemon_pid = int.parse (read_text (pid_file).strip ());
        assert (daemon_pid > 0);
        assert (BackendRunner.read_cmdline (daemon_pid) != null);
        string text = read_text (log);
        assert (count_substring (text, "daemon --arg") == 1);
        assert (count_substring (text, "apply") == 1);

        probe.apply_and_wait ("/w/b.png", backend, "all", outs);
        assert (probe.last_applied == "Target" && probe.last_failed == null);
        text = read_text (log);
        assert (count_substring (text, "daemon --arg") == 1);
        assert (count_substring (text, "apply") == 2);

        Posix.kill (daemon_pid, Posix.Signal.KILL);
        wait_until_gone (daemon_pid);
        remove_tree (root);
    });

    Test.add_func ("/runner/daemon-scan-external", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string name = "wp-ext-" + Path.get_basename (root);
        string script = make_script (root, name,
            "#!/bin/sh\necho \"daemon $*\" >> '" + log +
            "'\ntrap 'exit 0' TERM\nwhile true; do sleep 0.05; done\n");

        var launcher = new SubprocessLauncher (SubprocessFlags.NONE);
        string[] ext_argv = {"/bin/sh", script, "--arg", "--background"};
        var ext_proc = launcher.spawnv (ext_argv);
        int ext_pid = int.parse (ext_proc.get_identifier ());
        Thread.usleep (150000);

        var runner = make_runner ();
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");
        var backend = new Backend ();
        backend.id = "target";
        backend.name = "Target";
        backend.command = "/bin/sh -c \"echo apply >> " + log + "\" {path}";
        backend.mode = BackendMode.ONESHOT;
        backend.daemon_command = "/bin/sh \"%s\" --arg".printf (script);

        probe.apply_and_wait ("/w/a.png", backend, "all", outs);
        assert (probe.last_applied == "Target" && probe.last_failed == null);
        assert (probe.warnings.is_empty);
        string text = read_text (log);
        assert (count_substring (text, "daemon --arg") == 1);
        assert (count_substring (text, "apply") == 1);

        Posix.kill (ext_pid, Posix.Signal.KILL);
        wait_until_gone (ext_pid);
        remove_tree (root);
    });

    Test.add_func ("/runner/daemon-exit-codes", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        var runner = make_runner ();
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var zero = new Backend ();
        zero.id = "zero";
        zero.name = "Zero";
        zero.command = "/bin/sh -c \"echo apply >> " + log + "\" {path}";
        zero.mode = BackendMode.ONESHOT;
        zero.daemon_command = "/bin/sh -c \"echo ensured >> " + log + "\"";
        probe.apply_and_wait ("/w/a.png", zero, "all", outs);
        assert (probe.last_applied == "Zero" && probe.last_failed == null);
        assert (probe.warnings.is_empty);
        string text = read_text (log);
        assert (text.contains ("ensured") && text.contains ("apply"));

        var nonzero = new Backend ();
        nonzero.id = "nonzero";
        nonzero.name = "NonZero";
        nonzero.command = zero.command;
        nonzero.mode = BackendMode.ONESHOT;
        nonzero.daemon_command = "/bin/sh -c \"echo daemonfail >&2; exit 5\"";
        probe.apply_and_wait ("/w/b.png", nonzero, "all", outs);
        assert (probe.last_applied == "NonZero" && probe.last_failed == null);
        bool saw_fail = false;
        foreach (var msg in probe.warnings) {
            if (msg.contains ("守护命令失败") && msg.contains ("退出码 5")) {
                saw_fail = true;
            }
        }
        assert (saw_fail);
        remove_tree (root);
    });

    Test.add_func ("/runner/stop-does-not-kill-daemon", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string pid_file = Path.build_filename (root, "daemon.pid");
        string script = make_script (root, "wp-stop-manual",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\n" +
            "trap 'exit 0' TERM\nwhile true; do sleep 0.05; done\n");
        var runner = make_runner ();
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var backend = new Backend ();
        backend.id = "target";
        backend.name = "Target";
        backend.command = "/bin/sh -c \"echo apply >> " + log + "\" {path}";
        backend.mode = BackendMode.ONESHOT;
        backend.daemon_command = "/bin/sh \"%s\" --arg".printf (script);

        probe.apply_and_wait ("/w/a.png", backend, "all", outs);
        wait_for_file (pid_file);
        int daemon_pid = int.parse (read_text (pid_file).strip ());
        assert (daemon_pid > 0 && BackendRunner.read_cmdline (daemon_pid) != null);

        var empty_stop = new StopProbe (runner, "target");
        empty_stop.stop_and_wait (runner, "target", "");
        assert (empty_stop.success);
        assert (BackendRunner.read_cmdline (daemon_pid) != null);

        var explicit_stop = new StopProbe (runner, "target");
        explicit_stop.stop_and_wait (runner, "target",
            "/bin/sh -c \"kill $(cat '%s')\"".printf (pid_file));
        assert (explicit_stop.success);
        wait_until_gone (daemon_pid);
        remove_tree (root);
    });

    Test.add_func ("/runner/stop-command-result", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        var runner = make_runner ();

        var ok = new StopProbe (runner, "a");
        ok.stop_and_wait (runner, "a",
            "/bin/sh -c \"echo stopped >> " + log + "\"");
        assert (ok.success);
        assert (read_text (log).contains ("stopped"));

        var bad = new StopProbe (runner, "b");
        bad.stop_and_wait (runner, "b",
            "/bin/sh -c \"echo stopfail >&2; exit 4\"");
        assert (!bad.success);
        assert (bad.message.contains ("stopfail"));
        remove_tree (root);
    });

    Test.add_func ("/runner/cleanup-timeout", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string pid_file = Path.build_filename (root, "cleanup.pid");
        string script = make_script (root, "wp-clean-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = make_runner (200, 100, 5000);
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var target = new Backend ();
        target.id = "target";
        target.name = "Target";
        target.command = "/bin/sh -c \"echo apply >> " + log + "\" {path}";
        target.mode = BackendMode.ONESHOT;

        var hanging = new Backend ();
        hanging.id = "hanging";
        hanging.name = "Hanging";
        hanging.command = "/bin/sh -c \"exit 0\"";
        hanging.clear_command = "\"%s\"".printf (script);

        var cleanup = new Gee.ArrayList<Backend> ();
        cleanup.add (hanging);
        probe.apply_and_wait ("/w/a.png", target, "all", outs, cleanup);
        assert (probe.last_applied == "Target" && probe.last_failed == null);
        assert (probe.warnings.size == 1);
        assert (probe.warnings.get (0).contains ("超时"));
        assert (read_text (log).contains ("apply"));
        int pid = int.parse (read_text (pid_file).strip ());
        assert (pid > 0);
        wait_until_gone (pid);
        remove_tree (root);
    });

    Test.add_func ("/runner/stop-preempts-hung-apply", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string pid_file = Path.build_filename (root, "apply.pid");
        string script = make_script (root, "wp-apply-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = make_runner (3000, 5000, 5000, 100);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var hung = new Backend ();
        hung.id = "hung";
        hung.name = "Hung";
        hung.command = "\"%s\"".printf (script);
        hung.mode = BackendMode.ONESHOT;

        var quick = new Backend ();
        quick.id = "quick";
        quick.name = "Quick";
        quick.command = "/bin/sh -c \"echo quick >> " + log + "\" {path}";
        quick.mode = BackendMode.ONESHOT;

        var stop_probe = new StopProbe (runner, "other");
        runner.apply ("/w/a.png", hung, "all", outs);
        wait_for_file (pid_file);
        int pid = int.parse (read_text (pid_file).strip ());
        assert (pid > 0);
        runner.apply ("/w/b.png", quick, "all", outs);
        stop_probe.stop_and_wait (runner, "other", "");
        assert (stop_probe.success);
        wait_until_gone (pid);
        assert (!read_text (log).contains ("quick"));

        var probe = new RunnerProbe (runner);
        probe.apply_and_wait ("/w/c.png", quick, "all", outs);
        assert (probe.last_applied == "Quick" && probe.last_failed == null);
        assert (read_text (log).contains ("quick"));
        remove_tree (root);
    });

    Test.add_func ("/runner/stop-preempts-hung-cleanup", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string pid_file = Path.build_filename (root, "cleanup.pid");
        string script = make_script (root, "wp-clean-stop-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = make_runner ();
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var target = new Backend ();
        target.id = "target";
        target.name = "Target";
        target.command = "/bin/sh -c \"echo apply >> " + log + "\" {path}";
        target.mode = BackendMode.ONESHOT;

        var hanging = new Backend ();
        hanging.id = "hanging";
        hanging.name = "Hanging";
        hanging.command = "/bin/sh -c \"exit 0\"";
        hanging.clear_command = "\"%s\"".printf (script);

        var cleanup = new Gee.ArrayList<Backend> ();
        cleanup.add (hanging);
        runner.apply ("/w/a.png", target, "all", outs, cleanup);
        wait_for_file (pid_file);
        int pid = int.parse (read_text (pid_file).strip ());
        assert (pid > 0);

        var stop_probe = new StopProbe (runner, "other");
        stop_probe.stop_and_wait (runner, "other", "");
        assert (stop_probe.success);
        wait_until_gone (pid);
        assert (!read_text (log).contains ("apply"));

        var probe = new RunnerProbe (runner);
        probe.apply_and_wait ("/w/b.png", target, "all", outs);
        assert (probe.last_applied == "Target" && probe.last_failed == null);
        remove_tree (root);
    });

    Test.add_func ("/runner/stop-command-timeout", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string pid_file = Path.build_filename (root, "stop.pid");
        string script = make_script (root, "wp-stop-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = make_runner (3000, 100, 200);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var stop_probe = new StopProbe (runner, "a");
        stop_probe.stop_and_wait (runner, "a", "\"%s\"".printf (script));
        assert (!stop_probe.success);
        assert (stop_probe.message.contains ("超时"));
        int pid = int.parse (read_text (pid_file).strip ());
        assert (pid > 0);
        wait_until_gone (pid);

        var quick = new Backend ();
        quick.id = "quick";
        quick.name = "Quick";
        quick.command = "/bin/sh -c \"echo quick >> " + log + "\" {path}";
        quick.mode = BackendMode.ONESHOT;
        var probe = new RunnerProbe (runner);
        probe.apply_and_wait ("/w/c.png", quick, "all", outs);
        assert (probe.last_applied == "Quick");
        remove_tree (root);
    });
}

}
