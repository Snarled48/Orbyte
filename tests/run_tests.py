#!/usr/bin/env python3
"""Run isolated service tests using Quickshell and a temporary config."""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import zlib
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
HARNESS = ROOT / "tests" / "qml" / "shell.qml"
SETTINGS_KEYS = {
    "pillColor",
    "accentColor",
    "useWallpaperAccent",
    "topMargin",
    "followPanel",
    "animationsEnabled",
    "spotifyEnabled",
    "visualizerEnabled",
    "batteryEnabled",
    "workspaceEnabled",
    "notificationsEnabled",
    "powerMenuEnabled",
}
FAILURES = []
QUICKSHELL_STARTUP_TIMEOUT = 15
IPC_READINESS_TIMEOUT = 5
FAKE_CAVA_SCRIPT = "#!" + sys.executable + "\n" + """\
import json
import os
from pathlib import Path
import signal
import sys
import time

scenario_path = Path(os.environ["POCKET_DOTS_FAKE_CAVA_SCENARIO"])
control_path = Path(os.environ["POCKET_DOTS_FAKE_CAVA_CONTROL"])
events_path = Path(os.environ["POCKET_DOTS_FAKE_CAVA_EVENTS"])


def record(event, **details):
    entry = {"event": event, "time": time.monotonic(), **details}
    with events_path.open("a", encoding="utf-8") as events:
        events.write(json.dumps(entry) + "\\n")


def wait_for_ack(label):
    while True:
        if control_path.exists() and control_path.read_text(
            encoding="utf-8"
        ).strip() == label:
            return
        time.sleep(0.01)


mode = scenario_path.read_text(encoding="utf-8").strip()


def stop(signum, frame):
    record("terminated", mode=mode)
    raise SystemExit(0)


signal.signal(signal.SIGTERM, stop)
record("started", mode=mode)

if mode == "frames":
    frames = [
        ("valid", "10;20;30;40;50;60"),
        ("bounds", "-10;0;50;100;200;25"),
        ("invalid-numeric", "bad;20;NaN;40;50;60"),
        ("extra-fields", "10;20;30;40;50;60;99"),
        ("before-missing", "20;30;40;50;60;70"),
        ("missing-fields", "80;70"),
        ("before-empty", "10;20;30;40;50;60"),
        ("empty-line", ""),
        ("before-whitespace", "20;30;40;50;60;70"),
        ("whitespace-only", "  \\t "),
        ("before-malformed", "10;20;30;40;50;60"),
        ("malformed-delimiters", ";;;;"),
        ("final-valid", "10;20;30;40;50;60"),
    ]
    for label, frame in frames:
        sys.stdout.write(frame + "\\n")
        sys.stdout.flush()
        record("frame", mode=mode, label=label)
        wait_for_ack(label)
    while True:
        time.sleep(1)
elif mode == "crash" or mode == "startup-failure":
    if mode == "crash":
        sys.stdout.write("10;20;30;40;50;60\\n")
        sys.stdout.flush()
        time.sleep(0.1)
    record("exiting", mode=mode)
    sys.exit(17 if mode == "crash" else 127)
elif mode == "stable":
    sys.stdout.write("10;20;30;40;50;60\\n")
    sys.stdout.flush()
    while True:
        time.sleep(1)
else:
    record("unknown-mode", mode=mode)
    sys.exit(64)
"""
FAKE_MPRIS_SCRIPT = r"""
import asyncio
import json
import signal
import sys
from pathlib import Path

from dbus_next import Variant
from dbus_next.aio import MessageBus
from dbus_next.constants import PropertyAccess
from dbus_next.service import ServiceInterface, dbus_property, method

bus_name, state_file, stats_file = sys.argv[1:4]
state_path = Path(state_file)
stats_path = Path(stats_file)


def default_state():
    return {
        "identity": bus_name.rsplit(".", 1)[-1],
        "title": "Test Track",
        "artist": "Test Artist",
        "artUrl": "",
        "playbackStatus": "Playing",
        "position": 20_000_000,
        "length": 240_000_000,
        "canSeek": True,
        "canTogglePlaying": True,
        "canGoPrevious": True,
        "canGoNext": True,
    }


def write_json(path, value):
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value), encoding="utf-8")
    temporary.replace(path)


class PlayerInterface(ServiceInterface):
    def __init__(self):
        super().__init__("org.mpris.MediaPlayer2.Player")
        self.state = json.loads(state_path.read_text(encoding="utf-8"))
        self.stats = {"positionGets": 0, "actions": []}
        self._write_stats()

    def _write_stats(self):
        write_json(stats_path, self.stats)

    def _record_action(self, name, **details):
        self.stats["actions"].append({"name": name, **details})
        self._write_stats()

    def _metadata(self):
        track_id = "/org/mpris/MediaPlayer2/track/current"
        return {
            "mpris:trackid": Variant("o", track_id),
            "xesam:title": Variant("s", self.state.get("title", "")),
            "xesam:artist": Variant(
                "as", [self.state.get("artist", "")]
                if self.state.get("artist", "") else []
            ),
            "mpris:length": Variant("x", int(self.state.get("length", 0))),
            "mpris:artUrl": Variant("s", self.state.get("artUrl", "")),
        }

    @dbus_property(access=PropertyAccess.READ)
    def PlaybackStatus(self) -> "s":
        return self.state.get("playbackStatus", "Stopped")

    @dbus_property(access=PropertyAccess.READ)
    def LoopStatus(self) -> "s":
        return "None"

    @dbus_property(access=PropertyAccess.READ)
    def Rate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def Shuffle(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def Metadata(self) -> "a{sv}":
        return self._metadata()

    @dbus_property(access=PropertyAccess.READ)
    def Volume(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def Position(self) -> "x":
        self.stats["positionGets"] += 1
        self._write_stats()
        return int(self.state.get("position", 0))

    @dbus_property(access=PropertyAccess.READ)
    def MinimumRate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def MaximumRate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def CanGoNext(self) -> "b":
        return bool(self.state.get("canGoNext", False))

    @dbus_property(access=PropertyAccess.READ)
    def CanGoPrevious(self) -> "b":
        return bool(self.state.get("canGoPrevious", False))

    @dbus_property(access=PropertyAccess.READ)
    def CanPlay(self) -> "b":
        return True

    @dbus_property(access=PropertyAccess.READ)
    def CanPause(self) -> "b":
        return True

    @dbus_property(access=PropertyAccess.READ)
    def CanSeek(self) -> "b":
        return bool(self.state.get("canSeek", False))

    @dbus_property(access=PropertyAccess.READ)
    def CanControl(self) -> "b":
        return True

    def _emit_state(self):
        self.emit_properties_changed(
            {
                "PlaybackStatus": self.state.get("playbackStatus", "Stopped"),
                "Metadata": self._metadata(),
                "CanSeek": bool(self.state.get("canSeek", False)),
                "CanGoPrevious": bool(self.state.get("canGoPrevious", False)),
                "CanGoNext": bool(self.state.get("canGoNext", False)),
            }
        )

    @method()
    def Next(self) -> "":
        self._record_action("Next")
        self.state["title"] = self.state.get("title", "") + " (next)"
        self.state["position"] = 0
        write_json(state_path, self.state)
        self._emit_state()

    @method()
    def Previous(self) -> "":
        self._record_action("Previous")
        self.state["title"] = self.state.get("title", "") + " (previous)"
        self.state["position"] = 0
        write_json(state_path, self.state)
        self._emit_state()

    @method()
    def Pause(self) -> "":
        self._record_action("Pause")
        self.state["playbackStatus"] = "Paused"
        write_json(state_path, self.state)
        self._emit_state()

    @method()
    def Play(self) -> "":
        self._record_action("Play")
        self.state["playbackStatus"] = "Playing"
        write_json(state_path, self.state)
        self._emit_state()

    @method()
    def PlayPause(self) -> "":
        self._record_action("PlayPause")
        self.state["playbackStatus"] = (
            "Paused"
            if self.state.get("playbackStatus") == "Playing"
            else "Playing"
        )
        write_json(state_path, self.state)
        self._emit_state()

    @method()
    def Stop(self) -> "":
        self._record_action("Stop")
        self.state["playbackStatus"] = "Stopped"
        write_json(state_path, self.state)
        self._emit_state()

    @method()
    def Seek(self, offset: "x") -> "":
        self._record_action("Seek", offset=offset)
        self.state["position"] = max(
            0, min(self.state.get("length", 0),
                   self.state.get("position", 0) + offset)
        )
        write_json(state_path, self.state)
        self._emit_state()

    @method()
    def SetPosition(self, track_id: "o", position: "x") -> "":
        self._record_action("SetPosition", trackId=track_id, position=position)
        self.state["position"] = max(
            0, min(self.state.get("length", 0), position)
        )
        write_json(state_path, self.state)
        self._emit_state()

    @method()
    def OpenUri(self, uri: "s") -> "":
        self._record_action("OpenUri", uri=uri)


class RootInterface(ServiceInterface):
    def __init__(self, player):
        super().__init__("org.mpris.MediaPlayer2")
        self.player = player

    @dbus_property(access=PropertyAccess.READ)
    def Identity(self) -> "s":
        return self.player.state.get("identity", "Test Player")

    @dbus_property(access=PropertyAccess.READ)
    def DesktopEntry(self) -> "s":
        return self.player.state.get("desktopEntry", "")

    @dbus_property(access=PropertyAccess.READ)
    def SupportedUriSchemes(self) -> "as":
        return []

    @dbus_property(access=PropertyAccess.READ)
    def SupportedMimeTypes(self) -> "as":
        return []

    @dbus_property(access=PropertyAccess.READ)
    def CanQuit(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def CanRaise(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def HasTrackList(self) -> "b":
        return False

    @method()
    def Raise(self) -> "":
        pass

    @method()
    def Quit(self) -> "":
        pass


async def main():
    state_path.write_text(json.dumps(default_state()), encoding="utf-8")
    bus = await MessageBus().connect()
    player = PlayerInterface()
    bus.export("/org/mpris/MediaPlayer2", RootInterface(player))
    bus.export("/org/mpris/MediaPlayer2", player)
    await bus.request_name(bus_name)
    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    loop.add_signal_handler(signal.SIGTERM, stop.set)

    async def watch_state():
        previous = state_path.read_text(encoding="utf-8")
        while not stop.is_set():
            await asyncio.sleep(0.05)
            current = state_path.read_text(encoding="utf-8")
            if current != previous:
                previous = current
                updated = json.loads(current)
                position_changed = (
                    updated.get("position") != player.state.get("position")
                )
                player.state = updated
                player._emit_state()
                if position_changed:
                    player.emit_properties_changed(
                        {"Position": int(updated.get("position", 0))}
                    )

    watcher = asyncio.create_task(watch_state())
    await stop.wait()
    watcher.cancel()
    bus.disconnect()


asyncio.run(main())
"""


def report(name: str, passed: bool, detail: str = "") -> None:
    status = "PASS" if passed else "FAIL"
    suffix = f" -- {detail}" if detail else ""
    print(f"{status}: {name}{suffix}", flush=True)
    if not passed:
        FAILURES.append(name)


def require(name: str, passed: bool, detail: str = "") -> None:
    report(name, passed, detail)
    if not passed:
        raise RuntimeError(f"{name} failed")


def settings_digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_solid_png(path: Path, color: tuple[int, int, int]) -> None:
    width = 32
    height = 32
    pixel = bytes((*color, 255))
    scanlines = b"".join(
        b"\0" + pixel * width for _ in range(height)
    )

    def chunk(name: bytes, data: bytes) -> bytes:
        contents = name + data
        checksum = zlib.crc32(contents) & 0xFFFFFFFF
        return (
            struct.pack(">I", len(data))
            + contents
            + struct.pack(">I", checksum)
        )

    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(scanlines))
        + chunk(b"IEND", b"")
    )
    path.write_bytes(png)


def read_log(log_file) -> str:
    log_file.flush()
    log_file.seek(0)
    return log_file.read().decode("utf-8", errors="replace")


def latest_json(log_text: str, marker: str, label: str) -> dict:
    prefix = f"{marker} {label} "
    for line in reversed(log_text.splitlines()):
        marker_index = line.find(prefix)
        if marker_index >= 0:
            return json.loads(line[marker_index + len(prefix) :])
    raise RuntimeError(f"Missing log record: {marker} {label}")


class QuickshellTest:
    def __init__(self, config_dir: Path, process_env: dict | None = None):
        self.config_dir = config_dir
        self.log_file = tempfile.TemporaryFile(mode="w+b")
        self._closed = False
        self._closed_log = ""
        try:
            self.process = subprocess.Popen(
                [
                    shutil.which("qs") or "qs",
                    "--path",
                    str(config_dir),
                    "--no-color",
                    "--verbose",
                ],
                env=process_env or os.environ.copy(),
                stdout=self.log_file,
                stderr=subprocess.STDOUT,
            )
        except BaseException:
            self.log_file.close()
            raise

        try:
            self._wait_for_ready()
        except BaseException:
            self.close()
            raise

    def _wait_for_ready(self) -> None:
        deadline = time.monotonic() + QUICKSHELL_STARTUP_TIMEOUT
        last_error = ""
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break

            if self.process.poll() is not None:
                raise RuntimeError(
                    "Quickshell test process exited:\n" + read_log(self.log_file)
                )
            ipc_timeout = min(IPC_READINESS_TIMEOUT, remaining)
            try:
                result = subprocess.run(
                    [
                        shutil.which("qs") or "qs",
                        "--path",
                        str(self.config_dir),
                        "ipc",
                        "show",
                    ],
                    capture_output=True,
                    text=True,
                    timeout=ipc_timeout,
                )
            except subprocess.TimeoutExpired as error:
                last_error = (
                    "IPC readiness subprocess timed out after "
                    f"{ipc_timeout:.2f}s"
                )
                for stream_name, output in (
                    ("stdout", error.stdout),
                    ("stderr", error.stderr),
                ):
                    if isinstance(output, bytes):
                        output = output.decode("utf-8", errors="replace")
                    if output:
                        last_error += f"\n{stream_name}: {output}"
            else:
                if result.returncode == 0 and "target tests" in result.stdout:
                    if "target island" in result.stdout:
                        return
                    last_error = result.stdout
                else:
                    last_error = result.stderr

            remaining = deadline - time.monotonic()
            if remaining > 0:
                time.sleep(min(0.1, remaining))

        raise RuntimeError(
            "Timed out waiting for isolated Quickshell IPC targets:\n"
            + last_error
            + "\n"
            + read_log(self.log_file)
        )

    def call(self, target: str, function: str, *arguments: str) -> None:
        result = subprocess.run(
            [
                shutil.which("qs") or "qs",
                "--path",
                str(self.config_dir),
                "ipc",
                "call",
                target,
                function,
                *arguments,
            ],
            capture_output=True,
            text=True,
            timeout=10,
        )
        if result.returncode != 0:
            raise RuntimeError(
                f"IPC call {target}.{function} failed:\n{result.stderr}"
            )

    def wait_for_log(self, text: str, timeout: float = 5) -> str:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            content = read_log(self.log_file)
            if text in content:
                return content
            if self.process.poll() is not None:
                break
            time.sleep(0.05)
        raise RuntimeError(
            f"Timed out waiting for log text {text!r}:\n{read_log(self.log_file)}"
        )

    def close(self) -> str:
        if self._closed:
            return self._closed_log

        if self.process.poll() is None:
            try:
                self.process.terminate()
            except ProcessLookupError:
                pass
            try:
                self.process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                try:
                    self.process.kill()
                except ProcessLookupError:
                    pass
                self.process.wait(timeout=5)

        self._closed_log = read_log(self.log_file)
        self.log_file.close()
        self._closed = True
        return self._closed_log


def run_quickshell_test_lifecycle_tests() -> None:
    class FakeProcess:
        def __init__(self, exits_on_terminate: bool = True):
            self.exits_on_terminate = exits_on_terminate
            self.returncode = None
            self.actions = []

        def poll(self):
            return self.returncode

        def terminate(self):
            self.actions.append("terminate")
            if self.exits_on_terminate:
                self.returncode = 0

        def wait(self, timeout=None):
            self.actions.append(("wait", timeout))
            if self.returncode is None:
                raise subprocess.TimeoutExpired("fake-qs", timeout)
            return self.returncode

        def kill(self):
            self.actions.append("kill")
            self.returncode = -9

    def make_test(process: FakeProcess) -> QuickshellTest:
        test = QuickshellTest.__new__(QuickshellTest)
        test.config_dir = Path(".")
        test.log_file = tempfile.TemporaryFile(mode="w+b")
        test.process = process
        test._closed = False
        test._closed_log = ""
        return test

    ready_test = make_test(FakeProcess())
    readiness_results = [
        subprocess.CompletedProcess(
            args=["qs", "ipc", "show"],
            returncode=0,
            stdout="target tests\n",
            stderr="",
        ),
        subprocess.CompletedProcess(
            args=["qs", "ipc", "show"],
            returncode=0,
            stdout="target tests\ntarget island\n",
            stderr="",
        ),
    ]
    with patch("subprocess.run", side_effect=readiness_results) as run_mock:
        ready_test._wait_for_ready()
    readiness_timeouts = [
        call.kwargs.get("timeout") for call in run_mock.call_args_list
    ]
    report(
        "Quickshell readiness still waits for both IPC targets",
        len(readiness_timeouts) == 2
        and all(
            timeout is not None and 0 < timeout <= IPC_READINESS_TIMEOUT
            for timeout in readiness_timeouts
        ),
    )
    ready_test.close()

    hanging_test = make_test(FakeProcess())
    real_subprocess_run = subprocess.run
    hanging_timeouts = []

    def run_hanging_ipc(*args, **kwargs):
        timeout = kwargs["timeout"]
        hanging_timeouts.append(timeout)
        return real_subprocess_run(
            [
                sys.executable,
                "-c",
                "import time; time.sleep(30)",
            ],
            capture_output=True,
            text=True,
            timeout=timeout,
        )

    try:
        with (
            patch("subprocess.run", side_effect=run_hanging_ipc),
            patch(__name__ + ".QUICKSHELL_STARTUP_TIMEOUT", 0.15),
            patch(__name__ + ".IPC_READINESS_TIMEOUT", 0.05),
        ):
            try:
                hanging_test._wait_for_ready()
            except RuntimeError as error:
                hanging_error = str(error)
            else:
                hanging_error = ""
    finally:
        hanging_test.close()
    report(
        "Hanging IPC readiness subprocesses are bounded by the startup deadline",
        bool(hanging_error)
        and "Timed out waiting for isolated Quickshell IPC targets"
        in hanging_error
        and "IPC readiness subprocess timed out" in hanging_error
        and bool(hanging_timeouts)
        and all(0 < timeout <= 0.05 for timeout in hanging_timeouts),
    )

    failed_process = FakeProcess()
    failed_log_files = []

    def fake_popen(*args, **kwargs):
        kwargs["stdout"].write(b"simulated Quickshell startup diagnostics\n")
        failed_log_files.append(kwargs["stdout"])
        return failed_process

    def timed_out_readiness(*args, **kwargs):
        raise subprocess.TimeoutExpired(
            args[0], kwargs["timeout"], stderr="simulated IPC timeout"
        )

    with (
        patch("subprocess.Popen", side_effect=fake_popen),
        patch("subprocess.run", side_effect=timed_out_readiness),
        patch(__name__ + ".QUICKSHELL_STARTUP_TIMEOUT", 0.02),
        patch(__name__ + ".IPC_READINESS_TIMEOUT", 0.01),
    ):
        try:
            QuickshellTest(Path("."), {})
        except RuntimeError as error:
            startup_error = str(error)
        else:
            startup_error = ""
    report(
        "Startup timeout terminates and waits for the live Quickshell process",
        bool(startup_error)
        and "IPC readiness subprocess timed out" in startup_error
        and "simulated Quickshell startup diagnostics" in startup_error
        and failed_process.actions == ["terminate", ("wait", 5)]
        and len(failed_log_files) == 1
        and failed_log_files[0].closed,
    )

    cleanup_test = make_test(FakeProcess())
    cleanup_test.log_file.write(b"cleanup diagnostic\n")
    cleanup_log = cleanup_test.close()
    repeated_cleanup_log = cleanup_test.close()
    report(
        "Quickshell cleanup remains idempotent and preserves logs",
        cleanup_log == "cleanup diagnostic\n"
        and repeated_cleanup_log == cleanup_log
        and cleanup_test.process.actions == ["terminate", ("wait", 5)]
        and cleanup_test.log_file.closed,
    )

    escalation_test = make_test(FakeProcess(exits_on_terminate=False))
    escalation_test.close()
    report(
        "Quickshell cleanup escalates to kill only after wait times out",
        escalation_test.process.actions
        == [
            "terminate",
            ("wait", 5),
            "kill",
            ("wait", 5),
        ],
    )


def wait_for_settings_state(
    test: QuickshellTest,
    label: str,
    predicate,
    timeout: float = 10,
) -> dict:
    deadline = time.monotonic() + timeout
    latest_state = None

    while time.monotonic() < deadline:
        test.call("tests", "reportSettingsState", label)
        try:
            latest_state = latest_json(
                read_log(test.log_file), "TEST_SETTINGS_STATE", label
            )
        except RuntimeError:
            pass

        if latest_state is not None and predicate(latest_state):
            return latest_state
        time.sleep(0.05)

    raise RuntimeError(
        f"Timed out waiting for settings state {label!r}: {latest_state}"
    )


def wait_for_settings_saved(
    test: QuickshellTest,
    label: str,
    timeout: float = 10,
) -> dict:
    return wait_for_settings_state(
        test,
        label,
        lambda state: state.get("persistenceReady") is True
        and state.get("writePending") is False,
        timeout,
    )


def migration_settings(
    pill_color: str,
    accent_color: str,
    top_margin: int = 8,
) -> dict:
    return {
        "pillColor": pill_color,
        "accentColor": accent_color,
        "useWallpaperAccent": True,
        "topMargin": top_margin,
        "followPanel": True,
        "animationsEnabled": True,
        "spotifyEnabled": True,
        "visualizerEnabled": True,
        "batteryEnabled": True,
        "workspaceEnabled": True,
        "notificationsEnabled": True,
        "powerMenuEnabled": True,
    }


def run_settings_migration_tests(
    config_dir: Path,
    process_env: dict,
    legacy_path: Path,
) -> None:
    def run_case(
        label: str,
        environment: dict,
        predicate,
    ) -> tuple[QuickshellTest, dict]:
        test = QuickshellTest(config_dir, environment)
        try:
            state = wait_for_settings_state(test, label, predicate)
            return test, state
        except Exception:
            test.close()
            raise

    with tempfile.TemporaryDirectory(
        prefix="pocket-dots-settings-migration-",
        dir=config_dir,
    ) as case_name:
        case_dir = Path(case_name)
        home = case_dir / "home"
        home.mkdir()
        xdg_config = case_dir / "xdg"
        environment = process_env.copy()
        environment["HOME"] = str(home)
        environment["XDG_CONFIG_HOME"] = str(xdg_config)
        target_path = xdg_config / "pocket-dots" / "settings.json"

        legacy_payload = json.dumps(
            migration_settings("#fedcba", "#9abcde", 73),
            indent=2,
        ).encode("utf-8")
        legacy_path.write_bytes(legacy_payload)

        test, state = run_case(
            "legacy-migrated",
            environment,
            lambda value: value.get("migrationPhase") == "ready"
            and value.get("persistenceReady") is True,
        )
        try:
            migrated = wait_for_stable_file(target_path)
            report(
                "Settings migration copies legacy values and raw JSON",
                migrated == legacy_payload
                and state["pillColor"] == "#fedcba"
                and state["topMargin"] == 73
                and state["configHome"] == str(xdg_config)
                and state["destinationPath"] == str(target_path)
                and state["persistenceState"] == "writable"
                and not state["persistenceUiVisible"],
            )
            test.call("tests", "setTestColor", "pillColor", "#abcdef")
            wait_for_stable_file(target_path)
            wait_for_settings_saved(test, "legacy-migration-save")
            report(
                "Settings migration writes later edits only to destination",
                json.loads(target_path.read_text(encoding="utf-8"))["pillColor"]
                == "#abcdef"
                and legacy_path.read_bytes() == legacy_payload,
            )
        finally:
            migration_log = test.close()
        check_qml_results(migration_log)

        destination_after_edit = target_path.read_bytes()
        legacy_after_migration = legacy_path.read_bytes()
        test, state = run_case(
            "legacy-migration-restarted",
            environment,
            lambda value: value.get("migrationPhase") == "ready"
            and value.get("persistenceReady") is True,
        )
        try:
            report(
                "Settings migration is idempotent",
                state["pillColor"] == "#abcdef"
                and target_path.read_bytes() == destination_after_edit
                and legacy_path.read_bytes() == legacy_after_migration,
            )
        finally:
            migration_log = test.close()
        check_qml_results(migration_log)

    with tempfile.TemporaryDirectory(
        prefix="pocket-dots-settings-precedence-",
        dir=config_dir,
    ) as case_name:
        case_dir = Path(case_name)
        home = case_dir / "home"
        home.mkdir()
        xdg_config = case_dir / "xdg"
        target_path = xdg_config / "pocket-dots" / "settings.json"
        target_path.parent.mkdir(parents=True)
        target_payload = json.dumps(
            migration_settings("#123456", "#654321", 41),
            indent=2,
        ).encode("utf-8")
        legacy_payload = json.dumps(
            migration_settings("#abcdef", "#fedcba", 99),
            indent=2,
        ).encode("utf-8")
        target_path.write_bytes(target_payload)
        legacy_path.write_bytes(legacy_payload)
        environment = process_env.copy()
        environment["HOME"] = str(home)
        environment["XDG_CONFIG_HOME"] = str(xdg_config)

        test, state = run_case(
            "destination-precedence",
            environment,
            lambda value: value.get("migrationPhase") == "ready"
            and value.get("persistenceReady") is True,
        )
        try:
            report(
                "Existing destination wins without overwriting either file",
                state["pillColor"] == "#123456"
                and state["topMargin"] == 41
                and target_path.read_bytes() == target_payload
                and legacy_path.read_bytes() == legacy_payload,
            )
        finally:
            migration_log = test.close()
        check_qml_results(migration_log)

    with tempfile.TemporaryDirectory(
        prefix="pocket-dots-settings-invalid-destination-",
        dir=config_dir,
    ) as case_name:
        case_dir = Path(case_name)
        home = case_dir / "home"
        home.mkdir()
        xdg_config = case_dir / "xdg"
        target_path = xdg_config / "pocket-dots" / "settings.json"
        target_path.parent.mkdir(parents=True)
        target_payload = b"{invalid json"
        target_path.write_bytes(target_payload)
        legacy_payload = json.dumps(
            migration_settings("#abcdef", "#123456"),
            indent=2,
        ).encode("utf-8")
        legacy_path.write_bytes(legacy_payload)
        environment = process_env.copy()
        environment["HOME"] = str(home)
        environment["XDG_CONFIG_HOME"] = str(xdg_config)

        test, state = run_case(
            "invalid-destination",
            environment,
            lambda value: value.get("migrationPhase") == "blocked"
            and value.get("persistenceReady") is False,
        )
        try:
            test.call("tests", "setTestColor", "pillColor", "#aabbcc")
            time.sleep(0.2)
            report(
                "Invalid destination and legacy files are preserved",
                target_path.read_bytes() == target_payload
                and legacy_path.read_bytes() == legacy_payload,
            )
        finally:
            migration_log = test.close()
        check_qml_results(migration_log)

    with tempfile.TemporaryDirectory(
        prefix="pocket-dots-settings-partial-legacy-",
        dir=config_dir,
    ) as case_name:
        case_dir = Path(case_name)
        home = case_dir / "home"
        home.mkdir()
        xdg_config = case_dir / "xdg"
        target_path = xdg_config / "pocket-dots" / "settings.json"
        partial_payload = b'{"pillColor":"#0a1b2c","futureSetting":7}\n'
        legacy_path.write_bytes(partial_payload)
        environment = process_env.copy()
        environment["HOME"] = str(home)
        environment["XDG_CONFIG_HOME"] = str(xdg_config)

        test, state = run_case(
            "partial-legacy",
            environment,
            lambda value: value.get("migrationPhase") == "ready"
            and value.get("persistenceReady") is True,
        )
        try:
            report(
                "Partial legacy settings keep defaults for missing keys",
                state["pillColor"] == "#0a1b2c"
                and state["topMargin"] == 8
                and state["spotifyEnabled"] is True
                and target_path.read_bytes() == partial_payload
                and legacy_path.read_bytes() == partial_payload,
                str(state),
            )
        finally:
            migration_log = test.close()
        check_qml_results(migration_log)

    for label, xdg_value in (
        ("empty-xdg", ""),
        ("relative-xdg", "relative-config"),
        ("root-xdg", "/"),
    ):
        with tempfile.TemporaryDirectory(
            prefix=f"pocket-dots-settings-{label}-",
            dir=config_dir,
        ) as case_name:
            case_dir = Path(case_name)
            home = case_dir / "home"
            home.mkdir()
            expected_path = home / ".config" / "pocket-dots" / "settings.json"
            legacy_path.unlink(missing_ok=True)
            environment = process_env.copy()
            environment["HOME"] = str(home)
            environment["XDG_CONFIG_HOME"] = xdg_value

            test, state = run_case(
                label,
                environment,
                lambda value: value.get("migrationPhase") == "ready"
                and value.get("persistenceReady") is True,
            )
            try:
                report(
                    f"Settings migration uses HOME fallback for {label}",
                    state["pillColor"] == "#101010"
                    and state["configHome"] == str(home / ".config")
                    and state["destinationPath"]
                    == str(expected_path)
                    and not expected_path.exists(),
                )
                test.call("tests", "setTestColor", "pillColor", "#123abc")
                wait_for_stable_file(expected_path)
                wait_for_settings_saved(test, f"{label}-save")
                report(
                    f"Settings migration saves under HOME fallback for {label}",
                    json.loads(expected_path.read_text(encoding="utf-8"))[
                        "pillColor"
                    ] == "#123abc",
                )
            finally:
                migration_log = test.close()
            check_qml_results(migration_log)

    for label, environment_mode in (
        ("empty-config-environment", "empty"),
        ("unset-config-environment", "unset"),
        ("root-config-environment", "root"),
    ):
        with tempfile.TemporaryDirectory(
            prefix=f"pocket-dots-settings-{label}-",
            dir=config_dir,
        ) as case_name:
            case_dir = Path(case_name)
            cache_dir = case_dir / "cache"
            cache_dir.mkdir()
            legacy_path.unlink(missing_ok=True)
            environment = process_env.copy()
            environment["XDG_CACHE_HOME"] = str(cache_dir)
            if environment_mode == "unset":
                environment.pop("HOME", None)
                environment.pop("XDG_CONFIG_HOME", None)
            elif environment_mode == "root":
                environment["HOME"] = "/"
                environment["XDG_CONFIG_HOME"] = "/"
            else:
                environment["HOME"] = ""
                environment["XDG_CONFIG_HOME"] = ""

            test, state = run_case(
                label,
                environment,
                lambda value: value.get("migrationPhase") == "blocked"
                and value.get("destinationPath") == ""
                and value.get("persistenceState") == "error",
            )
            try:
                test.call(
                    "tests", "setTestColor", "pillColor", "#cba987"
                )
                state = wait_for_settings_state(
                    test,
                    f"{label}-still-read-only",
                    lambda value: value.get("persistenceState") == "error"
                    and value.get("writePending") is False,
                )
                report(
                    f"Missing config environment never resolves a destination for {label}",
                    state["configHome"] == ""
                    and state["destinationPath"] == ""
                    and state["persistenceUiVisible"]
                    and state["persistenceMessage"].find(
                        "valid absolute, non-root"
                    ) != -1
                    and state["pillColor"] == "#cba987"
                    and not (
                        case_dir / "pocket-dots" / "settings.json"
                    ).exists(),
                    str(state),
                )
            finally:
                migration_log = test.close()
            check_qml_results(migration_log)

    if os.geteuid() != 0:
        with tempfile.TemporaryDirectory(
            prefix="pocket-dots-settings-save-failure-",
            dir=config_dir,
        ) as case_name:
            case_dir = Path(case_name)
            home = case_dir / "home"
            home.mkdir()
            xdg_config = case_dir / "xdg"
            target_directory = xdg_config / "pocket-dots"
            target_directory.mkdir(parents=True)
            target_path = target_directory / "settings.json"
            target_payload = json.dumps(
                migration_settings("#123456", "#654321"),
                indent=2,
            ).encode("utf-8")
            target_path.write_bytes(target_payload)
            target_directory.chmod(0o555)
            environment = process_env.copy()
            environment["HOME"] = str(home)
            environment["XDG_CONFIG_HOME"] = str(xdg_config)

            try:
                test, state = run_case(
                    "save-failure",
                    environment,
                    lambda value: value.get("migrationPhase") == "ready"
                    and value.get("persistenceReady") is True,
                )
                try:
                    test.call(
                        "tests", "setTestColor", "pillColor", "#aabbcc"
                    )
                    state = wait_for_settings_state(
                        test,
                        "save-failure-reported",
                        lambda value: value.get("persistenceState") == "error"
                        and value.get("writePending") is False,
                    )
                    report(
                        "Failed settings save is visible and not reported as saved",
                        state["pillColor"] == "#aabbcc"
                        and state["persistenceUiVisible"]
                        and "save failed" in state["persistenceMessage"]
                        and target_path.read_bytes() == target_payload,
                        str(state),
                    )
                finally:
                    migration_log = test.close()
                check_qml_results(migration_log)
            finally:
                target_directory.chmod(0o755)

        with tempfile.TemporaryDirectory(
            prefix="pocket-dots-settings-permission-failure-",
            dir=config_dir,
        ) as case_name:
            case_dir = Path(case_name)
            home = case_dir / "home"
            home.mkdir()
            xdg_config = case_dir / "xdg"
            target_directory = xdg_config / "pocket-dots"
            target_directory.mkdir(parents=True)
            target_directory.chmod(0o555)
            target_path = target_directory / "settings.json"
            legacy_payload = json.dumps(
                migration_settings("#8899aa", "#112233"),
                indent=2,
            ).encode("utf-8")
            legacy_path.write_bytes(legacy_payload)
            environment = process_env.copy()
            environment["HOME"] = str(home)
            environment["XDG_CONFIG_HOME"] = str(xdg_config)

            try:
                test, state = run_case(
                    "permission-fallback",
                    environment,
                    lambda value: value.get("migrationPhase") == "ready"
                    and value.get("persistenceReady") is False,
                )
                try:
                    test.call(
                        "tests", "setTestColor", "pillColor", "#aabbcc"
                    )
                    state = wait_for_settings_state(
                        test,
                        "permission-fallback-read-only",
                        lambda value: value.get("persistenceState")
                        == "readonly"
                        and value.get("writePending") is False,
                    )
                    report(
                        "Read-only persistence keeps edits in memory and preserves legacy settings",
                        not target_path.exists()
                        and legacy_path.read_bytes() == legacy_payload
                        and state["pillColor"] == "#aabbcc"
                        and state["persistenceUiVisible"]
                        and "read-only mode" in state["persistenceMessage"],
                        str(state),
                    )
                finally:
                    migration_log = test.close()
                check_qml_results(migration_log)
            finally:
                target_directory.chmod(0o755)


class FakeMprisPlayer:
    def __init__(self, config_dir: Path, bus_name: str):
        safe_name = bus_name.replace(".", "_")
        self.bus_name = bus_name
        self.state_path = config_dir / f"{safe_name}-state.json"
        self.stats_path = config_dir / f"{safe_name}-stats.json"
        self.process = subprocess.Popen(
            [
                sys.executable,
                "-c",
                FAKE_MPRIS_SCRIPT,
                bus_name,
                str(self.state_path),
                str(self.stats_path),
            ],
            env=os.environ.copy(),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        self._wait_ready()

    def _wait_ready(self) -> None:
        deadline = time.monotonic() + 5
        last_error = ""
        while time.monotonic() < deadline:
            if self.process.poll() is not None:
                raise RuntimeError(
                    f"Fake MPRIS service {self.bus_name} exited during startup"
                )
            result = subprocess.run(
                [
                    shutil.which("gdbus") or "gdbus",
                    "introspect",
                    "--session",
                    "--dest",
                    self.bus_name,
                    "--object-path",
                    "/org/mpris/MediaPlayer2",
                ],
                capture_output=True,
                text=True,
                timeout=2,
            )
            if result.returncode == 0:
                return
            last_error = result.stderr.strip()
            time.sleep(0.05)
        self.stop()
        raise RuntimeError(
            f"Fake MPRIS service {self.bus_name} did not register: {last_error}"
        )

    def update(self, **changes) -> None:
        state = json.loads(self.state_path.read_text(encoding="utf-8"))
        state.update(changes)
        temporary = self.state_path.with_suffix(".json.tmp")
        temporary.write_text(json.dumps(state), encoding="utf-8")
        temporary.replace(self.state_path)

    def stats(self) -> dict:
        if not self.stats_path.exists():
            return {"positionGets": 0, "actions": []}
        try:
            return json.loads(self.stats_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            return {"positionGets": 0, "actions": []}

    def stop(self) -> None:
        if self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait(timeout=3)


def spotify_state(test: QuickshellTest, label: str) -> dict:
    test.call("tests", "reportSpotifyState", label)
    return latest_json(
        read_log(test.log_file), "TEST_SPOTIFY_STATE", label
    )


def wait_for_spotify_state(
    test: QuickshellTest,
    predicate,
    label: str,
    timeout: float = 6,
) -> dict:
    deadline = time.monotonic() + timeout
    attempt = 0
    last_state = {}
    while time.monotonic() < deadline:
        last_state = spotify_state(test, f"{label}-{attempt}")
        if predicate(last_state):
            return last_state
        attempt += 1
        time.sleep(0.1)
    return last_state


def write_plasma_image_config(config_path: Path, image_path: Path) -> None:
    config = (
        "[Containments][1]\n"
        "wallpaperplugin=org.kde.image\n"
        "[Containments][1][Wallpaper][org.kde.image][General]\n"
        f"Image={image_path}\n"
    )
    temporary = config_path.with_suffix(".tmp")
    temporary.write_text(config, encoding="utf-8")
    temporary.replace(config_path)


def wallpaper_state(test: QuickshellTest, label: str) -> dict:
    test.call("tests", "reportWallpaperState", label)
    return latest_json(
        read_log(test.log_file), "TEST_WALLPAPER_STATE", label
    )


def wait_for_wallpaper_state(
    test: QuickshellTest,
    predicate,
    label: str,
    timeout: float = 6,
) -> dict:
    deadline = time.monotonic() + timeout
    attempt = 0
    last_state = {}
    while time.monotonic() < deadline:
        last_state = wallpaper_state(test, f"{label}-{attempt}")
        if predicate(last_state):
            return last_state
        attempt += 1
        time.sleep(0.08)
    return last_state


def color_has_dominant_channel(state: dict, channel: int) -> bool:
    color = state.get("color")
    return (
        isinstance(color, list)
        and len(color) == 3
        and color[channel] >= 150
        and all(color[index] <= 60 for index in range(3) if index != channel)
    )


def wait_for_mpris_action(
    player: FakeMprisPlayer,
    names: str | set[str],
    after_count: int = 0,
    timeout: float = 3,
) -> bool:
    expected_names = {names} if isinstance(names, str) else names
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if any(
            action["name"] in expected_names
            for action in player.stats()["actions"][after_count:]
        ):
            return True
        time.sleep(0.05)
    return False


def cava_events(path: Path) -> list[dict]:
    if not path.exists():
        return []
    return [
        json.loads(line)
        for line in path.read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]


def wait_for_cava_event(
    path: Path,
    event: str,
    *,
    mode: str | None = None,
    label: str | None = None,
    timeout: float = 5,
) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        for item in cava_events(path):
            if item.get("event") != event:
                continue
            if mode is not None and item.get("mode") != mode:
                continue
            if label is not None and item.get("label") != label:
                continue
            return True
        time.sleep(0.02)
    return False


def wait_for_cava_counts(
    path: Path, starts: int, exits: int, timeout: float
) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        events = cava_events(path)
        actual_starts = sum(item.get("event") == "started" for item in events)
        actual_exits = sum(item.get("event") == "exiting" for item in events)
        if actual_starts >= starts and actual_exits >= exits:
            return True
        time.sleep(0.05)
    return False


def read_cava_state(test: QuickshellTest, label: str) -> dict:
    test.call("tests", "reportCavaState", label)
    return latest_json(read_log(test.log_file), "TEST_CAVA_STATE", label)


def wait_for_cava_state(
    test: QuickshellTest,
    predicate,
    label: str,
    timeout: float,
) -> dict:
    deadline = time.monotonic() + timeout
    attempt = 0
    last_state = {}
    while time.monotonic() < deadline:
        last_state = read_cava_state(test, f"{label}-{attempt}")
        if predicate(last_state):
            return last_state
        attempt += 1
        time.sleep(0.08)
    return last_state


def cava_levels_match(levels, expected: list[float]) -> bool:
    return (
        isinstance(levels, list)
        and len(levels) == 6
        and all(
            isinstance(actual, (float, int))
            and abs(actual - wanted) < 0.00001
            for actual, wanted in zip(levels, expected)
        )
    )


def wait_for_cava_levels(
    test: QuickshellTest,
    label: str,
    expected: list[float],
    timeout: float = 1.5,
) -> tuple[bool, dict]:
    deadline = time.monotonic() + timeout
    attempt = 0
    state = {}
    while time.monotonic() < deadline:
        state = read_cava_state(test, f"{label}-{attempt}")
        if cava_levels_match(state.get("levels"), expected):
            return True, state
        attempt += 1
        time.sleep(0.04)
    return False, state


def check_qml_results(log_text: str) -> None:
    results = re.findall(r"TEST_RESULT ([\w-]+) (PASS|FAIL)", log_text)
    if not results:
        return
    for name, result in results:
        report(f"QML {name}", result == "PASS")


def wait_for_stable_file(path: Path, timeout: float = 8) -> bytes:
    deadline = time.monotonic() + timeout
    previous = None
    stable_count = 0
    while time.monotonic() < deadline:
        if path.is_file():
            contents = path.read_bytes()
            stat = path.stat()
            current = (stat.st_mtime_ns, len(contents), contents)
            if current == previous:
                stable_count += 1
                if stable_count >= 2:
                    return contents
            else:
                stable_count = 0
                previous = current
        time.sleep(0.15)
    raise RuntimeError(f"Settings file did not become stable: {path}")


def system_monitor_state(test: QuickshellTest, label: str) -> dict:
    test.call("tests", "reportSystemSample", label)
    return latest_json(
        read_log(test.log_file), "TEST_SYSTEM_SAMPLE", label
    )


def wait_for_initial_system_sample(
    test: QuickshellTest, label: str, timeout: float = 0.75
) -> dict:
    deadline = time.monotonic() + timeout
    attempt = 0
    state = {}
    while time.monotonic() < deadline:
        state = system_monitor_state(test, f"{label}-{attempt}")
        if (
            state["samplerRunning"]
            and state["hasBaseline"]
            and state["memory"] >= 0
        ):
            return state
        attempt += 1
        time.sleep(0.05)
    return state


def check_sample(
    test: QuickshellTest, label: str, needed: bool, valid: bool
) -> dict:
    state = system_monitor_state(test, label)
    report(
        f"SystemMonitor {label} demand",
        state["metricsNeeded"] is needed
        and state["samplerRunning"] is needed,
        str(state),
    )
    if valid:
        report(
            f"SystemMonitor {label} readings",
            isinstance(state["cpu"], int)
            and 0 <= state["cpu"] <= 100
            and isinstance(state["memory"], int)
            and 0 <= state["memory"] <= 100,
            str(state),
        )
    else:
        report(
            f"SystemMonitor {label} readings cleared",
            state["cpu"] == -1
            and state["memory"] == -1
            and not state["hasBaseline"],
            str(state),
        )
    return state


def check_panel_state(test: QuickshellTest, label: str) -> dict:
    test.call("tests", "reportPanelState", label)
    return latest_json(read_log(test.log_file), "TEST_PANEL_STATE", label)


def run_cava_tests(
    test: QuickshellTest,
    scenario_path: Path,
    control_path: Path,
    events_path: Path,
    fake_cava_path: Path,
) -> None:
    config = (ROOT / "cava-pocketdots.conf").read_text(encoding="utf-8")
    audio_bars = (ROOT / "components" / "AudioBars.qml").read_text(
        encoding="utf-8"
    )
    cava_source = (ROOT / "services" / "Cava.qml").read_text(encoding="utf-8")
    shell_source = (ROOT / "shell.qml").read_text(encoding="utf-8")
    report(
        "CAVA frame-rate, bar-count, and animation invariants",
        re.search(r"(?m)^\s*framerate\s*=\s*24\s*$", config) is not None
        and re.search(r"(?m)^\s*bars\s*=\s*6\s*$", config) is not None
        and re.search(r"(?m)^\s*duration:\s*75\s*$", audio_bars) is not None
        and "Math.min(8000, 500 * Math.pow(2, restartAttempts - 1))"
        in cava_source
        and "maxRestartAttempts: 5" in cava_source
        and "interval: 10000" in cava_source,
    )
    report(
        "CAVA production active gates remain intact",
        re.search(
            r"Cava\s*\{\s*id:\s*cava\s*active:\s*"
            r"appSettings\.visualizerEnabled\s*&&\s*"
            r"appSettings\.spotifyEnabled\s*&&\s*"
            r"spotify\.isPlaying\s*&&\s*"
            r"!panelWatcher\.islandHidden",
            shell_source,
            flags=re.S,
        )
        is not None,
    )

    frame_expectations = [
        ("valid", [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]),
        ("bounds", [0, 0, 0.5, 1, 1, 0.25]),
        ("invalid-numeric", [0, 0.2, 0, 0.4, 0.5, 0.6]),
        ("extra-fields", [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]),
        ("before-missing", [0.2, 0.3, 0.4, 0.5, 0.6, 0.7]),
        ("missing-fields", [0, 0, 0, 0, 0, 0]),
        ("before-empty", [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]),
        ("empty-line", [0, 0, 0, 0, 0, 0]),
        ("before-whitespace", [0.2, 0.3, 0.4, 0.5, 0.6, 0.7]),
        ("whitespace-only", [0, 0, 0, 0, 0, 0]),
        ("before-malformed", [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]),
        ("malformed-delimiters", [0, 0, 0, 0, 0, 0]),
        ("final-valid", [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]),
    ]

    scenario_path.write_text("frames", encoding="utf-8")
    control_path.write_text("", encoding="utf-8")
    events_path.write_text("", encoding="utf-8")
    test.call("tests", "setCavaActive", "true")
    report(
        "CAVA fake parser process starts",
        wait_for_cava_event(events_path, "started", mode="frames"),
    )

    for label, expected in frame_expectations:
        emitted = wait_for_cava_event(
            events_path, "frame", mode="frames", label=label
        )
        report(f"CAVA fake frame {label} emitted", emitted)
        if emitted:
            matches, state = wait_for_cava_levels(test, label, expected)
        else:
            state = read_cava_state(test, f"missing-frame-{label}")
            matches = False
        report(f"CAVA output frame {label}", matches, str(state.get("levels")))
        control_path.write_text(label, encoding="utf-8")

    test.call("tests", "setCavaActive", "false")
    stopped = read_cava_state(test, "frames-stopped")
    report(
        "CAVA stop clears levels",
        stopped["active"] is False
        and stopped["processWanted"] is False
        and stopped["levels"] == [0, 0, 0, 0, 0, 0],
    )
    report(
        "CAVA fake parser process terminates",
        wait_for_cava_event(events_path, "terminated", mode="frames"),
    )

    scenario_path.write_text("startup-failure", encoding="utf-8")
    events_path.write_text("", encoding="utf-8")
    test.call("tests", "setCavaActive", "true")
    startup_pending = wait_for_cava_state(
        test,
        lambda state: state.get("restartAttempts") == 1
        and state.get("processWanted") is False,
        "early-startup-failure",
        timeout=3,
    )
    report(
        "CAVA early process failure enters retry backoff",
        startup_pending.get("restartAttempts") == 1
        and startup_pending.get("processWanted") is False,
        str(startup_pending),
    )
    test.call("tests", "setCavaActive", "false")

    scenario_path.write_text("crash", encoding="utf-8")
    events_path.write_text("", encoding="utf-8")
    test.call("tests", "setCavaActive", "true")
    all_attempts_ran = wait_for_cava_counts(
        events_path, starts=6, exits=6, timeout=25
    )
    capped_state = wait_for_cava_state(
        test,
        lambda state: state.get("restartAttempts") == 5
        and state.get("processWanted") is False,
        "retry-cap-final",
        timeout=2,
    )
    report(
        "CAVA unexpected exits retry to the five-attempt cap",
        all_attempts_ran
        and capped_state.get("active") is True
        and capped_state.get("restartAttempts") == 5
        and capped_state.get("processWanted") is False,
        str(capped_state),
    )
    retry_events = cava_events(events_path)
    starts = [event for event in retry_events if event["event"] == "started"]
    exits = [event for event in retry_events if event["event"] == "exiting"]
    report(
        "CAVA retry cap launches initial process plus five retries",
        len(starts) == 6 and len(exits) == 6,
        f"starts={len(starts)} exits={len(exits)}",
    )
    expected_delays = [0.5, 1, 2, 4, 8]
    measured_delays = [
        starts[index + 1]["time"] - exits[index]["time"]
        for index in range(min(len(exits), max(0, len(starts) - 1)))
    ]
    report(
        "CAVA backoff progresses from 500 ms to 8 seconds",
        len(measured_delays) == len(expected_delays)
        and all(
            expected <= measured <= expected + 0.7
            for measured, expected in zip(measured_delays, expected_delays)
        ),
        str([round(delay, 2) for delay in measured_delays]),
    )
    report(
        "CAVA retry cap warning is logged",
        "Pocket Dots: CAVA restart limit reached" in read_log(test.log_file),
    )

    test.call("tests", "setCavaActive", "false")
    scenario_path.write_text("startup-failure", encoding="utf-8")
    events_path.write_text("", encoding="utf-8")
    test.call("tests", "setCavaActive", "true")
    pending = wait_for_cava_state(
        test,
        lambda state: state.get("restartAttempts") == 1
        and state.get("processWanted") is False,
        "startup-failure",
        timeout=3,
    )
    report(
        "CAVA early startup failure schedules recovery",
        pending.get("restartAttempts") == 1
        and pending.get("processWanted") is False,
        str(pending),
    )
    scenario_path.write_text("stable", encoding="utf-8")
    stable_started = wait_for_cava_event(
        events_path, "started", mode="stable", timeout=4
    )
    report("CAVA retries into stable process", stable_started)
    stable_state = read_cava_state(test, "stable-before-reset")
    report(
        "CAVA retry count retained until stable interval",
        stable_state["restartAttempts"] == 1 and stable_state["processWanted"],
        str(stable_state),
    )
    time.sleep(10.3)
    reset_state = read_cava_state(test, "stable-after-reset")
    report(
        "CAVA retries reset after ten stable seconds",
        reset_state["restartAttempts"] == 0
        and reset_state["processWanted"] is True,
        str(reset_state),
    )
    test.call("tests", "setCavaActive", "false")
    report(
        "CAVA stable process terminates when inactive",
        wait_for_cava_event(events_path, "terminated", mode="stable"),
    )

    disabled_path = fake_cava_path.with_suffix(".disabled")
    fake_cava_path.rename(disabled_path)
    try:
        scenario_path.write_text("stable", encoding="utf-8")
        events_path.write_text("", encoding="utf-8")
        test.call("tests", "setCavaActive", "true")
        pending = wait_for_cava_state(
            test,
            lambda state: state.get("restartAttempts", 0) >= 1
            or state.get("processWanted") is False,
            "missing-executable",
            timeout=3,
        )
        report(
            "CAVA missing-executable startup is detected and retried",
            pending.get("restartAttempts", 0) >= 1
            and pending.get("processWanted") is False,
            str(pending),
        )
        if pending.get("restartAttempts", 0) >= 1:
            disabled_path.rename(fake_cava_path)
            report(
                "CAVA retries after missing executable is restored",
                wait_for_cava_event(events_path, "started", mode="stable", timeout=3),
            )
    finally:
        if disabled_path.exists() and not fake_cava_path.exists():
            disabled_path.rename(fake_cava_path)

    test.call("tests", "setCavaActive", "false")
    time.sleep(0.1)
    scenario_path.write_text("crash", encoding="utf-8")
    for gate in ("paused", "hidden", "disabled"):
        events_path.write_text("", encoding="utf-8")
        test.call("tests", "setCavaActive", "true")
        wait_for_cava_event(events_path, "started", mode="crash")
        pending = wait_for_cava_state(
            test,
            lambda state: state.get("restartAttempts") >= 1
            and state.get("processWanted") is False,
            f"inactive-{gate}-pending",
            timeout=3,
        )
        report(
            f"CAVA enters retry wait before {gate} gate",
            pending.get("restartAttempts", 0) >= 1
            and pending.get("processWanted") is False,
            str(pending),
        )
        test.call("tests", "setCavaActive", "false")
        time.sleep(0.7)
        state = read_cava_state(test, f"inactive-{gate}-stopped")
        starts_after_stop = sum(
            event["event"] == "started" for event in cava_events(events_path)
        )
        report(
            f"CAVA does not retry while {gate}",
            starts_after_stop == 1
            and state["active"] is False
            and state["processWanted"] is False
            and state["restartAttempts"] == 0
            and state["levels"] == [0, 0, 0, 0, 0, 0],
            str(state),
        )


def run_spotify_tests(test: QuickshellTest, config_dir: Path) -> None:
    spotify_source = (ROOT / "services" / "Spotify.qml").read_text(
        encoding="utf-8"
    )
    marquee_source = (ROOT / "components" / "MarqueeText.qml").read_text(
        encoding="utf-8"
    )
    compact_source = (ROOT / "components" / "CompactView.qml").read_text(
        encoding="utf-8"
    )
    expanded_source = (ROOT / "components" / "ExpandedView.qml").read_text(
        encoding="utf-8"
    )
    album_art_source = (ROOT / "components" / "AlbumArt.qml").read_text(
        encoding="utf-8"
    )
    shell_source = (ROOT / "shell.qml").read_text(encoding="utf-8")
    island_source = (ROOT / "components" / "Island.qml").read_text(
        encoding="utf-8"
    )
    report(
        "Untrusted MPRIS artwork cannot reach Qt Image.source",
        'property string artworkUrl: ""' in spotify_source
        and "readonly property string mprisArtworkUrl:" in spotify_source
        and "source: artBox.artworkUrl" in album_art_source
        and island_source.count(
            "artworkUrl: island.spotifyService.artworkUrl"
        ) == 2
        and "artworkUrl: view.artworkUrl" in compact_source
        and "artworkUrl: view.artworkUrl" in expanded_source
        and "mprisArtworkUrl" not in album_art_source
        and "mprisArtworkUrl" not in island_source
        and "mprisArtworkUrl" not in compact_source
        and "mprisArtworkUrl" not in expanded_source,
    )
    report(
        "MPRIS and workspace labels explicitly use plain text",
        marquee_source.count("textFormat: Text.PlainText") == 4
        and compact_source.count('objectName: "external-workspace-text"') == 1
        and compact_source.count("textFormat: Text.PlainText") >= 1
        and expanded_source.count('objectName: "external-workspace-text"') == 2
        and expanded_source.count("textFormat: Text.PlainText") >= 2
        and island_source.count("textFormat: Text.PlainText") >= 2,
    )
    report(
        "Album artwork failures do not expose source URLs in logs",
        'console.warn("Album artwork failed to load")' in album_art_source
        and re.search(
            r"console\.(?:warn|error|info)\([^\n]*\bsource\b",
            album_art_source,
        )
        is None,
    )
    report(
        "Spotify keeps shared 500 ms position-polling gates",
        re.search(r"(?m)^\s*interval:\s*500\s*$", spotify_source) is not None
        and all(
            gate in spotify_source
            for gate in (
                "spotify.player !== null",
                "spotify.hasTrack",
                "spotify.isPlaying",
                "spotify.positionSupported",
                "spotify.positionViewVisible",
                "spotify.islandVisible",
            )
        ),
    )
    report(
        "Production uses one shared Spotify service for all screens",
        len(re.findall(r"(?m)^\s*Spotify\s*\{", shell_source)) == 1
        and "positionViewVisible: root.anyProgressRowVisible" in shell_source
        and "spotifyService: spotify" in shell_source,
    )
    report(
        "Production aggregates progress visibility per screen",
        "progressRowVisibilityByScreen" in shell_source
        and "root.progressRowVisibilityByScreen = nextVisibility" in shell_source
        and "onProgressRowVisibilityChanged:" in shell_source,
    )
    report(
        "Island progress row and destruction cleanup remain wired",
        "island.spotifyService.positionSupported" in island_source
        and "island.spotifyService.trackLength > 0" in island_source
        and "Component.onDestruction:" in island_source
        and "progressRowVisibilityChanged(screenName, false)" in island_source,
    )
    report(
        "Expanded progress row requires position support and track length",
        "visible: view.trackLength > 0 && view.positionSupported"
        in expanded_source,
    )

    state = spotify_state(test, "no-player")
    report(
        "Spotify handles no available MPRIS player",
        state["playerName"] == ""
        and state["hasTrack"] is False
        and state["isPlaying"] is False
        and state["position"] == 0,
        str(state),
    )
    test.call("tests", "toggleSpotifyPlaying")
    test.call("tests", "seekSpotifyTo", "30")
    state = spotify_state(test, "no-player-actions")
    report(
        "Spotify controls are safe with no player",
        state["playerName"] == "" and state["position"] == 0,
    )

    players: list[FakeMprisPlayer] = []
    try:
        primary = FakeMprisPlayer(
            config_dir, "org.mpris.MediaPlayer2.spotify"
        )
        players.append(primary)
        state = wait_for_spotify_state(
            test,
            lambda value: value.get("playerName") == primary.bus_name
            and value.get("hasTrack") is True
            and value.get("isPlaying") is True,
            "player-connected",
        )
        report(
            "Spotify selects a connected playing MPRIS player",
            state.get("playerName") == primary.bus_name
            and state.get("trackTitle") == "Test Track"
            and state.get("trackArtist") == "Test Artist"
            and state.get("isPlaying") is True,
            str(state),
        )
        report(
            "Spotify derives supported controls and duration",
            state.get("canTogglePlaying") is True
            and state.get("canGoPrevious") is True
            and state.get("canGoNext") is True
            and state.get("canSeek") is True
            and state.get("trackLength", 0) > 0
            and state.get("positionSupported") is True,
            str(state),
        )

        test.call("tests", "setProgressRowForScreen", "screen-a", "true")
        state = spotify_state(test, "playing-progress-visible")
        report(
            "Polling gate inputs are valid for a visible playing track",
            state["hasTrack"] is True
            and state["isPlaying"] is True
            and state["positionSupported"] is True
            and state["trackLength"] > 0
            and state["positionViewVisible"] is True
            and state["islandVisible"] is True,
            str(state),
        )
        test.call("tests", "setProgressRowForScreen", "screen-b", "true")
        both_visible = spotify_state(test, "both-screens-visible")
        report(
            "Multiple screens share one visible progress service",
            both_visible["positionViewVisible"] is True
            and both_visible["progressRows"]
            == {"screen-a": True, "screen-b": True},
            str(both_visible),
        )
        test.call("tests", "setProgressRowForScreen", "screen-a", "false")
        state = spotify_state(test, "one-screen-hidden")
        report(
            "One hidden screen does not disable another screen's progress",
            state["positionViewVisible"] is True
            and state["progressRows"] == {"screen-b": True},
            str(state),
        )
        test.call("tests", "setSpotifyIslandVisible", "false")
        hidden = spotify_state(test, "spotify-hidden")
        report(
            "Hidden Island fails the Spotify polling visibility gate",
            hidden["positionViewVisible"] is True
            and hidden["islandVisible"] is False,
            str(hidden),
        )
        test.call("tests", "setSpotifyIslandVisible", "true")
        test.call("tests", "setProgressRowForScreen", "screen-b", "false")
        state = spotify_state(test, "no-progress-rows")
        report(
            "Shared polling visibility stops when no screen needs progress",
            state["positionViewVisible"] is False
            and state["progressRows"] == {},
            str(state),
        )
        test.call("tests", "setProgressRowForScreen", "screen-a", "true")
        test.call("tests", "setProgressRowForScreen", "screen-a", "false")
        state = spotify_state(test, "destroyed-island-cleanup")
        report(
            "Simulated Island destruction removes its screen entry",
            state["positionViewVisible"] is False
            and "screen-a" not in state["progressRows"],
            str(state),
        )

        primary.update(title="", artist="")
        state = wait_for_spotify_state(
            test,
            lambda value: value.get("trackTitle") == "",
            "missing-metadata",
        )
        report(
            "Spotify treats missing title metadata as no track",
            state.get("hasTrack") is False
            and state.get("isPlaying") is False,
            str(state),
        )
        primary.update(title="Test Track", artist="Test Artist")
        wait_for_spotify_state(
            test,
            lambda value: value.get("hasTrack") is True,
            "metadata-restored",
        )

        markup_title = "<img src='http://127.0.0.1:9/no-image'>"
        unusual_artist = "Artist\tname\n\u200b"
        primary.update(title=markup_title, artist=unusual_artist)
        state = wait_for_spotify_state(
            test,
            lambda value: value.get("trackTitle") == markup_title
            and value.get("trackArtist") == unusual_artist,
            "literal-metadata",
        )
        report(
            "Spotify preserves markup-like and unusual metadata literally",
            state.get("trackTitle") == markup_title
            and state.get("trackArtist") == unusual_artist,
            str(state),
        )

        long_title = "T" * 300
        long_artist = "A" * 280
        primary.update(title=long_title, artist=long_artist)
        state = wait_for_spotify_state(
            test,
            lambda value: value.get("trackTitle") == long_title[:256]
            and value.get("trackArtist") == long_artist[:256],
            "long-metadata",
        )
        report(
            "Spotify bounds long MPRIS metadata at 256 graphemes",
            state.get("trackTitle") == long_title[:256]
            and state.get("trackArtist") == long_artist[:256]
            and len(state.get("trackTitle", "")) == 256
            and len(state.get("trackArtist", "")) == 256,
            str(state),
        )

        normal_artwork_url = (
            "https://open.spotify.com/image/example?token=test-token"
        )
        primary.update(
            title="Test Track",
            artist="Test Artist",
            artUrl=normal_artwork_url,
        )
        expected_remote_artwork_url = (
            "https://i.scdn.co/image/example?token=test-token"
        )
        state = wait_for_spotify_state(
            test,
            lambda value: value.get("trackTitle") == "Test Track"
            and value.get("mprisArtworkUrl") == expected_remote_artwork_url
            and value.get("artworkUrl") == "",
            "normal-artwork-url",
        )
        report(
            "Spotify retains remote URL separately but displays no remote art",
            state.get("mprisArtworkUrl") == expected_remote_artwork_url
            and state.get("artworkUrl") == ""
            and state.get("trackTitle") == "Test Track"
            and state.get("trackArtist") == "Test Artist"
            and state.get("isPlaying") is True
            and state.get("canTogglePlaying") is True
            and state.get("canGoPrevious") is True
            and state.get("canGoNext") is True
            and state.get("canSeek") is True,
            str(state),
        )
        loopback_artwork_url = "http://127.0.0.1:9/no-image"
        primary.update(artUrl=loopback_artwork_url)
        state = wait_for_spotify_state(
            test,
            lambda value: value.get("mprisArtworkUrl")
            == loopback_artwork_url
            and value.get("artworkUrl") == "",
            "loopback-artwork-url",
        )
        report(
            "Loopback MPRIS artwork URL is not sent to the image source",
            state.get("mprisArtworkUrl") == loopback_artwork_url
            and state.get("artworkUrl") == "",
            str(state),
        )
        primary.update(artUrl="https://example.invalid/" + "x" * 4097)
        state = wait_for_spotify_state(
            test,
            lambda value: value.get("mprisArtworkUrl") == ""
            and value.get("artworkUrl") == "",
            "overlong-artwork-url",
        )
        report(
            "Spotify rejects overlong MPRIS artwork URLs",
            state.get("mprisArtworkUrl") == ""
            and state.get("artworkUrl") == "",
        )
        primary.update(artUrl="")

        test.call("tests", "setProgressRowForScreen", "screen-pause", "true")
        before_pause_actions = len(primary.stats()["actions"])
        test.call("tests", "toggleSpotifyPlaying")
        paused = wait_for_spotify_state(
            test,
            lambda value: value.get("isPlaying") is False,
            "playback-paused",
        )
        report(
            "Spotify play/pause transition reaches MPRIS",
            paused.get("isPlaying") is False
            and paused.get("positionViewVisible") is True
            and wait_for_mpris_action(
                primary,
                {"Pause", "PlayPause"},
                after_count=before_pause_actions,
            ),
            str(paused),
        )
        before_resume_actions = len(primary.stats()["actions"])
        test.call("tests", "toggleSpotifyPlaying")
        playing = wait_for_spotify_state(
            test,
            lambda value: value.get("isPlaying") is True,
            "playback-resumed",
        )
        report(
            "Spotify resumes playback through MPRIS",
            playing.get("isPlaying") is True
            and wait_for_mpris_action(
                primary,
                {"Play", "PlayPause"},
                after_count=before_resume_actions,
            ),
            str(playing),
        )
        test.call("tests", "setProgressRowForScreen", "screen-pause", "false")

        primary.update(title="Changed Track", artist="Changed Artist")
        changed = wait_for_spotify_state(
            test,
            lambda value: value.get("trackTitle") == "Changed Track",
            "track-changed",
        )
        report(
            "Spotify receives track metadata changes",
            changed.get("trackArtist") == "Changed Artist"
            and changed.get("hasTrack") is True,
            str(changed),
        )

        primary.update(position=45_000_000)
        moved = wait_for_spotify_state(
            test,
            lambda value: abs(value.get("position", 0) - 45) < 1,
            "position-updated",
        )
        report(
            "Spotify receives MPRIS position updates",
            abs(moved.get("position", 0) - 45) < 1,
            str(moved),
        )
        test.call("tests", "seekSpotifyTo", "90")
        seek_recorded = wait_for_mpris_action(primary, "SetPosition")
        seek_actions = [
            action
            for action in primary.stats()["actions"]
            if action["name"] == "SetPosition"
        ]
        report(
            "Spotify seeking reaches MPRIS in track bounds",
            seek_recorded
            and seek_actions[-1].get("position") == 90_000_000,
            str(seek_actions[-1] if seek_actions else None),
        )
        primary.update(position=90_000_000)
        sought = wait_for_spotify_state(
            test,
            lambda value: abs(value.get("position", 0) - 90) < 1,
            "seek-position-updated",
        )
        report(
            "Spotify reflects the sought position",
            abs(sought.get("position", 0) - 90) < 1,
            str(sought),
        )

        primary.update(canSeek=False)
        unsupported_seek = wait_for_spotify_state(
            test,
            lambda value: value.get("canSeek") is False,
            "seek-unsupported",
        )
        report(
            "Spotify reports unsupported MPRIS seeking capability",
            unsupported_seek.get("canSeek") is False,
            str(unsupported_seek),
        )
        report(
            "ExpandedView gates seek requests when MPRIS disallows seeking",
            "if (view.canSeek)" in expanded_source
            and "view.seekRequested(" in expanded_source,
        )

        primary.update(length=0)
        no_length = wait_for_spotify_state(
            test,
            lambda value: value.get("trackLength") == 0,
            "track-length-unsupported",
        )
        report(
            "Spotify reports missing track length without invalid duration",
            no_length.get("trackLength") == 0
            and no_length.get("progress") == 0,
            str(no_length),
        )
        primary.update(length=240_000_000, canSeek=True)
        wait_for_spotify_state(
            test,
            lambda value: value.get("trackLength", 0) > 0
            and value.get("canSeek") is True,
            "track-length-restored",
        )

        primary.stop()
        disconnected = wait_for_spotify_state(
            test,
            lambda value: value.get("playerName") == "",
            "player-disconnected",
        )
        report(
            "Spotify clears state when the playing player disconnects",
            disconnected.get("hasTrack") is False
            and disconnected.get("isPlaying") is False
            and disconnected.get("position") == 0,
            str(disconnected),
        )

        primary = FakeMprisPlayer(
            config_dir, "org.mpris.MediaPlayer2.spotify"
        )
        players[-1] = primary
        reconnected = wait_for_spotify_state(
            test,
            lambda value: value.get("playerName") == primary.bus_name
            and value.get("hasTrack") is True,
            "player-reconnected",
        )
        report(
            "Spotify recovers when the MPRIS player reconnects",
            reconnected.get("playerName") == primary.bus_name
            and reconnected.get("trackTitle") == "Test Track",
            str(reconnected),
        )

        secondary = FakeMprisPlayer(
            config_dir, "org.mpris.MediaPlayer2.spotifyd"
        )
        players.append(secondary)
        selected = wait_for_spotify_state(
            test,
            lambda value: value.get("playerName")
            in {primary.bus_name, secondary.bus_name},
            "multiple-players",
        )
        report(
            "Spotify selects among multiple matching MPRIS players",
            selected.get("playerName")
            in {primary.bus_name, secondary.bus_name},
            str(selected),
        )
        selected_player = (
            primary if selected.get("playerName") == primary.bus_name else secondary
        )
        remaining_player = (
            secondary if selected_player is primary else primary
        )
        selected_player.stop()
        switched = wait_for_spotify_state(
            test,
            lambda value: value.get("playerName") == remaining_player.bus_name,
            "player-switched",
        )
        report(
            "Spotify switches to another matching player on disconnect",
            switched.get("playerName") == remaining_player.bus_name
            and switched.get("hasTrack") is True,
            str(switched),
        )
        remaining_player.stop()
        no_players = wait_for_spotify_state(
            test,
            lambda value: value.get("playerName") == "",
            "all-players-disconnected",
        )
        report(
            "Spotify clears state after all MPRIS players disconnect",
            no_players.get("hasTrack") is False
            and no_players.get("isPlaying") is False,
            str(no_players),
        )
    finally:
        for player in players:
            player.stop()


def run_wallpaper_tests(
    test: QuickshellTest,
    config_path: Path,
    images: dict[str, Path],
) -> None:
    source = (ROOT / "services" / "WallpaperAccent.qml").read_text(
        encoding="utf-8"
    )
    test.call("tests", "runWallpaperParserTests")
    report(
        "Wallpaper changes unload the prior image and cancel old retries",
        "unloadImage(previousWallpaperSource)" in source
        and "previousWallpaperSource = wallpaperSource" in source
        and "imageRetryTimer.stop()" in source,
    )
    report(
        "Wallpaper sampling only uses the current loaded source",
        "isImageLoaded(wallpaperSource)" in source
        and "context.drawImage(wallpaperSource" in source,
    )
    report(
        "Missing wallpaper recovery uses a source-scoped directory watcher",
        "import Qt.labs.folderlistmodel" in source
        and "nameFilters: [sampler.watchedFileName]" in source
        and "active: sampler.watchedWallpaperSource !== \"\"" in source
        and "watchedWallpaperSource = \"\"" in source
        and "observedSource = sampler.watchedWallpaperSource" in source
        and "wallpaperDirectoryReloadTimer.start()" in source
        and "if (isImageLoaded(wallpaperSource))" in source
        and "wallpaperFileWasMissing" in source,
    )

    state = wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(images["red"])
        and value.get("hasAccent") is True
        and color_has_dominant_channel(value, 0),
        "initial-red-wallpaper",
    )
    report(
        "Wallpaper image loads and samples a valid red accent",
        state.get("path") == str(images["red"])
        and state.get("hasAccent") is True
        and color_has_dominant_channel(state, 0),
        str(state),
    )

    write_plasma_image_config(config_path, images["blue"])
    state = wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(images["blue"])
        and value.get("hasAccent") is True
        and color_has_dominant_channel(value, 2),
        "blue-wallpaper",
    )
    report(
        "Wallpaper change loads and samples the replacement image",
        state.get("path") == str(images["blue"])
        and state.get("hasAccent") is True
        and color_has_dominant_channel(state, 2),
        str(state),
    )

    write_plasma_image_config(config_path, images["green"])
    wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(images["green"]),
        "rapid-switch-intermediate",
    )
    write_plasma_image_config(config_path, images["yellow"])
    rapid = wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(images["yellow"])
        and value.get("hasAccent") is True
        and value.get("color", [0, 0, 255])[0] > 150
        and value.get("color", [0, 0, 255])[1] > 150
        and value.get("color", [0, 0, 255])[2] < 60,
        "rapid-switch-final",
    )
    time.sleep(0.35)
    rapid_final = wallpaper_state(test, "rapid-switch-settled")
    report(
        "Rapid wallpaper changes settle on the newest sampled color",
        rapid.get("path") == str(images["yellow"])
        and rapid_final.get("path") == str(images["yellow"])
        and rapid_final.get("hasAccent") is True
        and rapid_final.get("color", [0, 0, 255])[0] > 150
        and rapid_final.get("color", [0, 0, 255])[1] > 150
        and rapid_final.get("color", [0, 0, 255])[2] < 60,
        str(rapid_final),
    )

    broken_path = config_path.parent / "broken-wallpaper.png"
    broken_path.write_bytes(b"not a PNG image")
    warning = "Pocket Dots: wallpaper image unavailable for Pocket Dots Test Screen"
    warning_count_before_broken = read_log(test.log_file).count(warning)
    write_plasma_image_config(config_path, broken_path)
    wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(broken_path),
        "broken-image-path",
    )
    deadline = time.monotonic() + 7
    while time.monotonic() < deadline:
        if read_log(test.log_file).count(warning) > warning_count_before_broken:
            break
        time.sleep(0.05)
    warning_seen = (
        read_log(test.log_file).count(warning) > warning_count_before_broken
    )
    failed_image = wallpaper_state(test, "broken-image-fallback")
    report(
        "Malformed image loading falls back after bounded retries",
        warning_seen
        and failed_image.get("hasAccent") is False
        and failed_image.get("fallbackMatches") is True,
        str(failed_image),
    )
    warnings_before = read_log(test.log_file).count(warning)
    time.sleep(0.8)
    warnings_after = read_log(test.log_file).count(warning)
    report(
        "Failed wallpaper image does not retry or warn indefinitely",
        warnings_before == warning_count_before_broken + 1
        and warnings_after == warnings_before,
        f"warnings={warnings_before}->{warnings_after}",
    )

    missing_path = config_path.parent / "late-wallpaper.png"
    warning_count_before_missing = read_log(test.log_file).count(warning)
    write_plasma_image_config(config_path, missing_path)
    wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(missing_path),
        "missing-image-path",
    )
    deadline = time.monotonic() + 7
    while time.monotonic() < deadline:
        if read_log(test.log_file).count(warning) > warning_count_before_missing:
            break
        time.sleep(0.05)
    missing_warning_seen = (
        read_log(test.log_file).count(warning) > warning_count_before_missing
    )
    missing_state = wallpaper_state(test, "missing-image-fallback")
    report(
        "Missing wallpaper file produces fallback after bounded retries",
        missing_warning_seen
        and missing_state.get("hasAccent") is False
        and missing_state.get("fallbackMatches") is True,
        str(missing_state),
    )

    write_solid_png(missing_path, (0, 255, 0))
    late_state = wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(missing_path)
        and value.get("hasAccent") is True
        and color_has_dominant_channel(value, 1),
        "missing-file-became-available",
        timeout=4,
    )
    report(
        "Wallpaper recovers when the same missing file becomes available",
        late_state.get("path") == str(missing_path)
        and late_state.get("hasAccent") is True
        and color_has_dominant_channel(late_state, 1),
        str(late_state),
    )

    obsolete_dir = config_path.parent / "obsolete-wallpaper-dir"
    obsolete_dir.mkdir()
    obsolete_path = obsolete_dir / "obsolete-wallpaper.png"
    warnings_before_obsolete = read_log(test.log_file).count(warning)
    write_plasma_image_config(config_path, obsolete_path)
    wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(obsolete_path),
        "obsolete-missing-path",
    )
    deadline = time.monotonic() + 7
    while time.monotonic() < deadline:
        if read_log(test.log_file).count(warning) > warnings_before_obsolete:
            break
        time.sleep(0.05)
    obsolete_failure = wallpaper_state(test, "obsolete-missing-fallback")
    report(
        "A second missing wallpaper also reaches fallback",
        read_log(test.log_file).count(warning) == warnings_before_obsolete + 1
        and obsolete_failure.get("hasAccent") is False
        and obsolete_failure.get("fallbackMatches") is True,
        str(obsolete_failure),
    )

    write_plasma_image_config(config_path, images["blue"])
    current_wallpaper = wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == str(images["blue"])
        and value.get("hasAccent") is True
        and color_has_dominant_channel(value, 2),
        "current-wallpaper-after-obsolete",
    )
    report(
        "Existing wallpaper resumes after a missing wallpaper",
        current_wallpaper.get("path") == str(images["blue"])
        and current_wallpaper.get("hasAccent") is True
        and color_has_dominant_channel(current_wallpaper, 2),
        str(current_wallpaper),
    )
    wallpaper_sample_marker = (
        "Pocket Dots: wallpaper accent updated for "
        "Pocket Dots Test Screen"
    )
    blue_samples_before = read_log(test.log_file).count(wallpaper_sample_marker)
    write_solid_png(obsolete_path, (255, 0, 0))
    time.sleep(0.5)
    after_obsolete_file = wallpaper_state(
        test, "obsolete-file-created-after-switch"
    )
    blue_samples_after = read_log(test.log_file).count(wallpaper_sample_marker)
    report(
        "Changing wallpaper path cancels obsolete recovery work",
        current_wallpaper.get("path") == str(images["blue"])
        and after_obsolete_file.get("path") == str(images["blue"])
        and after_obsolete_file.get("hasAccent") is True
        and color_has_dominant_channel(after_obsolete_file, 2)
        and blue_samples_after == blue_samples_before
        and read_log(test.log_file).count(warning)
        == warnings_before_obsolete + 1,
        f"{after_obsolete_file}; wallpaper samples="
        f"{blue_samples_before}->{blue_samples_after}",
    )

    unsupported_config = (
        "[Containments][9]\n"
        "wallpaperplugin=org.kde.color\n"
        "[Containments][9][Wallpaper][org.kde.image][General]\n"
        f"Image={images['red']}\n"
    )
    temporary_config = config_path.with_suffix(".tmp")
    temporary_config.write_text(unsupported_config, encoding="utf-8")
    temporary_config.replace(config_path)
    empty_source = wait_for_wallpaper_state(
        test,
        lambda value: value.get("path") == ""
        and value.get("hasAccent") is False
        and value.get("fallbackMatches") is True,
        "no-wallpaper-source",
    )
    report(
        "Removing the wallpaper source unloads recovery resources",
        empty_source.get("path") == ""
        and empty_source.get("hasAccent") is False
        and empty_source.get("fallbackMatches") is True
        and "active: sampler.watchedWallpaperSource !== \"\"" in source,
        str(empty_source),
    )
    report(
        "Wallpaper test harness remains alive after image failures",
        test.process.poll() is None,
    )


def main() -> int:
    if not shutil.which("qs"):
        print("FAIL: Quickshell CLI 'qs' is required", file=sys.stderr)
        return 1
    if not shutil.which("gdbus"):
        print("FAIL: gdbus is required for isolated MPRIS tests", file=sys.stderr)
        return 1
    if not shutil.which("dbus-run-session"):
        print(
            "FAIL: dbus-run-session is required to isolate fake MPRIS players",
            file=sys.stderr,
        )
        return 1
    for required_tool in ("cp", "mkdir"):
        if not shutil.which(required_tool):
            print(
                f"FAIL: {required_tool} is required for isolated settings tests",
                file=sys.stderr,
            )
            return 1

    run_quickshell_test_lifecycle_tests()

    source_settings = ROOT / "config" / "settings.json"
    live_settings_hash = settings_digest(source_settings)
    xdg_config_home = os.environ.get("XDG_CONFIG_HOME", "")
    if not xdg_config_home.startswith("/"):
        xdg_config_home = str(Path.home() / ".config")
    live_target_settings = Path(xdg_config_home) / "pocket-dots" / "settings.json"
    live_target_contents = (
        live_target_settings.read_bytes()
        if live_target_settings.is_file()
        else None
    )
    with tempfile.TemporaryDirectory(prefix="pocket-dots-test-") as temp_name:
        config_dir = Path(temp_name)
        (config_dir / "components").mkdir()
        (config_dir / "services").mkdir()
        (config_dir / "config").mkdir()
        fake_bin = config_dir / "bin"
        fake_bin.mkdir()
        shutil.copy2(
            ROOT / "components" / "SettingsWindow.qml",
            config_dir / "components",
        )
        shutil.copy2(
            ROOT / "components" / "MarqueeText.qml",
            config_dir / "components",
        )
        shutil.copy2(ROOT / "services" / "SystemMonitor.qml", config_dir / "services")
        shutil.copy2(ROOT / "services" / "PanelWatcher.qml", config_dir / "services")
        shutil.copy2(ROOT / "services" / "Cava.qml", config_dir / "services")
        shutil.copy2(ROOT / "services" / "Spotify.qml", config_dir / "services")
        shutil.copy2(ROOT / "services" / "WallpaperAccent.qml", config_dir / "services")
        shutil.copy2(ROOT / "config" / "Settings.qml", config_dir / "config")
        (config_dir / "utils").mkdir()
        shutil.copy2(ROOT / "utils" / "TextUtils.js", config_dir / "utils")
        shutil.copy2(ROOT / "cava-pocketdots.conf", config_dir)
        shutil.copy2(HARNESS, config_dir / "shell.qml")

        wallpaper_images = {
            "red": config_dir / "wallpaper-red.png",
            "blue": config_dir / "wallpaper-blue.png",
            "green": config_dir / "wallpaper-green.png",
            "yellow": config_dir / "wallpaper-yellow.png",
        }
        write_solid_png(wallpaper_images["red"], (255, 0, 0))
        write_solid_png(wallpaper_images["blue"], (0, 0, 255))
        write_solid_png(wallpaper_images["green"], (0, 255, 0))
        write_solid_png(wallpaper_images["yellow"], (255, 255, 0))
        plasma_config_path = (
            config_dir / "plasma-org.kde.plasma.desktop-appletsrc"
        )
        write_plasma_image_config(plasma_config_path, wallpaper_images["red"])

        fake_cava_path = fake_bin / "cava"
        fake_cava_path.write_text(FAKE_CAVA_SCRIPT, encoding="utf-8")
        fake_cava_path.chmod(0o755)
        scenario_path = config_dir / "fake-cava-scenario"
        control_path = config_dir / "fake-cava-control"
        events_path = config_dir / "fake-cava-events.jsonl"
        process_env = os.environ.copy()
        process_env["PATH"] = str(fake_bin)
        process_env["XDG_CONFIG_HOME"] = str(config_dir)
        process_env["HOME"] = str(config_dir / "home")
        Path(process_env["HOME"]).mkdir()
        for required_tool in ("cp", "mkdir"):
            (fake_bin / required_tool).symlink_to(shutil.which(required_tool))
        process_env["POCKET_DOTS_FAKE_CAVA_SCENARIO"] = str(scenario_path)
        process_env["POCKET_DOTS_FAKE_CAVA_CONTROL"] = str(control_path)
        process_env["POCKET_DOTS_FAKE_CAVA_EVENTS"] = str(events_path)

        settings_path = config_dir / "pocket-dots" / "settings.json"
        legacy_settings_path = config_dir / "config" / "settings.json"
        test = QuickshellTest(config_dir, process_env)
        try:
            startup_log = test.wait_for_log("TEST_SHELL_DIR ")
            match = re.search(r"TEST_SHELL_DIR (.+)", startup_log)
            shell_dir = Path(match.group(1).strip()) if match else None
            require(
                "Settings use isolated temporary shell directory",
                shell_dir == config_dir,
                str(shell_dir),
            )
            require(
                "Isolated target settings file starts absent",
                not settings_path.exists()
                and not legacy_settings_path.exists(),
            )
            initial_settings = wait_for_settings_state(
                test,
                "fresh-settings",
                lambda state: state.get("migrationPhase") == "ready"
                and state.get("persistenceReady") is True,
            )
            report(
                "Fresh settings use current defaults without an initial write",
                initial_settings["pillColor"] == "#101010"
                and initial_settings["topMargin"] == 8
                and initial_settings["persistenceState"] == "writable"
                and not initial_settings["persistenceUiVisible"]
                and not settings_path.exists(),
            )
            require(
                "Settings resolve to isolated XDG_CONFIG_HOME",
                Path(initial_settings["destinationPath"])
                == settings_path.resolve(),
                initial_settings["destinationPath"],
            )

            test.call("tests", "runSettingsPersistenceUiTests")
            test.call("tests", "runExternalTextTests")
            ui_state = wait_for_settings_state(
                test,
                "persistence-ui-restored",
                lambda state: state.get("migrationPhase") == "ready"
                and state.get("persistenceReady") is True
                and state.get("persistenceState") == "writable",
            )
            report(
                "Persistence UI returns to writable state after transitions",
                not ui_state["persistenceUiVisible"]
                and ui_state["persistenceMessage"] == "",
            )

            ipc_result = subprocess.run(
                [
                    shutil.which("qs") or "qs",
                    "--path",
                    str(config_dir),
                    "ipc",
                    "show",
                ],
                capture_output=True,
                text=True,
                check=True,
            ).stdout
            report(
                "PanelWatcher IPC contract",
                re.search(
                    r"target island[\s\S]*function setNotification"
                    r"\(appName: string, summary: string\)",
                    ipc_result,
                )
                is not None,
            )
            system_monitor_source = (
                ROOT / "services" / "SystemMonitor.qml"
            ).read_text(encoding="utf-8")
            shell_source = (ROOT / "shell.qml").read_text(
                encoding="utf-8"
            )
            island_source = (ROOT / "components" / "Island.qml").read_text(
                encoding="utf-8"
            )
            report(
                "SystemMonitor remains one shared instance and one timer",
                len(re.findall(r"(?m)^\s*SystemMonitor\s*\{", shell_source))
                == 1
                and shell_source.index("SystemMonitor {")
                < shell_source.index("Variants {")
                and system_monitor_source.count("Timer {") == 1
                and system_monitor_source.count("cpuFile.reload()") == 1
                and system_monitor_source.count("memoryFile.reload()") == 1,
            )
            report(
                "SystemMonitor demand follows visible no-track expanded UI",
                all(
                    condition in island_source
                    for condition in (
                        "island.visible",
                        "!island.islandHidden",
                        "island.expanded",
                        "!island.powerMode",
                        "island.settings.spotifyEnabled && island.spotifyService.hasTrack",
                    )
                )
                and "running: monitor.metricsNeeded" in system_monitor_source
                and "triggeredOnStart: true" in system_monitor_source
                and "Component.onCompleted" in island_source
                and "Component.onDestruction" in island_source
                and island_source.count("systemInfoVisibilityChanged") >= 3,
            )

            run_wallpaper_tests(
                test, plasma_config_path, wallpaper_images
            )
            run_spotify_tests(test, config_dir)

            test.call("tests", "runSystemTests")
            test.call("tests", "runSettingsDefaultTests")
            for name in (
                "useWallpaperAccent",
                "followPanel",
                "animationsEnabled",
                "spotifyEnabled",
                "visualizerEnabled",
                "batteryEnabled",
                "workspaceEnabled",
                "notificationsEnabled",
                "powerMenuEnabled",
            ):
                test.call("tests", "setTestBoolean", name, "false")
                wait_for_stable_file(settings_path)
                wait_for_settings_saved(test, f"save-{name}")
            test.call("tests", "setTestColor", "pillColor", "#654321")
            wait_for_stable_file(settings_path)
            wait_for_settings_saved(test, "save-pillColor")
            test.call("tests", "setTestColor", "accentColor", "#123456")
            wait_for_stable_file(settings_path)
            wait_for_settings_saved(test, "save-accentColor")
            for margin in ("0", "200", "37"):
                test.call("tests", "setTestTopMargin", margin)
                wait_for_stable_file(settings_path)
                wait_for_settings_saved(test, f"save-topMargin-{margin}")
            test.call("tests", "runSettingsInvalidTests")

            run_cava_tests(
                test,
                scenario_path,
                control_path,
                events_path,
                fake_cava_path,
            )

            test.call(
                "tests", "setSystemInfoDemand", "screen-a", "true"
            )
            initial_sample = wait_for_initial_system_sample(
                test, "system-info-immediate"
            )
            report(
                "SystemMonitor samples immediately when demand starts",
                initial_sample.get("metricsNeeded") is True
                and initial_sample.get("samplerRunning") is True
                and initial_sample.get("hasBaseline") is True
                and initial_sample.get("memory", -1) >= 0
                and initial_sample.get("cpu") == -1,
                str(initial_sample),
            )
            time.sleep(1.2)
            check_sample(
                test, "system-info-first-interval", needed=True, valid=True
            )

            test.call(
                "tests", "setSystemInfoDemand", "screen-b", "true"
            )
            test.call(
                "tests", "setSystemInfoDemand", "screen-a", "false"
            )
            state = check_sample(
                test, "one-screen-remains-demanding", needed=True, valid=True
            )
            report(
                "One screen stopping demand does not stop another",
                state["screenDemands"] == {"screen-b": True},
            )

            test.call(
                "tests", "setSystemInfoDemand", "screen-b", "false"
            )
            state = check_sample(
                test, "all-screens-stop-demand", needed=False, valid=False
            )
            report(
                "Removing the last screen demand stops sampling",
                state["screenDemands"] == {},
            )
            time.sleep(1.2)
            state = check_sample(
                test, "sampling-remains-paused", needed=False, valid=False
            )
            report(
                "SystemMonitor does not sample after demand stops",
                state["screenDemands"] == {},
            )

            test.call(
                "tests", "setSystemInfoDemand", "screen-c", "true"
            )
            resumed_sample = wait_for_initial_system_sample(
                test, "system-info-resumed"
            )
            report(
                "SystemMonitor resumes with a fresh CPU baseline",
                resumed_sample.get("metricsNeeded") is True
                and resumed_sample.get("samplerRunning") is True
                and resumed_sample.get("hasBaseline") is True
                and resumed_sample.get("memory", -1) >= 0
                and resumed_sample.get("cpu") == -1,
                str(resumed_sample),
            )
            time.sleep(1.2)
            check_sample(
                test, "system-info-resumed-interval", needed=True, valid=True
            )
            test.call(
                "tests", "setSystemInfoDemand", "screen-c", "false"
            )
            check_sample(
                test, "screen-removal-clears-demand", needed=False, valid=False
            )

            test.call("tests", "setNotificationsEnabled", "false")
            test.call("island", "setHidden", "true")
            test.call("tests", "setCoverage", "true", "true")
            test.call(
                "island",
                "setNotification",
                "  Mail \t App\n ",
                "  hello \t there\n world  ",
            )
            state = check_panel_state(test, "normalized-disabled")
            report(
                "PanelWatcher trims and collapses whitespace",
                state["appName"] == "Mail App"
                and state["summary"] == "hello there world",
            )
            report(
                "Disabled notifications still receive IPC",
                state["notificationVisible"] is True
                and state["notificationsEnabled"] is False
                and state["presentationVisible"] is False,
            )

            test.call("island", "setNotification", " \t\n ", "  ")
            state = check_panel_state(test, "fallbacks")
            report(
                "PanelWatcher applies empty-field fallbacks",
                state["appName"] == "Notification"
                and state["summary"] == "New notification",
            )

            test.call(
                "island",
                "setNotification",
                "A" * 50,
                "B" * 200,
            )
            state = check_panel_state(test, "length-limits")
            report(
                "PanelWatcher enforces 40/160 character limits",
                len(state["appName"]) == 40
                and len(state["summary"]) == 160,
            )

            markup_app = "Mail <b>Team</b>"
            markup_summary = (
                "New <img src='http://127.0.0.1:9/no-image'>\nmessage"
            )
            test.call(
                "island",
                "setNotification",
                markup_app,
                markup_summary,
            )
            state = check_panel_state(test, "literal-notification")
            report(
                "PanelWatcher preserves markup-like notification text",
                state["appName"] == markup_app
                and state["summary"] == markup_summary.replace("\n", " "),
            )

            app_name = "A" * 39 + "e\u0301" + "tail"
            summary = (
                "B" * 159 + "👨‍👩‍👧‍👦" + "tail"
            )
            test.call("island", "setNotification", app_name, summary)
            state = check_panel_state(test, "unicode-notification-limits")
            report(
                "Notification limits preserve combining and joined emoji",
                state["appName"] == "A" * 39 + "e\u0301"
                and state["summary"] == "B" * 159 + "👨‍👩‍👧‍👦",
            )

            test.call(
                "island", "setWorkspace", "external-text-screen", "Initial"
            )
            workspace_name = "W" * 39 + "e\u0301" + "tail"
            test.call(
                "island",
                "setWorkspace",
                "external-text-screen",
                workspace_name,
            )
            state = check_panel_state(test, "unicode-workspace-limit")
            report(
                "Workspace names truncate without splitting combining marks",
                state["workspaceName"] == "W" * 39 + "e\u0301",
            )
            workspace_name = "W" * 39 + "👨‍👩‍👧‍👦" + "tail"
            test.call(
                "island",
                "setWorkspace",
                "external-text-screen",
                workspace_name,
            )
            state = check_panel_state(test, "joined-emoji-workspace-limit")
            report(
                "Workspace names truncate without splitting joined emoji",
                state["workspaceName"] == "W" * 39 + "👨‍👩‍👧‍👦",
            )

            test.call("island", "setHidden", "false")
            test.call("tests", "setCoverage", "false", "false")
            test.call("island", "setNotification", "First", "old")
            time.sleep(2.2)
            test.call("island", "setNotification", "Second", "new")
            state = check_panel_state(test, "latest-replaced")
            report(
                "PanelWatcher latest notification replaces previous",
                state["appName"] == "Second"
                and state["summary"] == "new"
                and state["notificationVisible"] is True,
            )
            time.sleep(1.2)
            state = check_panel_state(test, "timer-restarted")
            report(
                "PanelWatcher timer restarts for latest notification",
                state["notificationVisible"] is True
                and state["appName"] == "Second",
            )
            time.sleep(2.0)
            state = check_panel_state(test, "timer-expired")
            report(
                "PanelWatcher notification expires after three seconds",
                state["notificationVisible"] is False,
            )

            test.call("island", "setHidden", "true")
            test.call("tests", "setCoverage", "true", "true")
            test.call("island", "setNotification", "Covered", "expires")
            time.sleep(3.2)
            state = check_panel_state(test, "hidden-covered-expired")
            report(
                "PanelWatcher expiry runs while hidden and covered",
                state["notificationVisible"] is False
                and state["islandHidden"] is True
                and state["expanded"] is True
                and state["powerMenu"] is True,
            )
        finally:
            first_log = test.close()

        check_qml_results(first_log)
        raw_settings = wait_for_stable_file(settings_path)
        persisted = json.loads(raw_settings)
        report(
            "Settings persist all existing keys in temporary config",
            set(persisted) == SETTINGS_KEYS,
            ", ".join(sorted(persisted)),
        )
        report(
            "Settings persistence contains expected values",
            persisted.get("pillColor") == "#654321"
            and persisted.get("accentColor") == "#123456"
            and persisted.get("topMargin") == 37
            and all(
                persisted.get(key) is False
                for key in SETTINGS_KEYS
                if key
                in {
                    "useWallpaperAccent",
                    "followPanel",
                    "animationsEnabled",
                    "spotifyEnabled",
                    "visualizerEnabled",
                    "batteryEnabled",
                    "workspaceEnabled",
                    "notificationsEnabled",
                    "powerMenuEnabled",
                }
            ),
            str(persisted),
        )

        test = QuickshellTest(config_dir, process_env)
        try:
            test.call("tests", "reportSettingsState", "reloaded")
            state = latest_json(
                read_log(test.log_file), "TEST_SETTINGS_STATE", "reloaded"
            )
            report(
                "Settings reload persisted values",
                state["pillColor"] == "#654321"
                and state["accentColorMatches"] is True
                and state["topMargin"] == 37
                and all(
                    state[key] is False
                    for key in (
                        "useWallpaperAccent",
                        "followPanel",
                        "animationsEnabled",
                        "spotifyEnabled",
                        "visualizerEnabled",
                        "batteryEnabled",
                        "workspaceEnabled",
                        "notificationsEnabled",
                        "powerMenuEnabled",
                    )
                ),
                str(state),
            )

            before_stat = settings_path.stat()
            before_contents = settings_path.read_bytes()
            test.call("tests", "noOpSettings")
            wait_for_settings_saved(test, "settings-no-op")
            time.sleep(0.5)
            after_stat = settings_path.stat()
            after_contents = settings_path.read_bytes()
            report(
                "Unchanged setting setters do not write",
                before_stat.st_mtime_ns == after_stat.st_mtime_ns
                and before_contents == after_contents,
                f"mtime {before_stat.st_mtime_ns}->{after_stat.st_mtime_ns}",
            )
        finally:
            second_log = test.close()

        check_qml_results(second_log)
        if re.search(r"(?:QML Error|ReferenceError|TypeError)", first_log + second_log):
            report("No new QML runtime errors", False)
        else:
            report("No new QML runtime errors", True)

        run_settings_migration_tests(
            config_dir,
            process_env,
            legacy_settings_path,
        )

    report(
        "Live user settings unchanged",
        settings_digest(source_settings) == live_settings_hash,
    )
    live_target_after = (
        live_target_settings.read_bytes()
        if live_target_settings.is_file()
        else None
    )
    report(
        "Real user settings target unchanged",
        live_target_after == live_target_contents,
    )
    if FAILURES:
        print(
            "Failed checks: " + ", ".join(dict.fromkeys(FAILURES)),
            file=sys.stderr,
        )
        return 1
    print("All isolated service tests completed.")
    return 0


if __name__ == "__main__":
    if os.environ.get("POCKET_DOTS_TEST_ISOLATED_DBUS") != "1":
        dbus_run_session = shutil.which("dbus-run-session")
        if not dbus_run_session:
            print(
                "FAIL: dbus-run-session is required for isolated Spotify tests",
                file=sys.stderr,
            )
            raise SystemExit(1)
        isolated_env = os.environ.copy()
        isolated_env["POCKET_DOTS_TEST_ISOLATED_DBUS"] = "1"
        result = subprocess.run(
            [
                dbus_run_session,
                "--",
                sys.executable,
                str(Path(__file__).resolve()),
            ],
            env=isolated_env,
        )
        raise SystemExit(result.returncode)

    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
