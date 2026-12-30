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

    Test.add_func ("/runner/cmdline-matches", () => {
        string[] ab = {"a", "b"};
        string[] a = {"a"};
        string[] ac = {"a", "c"};
        assert (BackendRunner.cmdline_matches (ab, ab));
        assert (!BackendRunner.cmdline_matches (ab, a));
        assert (!BackendRunner.cmdline_matches (ab, ac));
        assert (BackendRunner.read_cmdline (99999999) == null);
    });

    Test.add_func ("/runner/state-roundtrip", () => {
        string root = make_temp_dir ();
        string path = Path.build_filename (root, "state.json");
        var store = new ProcessStateStore (path);
        assert (store.load ().is_empty);

        var list = new Gee.ArrayList<TrackedProcess> ();
        var tp = new TrackedProcess ();
        tp.pid = 1234;
        tp.output = "DP-1";
        tp.backend_id = "swaybg";
        string[] args = {"swaybg", "-i", "/a b.png"};
        tp.argv = args;
        list.add (tp);
        assert (store.save (list));

        var loaded = new ProcessStateStore (path).load ();
        assert (loaded.size == 1 && loaded.get (0).pid == 1234
                && loaded.get (0).argv[2] == "/a b.png");
        assert (loaded.get (0).output == "DP-1" && loaded.get (0).backend_id == "swaybg");

        write_file (path, "{oops");
        assert (new ProcessStateStore (path).load ().is_empty);
        remove_tree (root);
    });

    Test.add_func ("/runner/oneshot", () => {
        string root = make_temp_dir ();
        string state_path = Path.build_filename (root, "state.json");
        var runner = new BackendRunner (state_path);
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
        bad.mode = BackendMode.ONESHOT;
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

        remove_tree (root);
    });

    Test.add_func ("/runner/persistent-replace", () => {
        string root = make_temp_dir ();
        string state_path = Path.build_filename (root, "state.json");
        var store = new ProcessStateStore (state_path);
        var seed = new Gee.ArrayList<TrackedProcess> ();
        var foreign = new TrackedProcess ();
        foreign.pid = (int) Posix.getpid ();
        foreign.output = "DP-1";
        foreign.backend_id = "foreign";
        string[] foreign_args = {"not-our-cmdline"};
        foreign.argv = foreign_args;
        seed.add (foreign);
        assert (store.save (seed));

        var runner = new BackendRunner (state_path);
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var persistent = new Backend ();
        persistent.id = "sleepy";
        persistent.name = "sleepy";
        persistent.command = "/bin/sh -c \"trap 'exit 0' TERM; while true; do sleep 0.05; done\" {path}";
        persistent.mode = BackendMode.PERSISTENT;

        probe.apply_and_wait ("/w/first.png", persistent, "all", outs);
        assert (probe.last_applied == "sleepy" && probe.last_failed == null);
        assert (probe.last_path == "/w/first.png");
        assert (probe.failed_count == 0);

        var saved = store.load ();
        assert (saved.size == 1);
        int old_pid = saved.get (0).pid;
        assert (old_pid > 0 && old_pid != (int) Posix.getpid ());
        var cmdline = BackendRunner.read_cmdline (old_pid);
        assert (cmdline != null);
        assert (BackendRunner.cmdline_matches (saved.get (0).argv, cmdline));

        var oneshot = new Backend ();
        oneshot.id = "quick";
        oneshot.name = "quick";
        oneshot.command = "/bin/sh -c \"echo quick\" {path}";
        oneshot.mode = BackendMode.ONESHOT;

        probe.apply_and_wait ("/w/second.png", oneshot, "all", outs);
        assert (probe.last_applied == "quick");
        assert (probe.last_path == "/w/second.png");
        assert (probe.failed_count == 0);
        assert (BackendRunner.read_cmdline (old_pid) == null);
        assert (store.load ().is_empty);

        remove_tree (root);
    });

    Test.add_func ("/runner/rapid-apply", () => {
        string root = make_temp_dir ();
        string state_path = Path.build_filename (root, "state.json");
        var store = new ProcessStateStore (state_path);
        var runner = new BackendRunner (state_path);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var loop = new MainLoop ();
        var applied_names = new Gee.ArrayList<string> ();
        var applied_paths = new Gee.ArrayList<string> ();
        var failed_msgs = new Gee.ArrayList<string> ();
        var seen_pids = new Gee.HashSet<int> ();

        runner.applied.connect ((path, name) => {
            applied_names.add (name);
            applied_paths.add (path);
            foreach (var tp in store.load ()) {
                seen_pids.add (tp.pid);
            }
        });
        runner.failed.connect ((path, msg) => {
            failed_msgs.add (msg);
        });

        string command = "/bin/sh -c \"trap 'exit 0' TERM; while true; do sleep 0.05; done\" {path}";
        Backend a = make_persistent ("A", command);
        Backend b = make_persistent ("B", command);
        Backend c = make_persistent ("C", command);
        Backend d = make_persistent ("D", command);

        bool done = false;
        uint poll_id = 0;
        poll_id = Timeout.add (25, () => {
            if (applied_names.size >= 3) {
                var state = store.load ();
                if (state.size == 1) {
                    var argv = state.get (0).argv;
                    if (argv.length > 0 && argv[argv.length - 1] == "/rapid/p4.png") {
                        done = true;
                        loop.quit ();
                        poll_id = 0;
                        return false;
                    }
                }
            }
            return true;
        });
        uint timeout_id = 0;
        timeout_id = Timeout.add_seconds (6, () => {
            timeout_id = 0;
            loop.quit ();
            return false;
        });

        Idle.add (() => {
            runner.apply ("/rapid/p1.png", a, "all", outs);
            runner.apply ("/rapid/p2.png", b, "all", outs);
            runner.apply ("/rapid/p3.png", c, "all", outs);
            runner.apply ("/rapid/p4.png", d, "all", outs);
            return false;
        });
        loop.run ();

        if (poll_id != 0) {
            Source.remove (poll_id);
        }
        if (timeout_id != 0) {
            Source.remove (timeout_id);
        }

        assert (done);
        assert (failed_msgs.is_empty);
        assert (applied_names.size == 3);
        assert (applied_names.get (0) == "A");
        assert (applied_names.get (1) == "B");
        assert (applied_names.get (2) == "D");
        assert (applied_paths.size == applied_names.size);
        assert (applied_paths.get (0) == "/rapid/p1.png");
        assert (applied_paths.get (1) == "/rapid/p2.png");
        assert (applied_paths.get (2) == "/rapid/p4.png");

        var final_state = store.load ();
        assert (final_state.size == 1);
        int final_pid = final_state.get (0).pid;
        assert (final_pid > 0);
        foreach (var pid in seen_pids) {
            if (pid != final_pid) {
                assert (BackendRunner.read_cmdline (pid) == null);
            }
        }

        Posix.kill (final_pid, Posix.SIGKILL);
        foreach (var pid in seen_pids) {
            Posix.kill (pid, Posix.SIGKILL);
        }
        remove_tree (root);
    });

    Test.add_func ("/runner/state-role", () => {
        string root = make_temp_dir ();
        string path = Path.build_filename (root, "state.json");
        var store = new ProcessStateStore (path);
        var list = new Gee.ArrayList<TrackedProcess> ();
        var tp = new TrackedProcess ();
        tp.pid = 4321;
        tp.output = "";
        tp.backend_id = "zpaper";
        tp.role = TrackedRole.DAEMON;
        string[] args = {"zpaper"};
        tp.argv = args;
        list.add (tp);
        assert (store.save (list));

        var loaded = new ProcessStateStore (path).load ();
        assert (loaded.size == 1);
        assert (loaded.get (0).role == TrackedRole.DAEMON);
        assert (loaded.get (0).output == "");

        write_file (path, "{\"processes\":[{\"pid\":4321,\"output\":\"DP-1\",\"backend_id\":\"x\",\"argv\":[\"x\"]}]}");
        loaded = new ProcessStateStore (path).load ();
        assert (loaded.size == 1 && loaded.get (0).role == TrackedRole.WALLPAPER);

        write_file (path, "{\"processes\":[{\"pid\":4321,\"output\":\"DP-1\",\"backend_id\":\"x\",\"argv\":[\"x\"],\"role\":\"bogus\"}]}");
        assert (new ProcessStateStore (path).load ().is_empty);
        remove_tree (root);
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
        string state_path = Path.build_filename (root, "state.json");
        var runner = new BackendRunner (state_path);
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
        string state_path = Path.build_filename (root, "state.json");
        var runner = new BackendRunner (state_path);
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
        string state_path = Path.build_filename (root, "state.json");
        string name = "wp-daemon-" + Path.get_basename (root);
        string script = make_script (root, name,
            "#!/bin/sh\necho \"daemon $*\" >> '" + log +
            "'\ntrap 'exit 0' TERM\nwhile true; do sleep 0.05; done\n");
        int daemon_pid = 0;

        var runner = new BackendRunner (state_path);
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
        var state = new ProcessStateStore (state_path).load ();
        assert (state.size == 1);
        assert (state.get (0).role == TrackedRole.DAEMON);
        assert (state.get (0).backend_id == "target");
        assert (state.get (0).output == "");
        daemon_pid = state.get (0).pid;
        assert (BackendRunner.read_cmdline (daemon_pid) != null);
        string text = read_text (log);
        assert (count_substring (text, "daemon --arg") == 1);
        assert (count_substring (text, "apply") == 1);

        probe.apply_and_wait ("/w/b.png", backend, "all", outs);
        assert (probe.last_applied == "Target" && probe.last_failed == null);
        state = new ProcessStateStore (state_path).load ();
        assert (state.size == 1 && state.get (0).pid == daemon_pid);
        text = read_text (log);
        assert (count_substring (text, "daemon --arg") == 1);
        assert (count_substring (text, "apply") == 2);

        if (daemon_pid > 0) {
            Posix.kill (daemon_pid, Posix.Signal.KILL);
        }
        remove_tree (root);
    });

    Test.add_func ("/runner/daemon-scan-external", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string state_path = Path.build_filename (root, "state.json");
        string name = "wp-ext-" + Path.get_basename (root);
        string script = make_script (root, name,
            "#!/bin/sh\necho \"daemon $*\" >> '" + log +
            "'\ntrap 'exit 0' TERM\nwhile true; do sleep 0.05; done\n");

        var launcher = new SubprocessLauncher (SubprocessFlags.NONE);
        string[] ext_argv = {"/bin/sh", script, "--arg", "--background"};
        var ext_proc = launcher.spawnv (ext_argv);
        int ext_pid = int.parse (ext_proc.get_identifier ());
        Thread.usleep (150000);

        var runner = new BackendRunner (state_path);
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
        assert (new ProcessStateStore (state_path).load ().is_empty);

        Posix.kill (ext_pid, Posix.Signal.KILL);
        remove_tree (root);
    });

    Test.add_func ("/runner/daemon-exit-codes", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string state_path = Path.build_filename (root, "state.json");
        var runner = new BackendRunner (state_path);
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
        assert (new ProcessStateStore (state_path).load ().is_empty);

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
            if (msg.contains ("daemonfail")) {
                saw_fail = true;
            }
        }
        assert (saw_fail);
        assert (new ProcessStateStore (state_path).load ().is_empty);
        remove_tree (root);
    });

    Test.add_func ("/runner/stop-backend", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string state_path = Path.build_filename (root, "state.json");
        string name = "wp-stop-" + Path.get_basename (root);
        string script = make_script (root, name,
            "#!/bin/sh\necho \"daemon $*\" >> '" + log +
            "'\ntrap 'exit 0' TERM\nwhile true; do sleep 0.05; done\n");
        var runner = new BackendRunner (state_path);
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var a = new Backend ();
        a.id = "a";
        a.name = "A";
        a.command = "/bin/sh -c \"echo apply-a >> " + log + "\" {path}";
        a.mode = BackendMode.ONESHOT;
        a.daemon_command = "/bin/sh \"%s\" --a".printf (script);
        var b = new Backend ();
        b.id = "b";
        b.name = "B";
        b.command = "/bin/sh -c \"echo apply-b >> " + log + "\" {path}";
        b.mode = BackendMode.ONESHOT;
        b.daemon_command = "/bin/sh \"%s\" --b".printf (script);

        probe.apply_and_wait ("/w/a.png", a, "all", outs);
        probe.apply_and_wait ("/w/b.png", b, "all", outs);
        var state = new ProcessStateStore (state_path).load ();
        assert (state.size == 2);
        int a_pid = 0;
        int b_pid = 0;
        foreach (var tp in state) {
            assert (tp.role == TrackedRole.DAEMON);
            if (tp.backend_id == "a") {
                a_pid = tp.pid;
            } else if (tp.backend_id == "b") {
                b_pid = tp.pid;
            }
        }
        assert (a_pid > 0 && b_pid > 0);

        var stop_a = new StopProbe (runner, "a");
        stop_a.stop_and_wait (runner, "a",
            "/bin/sh -c \"echo stop-a >> " + log + "; echo stopfail >&2; exit 4\"");
        assert (!stop_a.success && stop_a.message.contains ("stopfail"));
        assert (BackendRunner.read_cmdline (a_pid) == null);
        assert (BackendRunner.read_cmdline (b_pid) != null);
        state = new ProcessStateStore (state_path).load ();
        assert (state.size == 1 && state.get (0).backend_id == "b");
        assert (read_text (log).contains ("stop-a"));

        var stop_b = new StopProbe (runner, "b");
        stop_b.stop_and_wait (runner, "b", "");
        assert (stop_b.success);
        assert (BackendRunner.read_cmdline (b_pid) == null);
        assert (new ProcessStateStore (state_path).load ().is_empty);
        remove_tree (root);
    });

    Test.add_func ("/runner/cleanup-timeout", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string pid_file = Path.build_filename (root, "cleanup.pid");
        string state_path = Path.build_filename (root, "state.json");
        string script = make_script (root, "wp-clean-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = new BackendRunner (state_path, 200, 10000, 5000);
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

    Test.add_func ("/runner/oneshot-timeout", () => {
        string root = make_temp_dir ();
        string pid_file = Path.build_filename (root, "oneshot.pid");
        string state_path = Path.build_filename (root, "state.json");
        string script = make_script (root, "wp-oneshot-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = new BackendRunner (state_path, 3000, 200, 5000);
        var probe = new RunnerProbe (runner);
        var outs = new Gee.ArrayList<string> ();
        outs.add ("DP-1");

        var backend = new Backend ();
        backend.id = "target";
        backend.name = "Target";
        backend.command = "\"%s\"".printf (script);
        backend.mode = BackendMode.ONESHOT;
        probe.apply_and_wait ("/w/a.png", backend, "all", outs);
        assert (probe.failed_count == 1);
        assert (probe.last_failed != null && probe.last_failed.contains ("超时"));
        int pid = int.parse (read_text (pid_file).strip ());
        assert (pid > 0);
        wait_until_gone (pid);
        remove_tree (root);
    });

    Test.add_func ("/runner/stop-preempts-hung-apply", () => {
        string root = make_temp_dir ();
        string log = Path.build_filename (root, "log");
        string pid_file = Path.build_filename (root, "apply.pid");
        string state_path = Path.build_filename (root, "state.json");
        string script = make_script (root, "wp-apply-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = new BackendRunner (state_path);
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

        runner.apply ("/w/a.png", hung, "all", outs);
        wait_for_file (pid_file);
        int pid = int.parse (read_text (pid_file).strip ());
        assert (pid > 0);
        runner.apply ("/w/b.png", quick, "all", outs);

        var stop_probe = new StopProbe (runner, "other");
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
        string state_path = Path.build_filename (root, "state.json");
        string script = make_script (root, "wp-clean-stop-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = new BackendRunner (state_path);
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
        string state_path = Path.build_filename (root, "state.json");
        string script = make_script (root, "wp-stop-hang",
            "#!/bin/sh\necho $$ > '" + pid_file + "'\ntrap 'exit 0' TERM\n" +
            "while true; do sleep 0.05; done\n");
        var runner = new BackendRunner (state_path, 3000, 10000, 200);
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

private Backend make_persistent (string name, string command) {
    var backend = new Backend ();
    backend.id = name.down ();
    backend.name = name;
    backend.command = command;
    backend.mode = BackendMode.PERSISTENT;
    return backend;
}

}
