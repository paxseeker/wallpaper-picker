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
    }

    public void apply_and_wait (string path, Backend backend, string selected_output,
                                Gee.List<string> outputs) {
        timed_out = false;
        last_path = null;
        last_applied = null;
        last_failed = null;
        int before = applied_count + failed_count;

        uint tid = 0;
        tid = Timeout.add_seconds (5, () => {
            timed_out = true;
            tid = 0;
            loop.quit ();
            return false;
        });
        Idle.add (() => {
            runner.apply (path, backend, selected_output, outputs);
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
