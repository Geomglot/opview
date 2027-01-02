"""Drives in the user's own folders: finding them, signing in through the system, and copying from them."""
import os
import sys
import time
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from oprivview_replay import archive, jobs, server
from oprivview_replay.archive import ArchiveSource, Folder
from oprivview_replay.settings import Settings
from oprivview_replay.sources import SourceError, incomplete_marker

R1, R2 = "0000005a--f16da7af40", "0000005b--aaaaaaaaaa"
LOGS, VIDEO = ("rlog.zst", "qlog.zst", "qcamera.ts"), ("fcamera.hevc", "ecamera.hevc")
WRITTEN = 1_793_000_000


def segment(folder, route, seg, names, size=10):
  d = folder / f"{route}--{seg}"
  d.mkdir(parents=True, exist_ok=True)
  for n in names:
    (d / n).write_bytes(b"x" * size)
    os.utime(d / n, (WRITTEN + seg * 60, WRITTEN + seg * 60))


@pytest.fixture
def nas(tmp_path):
  """as on a NAS: logs in one share and full video in another, each under the device's folder"""
  logs, video = tmp_path / "logs", tmp_path / "video"
  for seg in (0, 1):
    segment(logs / "4440a486580ed7c6/realdata", R1, seg, LOGS)
    segment(video / "4440a486580ed7c6/realdata", R1, seg, VIDEO)
  segment(logs / "4440a486580ed7c6/realdata", R2, 3, LOGS)
  segment(logs / "downloads", "00000001--bbbbbbbbbb", 0, LOGS)  # not the comma's layout, and not searched
  return logs, video


def source(*folders):
  return ArchiveSource([Folder(str(f)) for f in folders])


def test_drives_are_found_at_each_depth_and_two_folders_make_one_archive(nas):
  logs, video = nas
  for depth in (logs, logs / "4440a486580ed7c6", logs / "4440a486580ed7c6/realdata"):
    assert source(depth).routes() == {R1: [0, 1], R2: [3]}
  listing = source(logs, video).listing()
  assert listing[R1] == {"segments": [0, 1], "start_ms": (WRITTEN - 60) * 1000, "detail": "full"}
  assert listing[R2] == {"segments": [3], "start_ms": (WRITTEN - 60) * 1000, "detail": "logs"}
  assert source(logs).listing()[R1]["detail"] == "logs"
  assert source(video).listing() == {}, "video with no log cannot play"


@pytest.mark.parametrize("system, path, there, said", [
  ("darwin", "/Volumes/nas/drives", False, True), ("darwin", "/Users/me/drives", False, False),
  ("linux", "/mnt/nas/drives", False, True), ("linux", "/home/me/drives", False, False),
  ("win32", "C:/drives", True, False), ("win32", "Z:/drives", False, True)])
def test_signing_in_to_a_nas_is_only_suggested_where_one_could_be(monkeypatch, system, path, there, said):
  monkeypatch.setattr(archive.sys, "platform", system)
  monkeypatch.setattr(archive.os.path, "splitdrive", lambda p: (p[:2], p[2:]))
  monkeypatch.setattr(archive.os.path, "exists", lambda p: there)
  result = archive.may_be_a_share(Folder(path, None, None)), archive.may_be_a_share(Folder(path, "smb://nas/share", ""))
  monkeypatch.undo()
  assert result == (said, True)


def test_empty_folders_at_the_start_of_a_drive_are_left_out(nas):
  logs, _ = nas
  (logs / "4440a486580ed7c6/realdata" / f"{R2}--2").mkdir()
  a = source(logs)
  assert a.listing()[R2]["segments"] == a.routes()[R2] == [3]
  segment(logs / "4440a486580ed7c6/realdata", R2, 4, LOGS)
  assert a.routes()[R2] == [3, 4], "a drive still being copied grows"


def test_files_are_copied_once_and_the_archive_is_not_changed(nas, tmp_path):
  a, cache, seen = source(*nas), tmp_path / "cache", []
  before = sorted((str(p), p.stat().st_mtime_ns) for n in nas for p in n.rglob("*"))
  assert a.missing(R1, [0, 1], ("rlog.zst", "fcamera.hevc")) == []
  assert a.missing(R2, [3], ("rlog.zst", "fcamera.hevc")) == ["fcamera.hevc"]
  a.fetch(R1, [0, 1], ("rlog.zst", "fcamera.hevc"), cache, lambda done, total: seen.append((done, total)))
  assert sorted(p.name for p in (cache / R1 / "1").iterdir()) == ["fcamera.hevc", "rlog.zst"]
  assert seen[0] == (0, 40) and seen[-1] == (40, 40)
  seen.clear()
  a.fetch(R1, [0, 1], ("rlog.zst", "fcamera.hevc"), cache, lambda done, total: seen.append((done, total)))
  assert seen[-1] == (0, 0), "nothing is copied twice"
  (cache / R1 / "0" / "rlog.zst").write_bytes(b"xx")  # short: fetched while the archive was still being filled
  incomplete_marker(cache / R1 / "1" / "rlog.zst").touch()
  a.fetch(R1, [0, 1], ("rlog.zst",), cache)
  assert (cache / R1 / "0" / "rlog.zst").stat().st_size == 10
  assert not incomplete_marker(cache / R1 / "1" / "rlog.zst").exists()
  assert sorted((str(p), p.stat().st_mtime_ns) for n in nas for p in n.rglob("*")) == before


def test_cancel_keeps_whole_files_only(nas, tmp_path, monkeypatch):
  ticks = iter(range(0, 1000, 2))
  monkeypatch.setattr(archive.time, "monotonic", lambda: next(ticks))

  def progress(done, total):
    if done >= 20:
      raise KeyError("cancelled")

  with pytest.raises(KeyError):
    source(*nas).fetch(R1, [0, 1], ("rlog.zst",), tmp_path / "cache", progress)
  assert [p.relative_to(tmp_path / "cache").as_posix() for p in (tmp_path / "cache").rglob("*") if p.is_file()] == [f"{R1}/0/rlog.zst"]


def test_a_folder_that_is_gone_is_said_and_the_other_still_works(nas, tmp_path):
  a = source(nas[0], tmp_path / "gone")
  assert set(a.listing()) == {R1, R2}
  assert len(a.problems) == 1 and "gone" in a.problems[0]
  with pytest.raises(SourceError):
    source(tmp_path / "gone").routes()


def test_a_share_that_does_not_answer_is_left_behind(monkeypatch, tmp_path):
  monkeypatch.setattr(archive, "ANSWER_S", 0.2)
  monkeypatch.setattr(archive, "find_segments", lambda root: time.sleep(3))
  start = time.monotonic()
  with pytest.raises(SourceError, match="did not answer"):
    source(tmp_path).look_in(Folder(str(tmp_path)))
  assert time.monotonic() - start < 2


class Fake:
  def __init__(self, name, routes, files=()):
    self.name, self._routes, self.files = name, routes, files

  def available(self):
    return True

  def routes(self):
    if self._routes is None:
      raise SourceError("away")
    return self._routes

  def missing(self, route, segments, names):
    return [n for n in names if n not in self.files]


def test_the_comma_wins_then_the_archive_then_connect():
  a, c = Fake("archive", {"r": [0, 1], "s": [0]}), Fake("connect", {"r": [0, 1], "s": [0], "t": [0]})
  listed = jobs.Sources(Fake("device", {"r": [0, 1]}), c, a).listed()
  assert [listed[r][0].name for r in "rst"] == ["device", "archive", "connect"]
  away = jobs.Sources(Fake("device", None), None, a).listed()
  assert away["r"][0] is a


def test_a_drive_the_comma_has_partly_deleted_comes_from_the_archive_but_the_comma_still_gives_its_full_files():
  full = ("rlog.zst", "fcamera.hevc", "qlog.zst", "qcamera.ts")
  device, a = Fake("device", {"r": [2, 3]}, full), Fake("archive", {"r": [0, 1, 2, 3]}, full[:1] + full[2:])
  s = jobs.Sources(device, None, a)
  assert s.listed()["r"] == (a, [0, 1, 2, 3])
  r = SimpleNamespace(route="r", source=a)
  assert jobs.choose_files(r, s, [2, 3], "full") == (device, "full")
  assert jobs.choose_files(r, s, [0, 1], "auto") == (a, "logs")
  with pytest.raises(SourceError, match="archive lacks"):
    jobs.choose_files(r, s, [1, 2], "full")


# ---- the three systems: these imitate each, so they run everywhere ----

@pytest.mark.skipif(sys.platform == "win32", reason="Windows turns the slashes of a Mac path round")
def test_mac_share_address_comes_from_the_mounts_and_it_is_found_where_it_went(monkeypatch):
  monkeypatch.setattr(sys, "platform", "darwin")
  first = "//me@nas/comma-archive on /Volumes/comma-archive (smbfs, nodev, nosuid, mounted by me)\n/dev/disk1 on / (apfs, local)\n"
  monkeypatch.setattr(archive.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout=first))
  f = Folder.chosen("/Volumes/comma-archive/sub")
  assert (f.address, f.inside) == ("smb://me@nas/comma-archive", "sub")
  assert Folder.chosen("/Volumes/comma-archive-2").address is None
  again = first.replace("on /Volumes/comma-archive ", "on /Volumes/comma-archive-1 ")
  monkeypatch.setattr(archive.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout=again))
  assert archive._where_now(f) == ["/Volumes/comma-archive/sub", "/Volumes/comma-archive-1/sub"]


def test_linux_share_address_comes_from_the_file_managers_folder(monkeypatch):
  monkeypatch.setattr(sys, "platform", "linux")
  assert archive._gvfs_share("/run/user/1000/gvfs/smb-share:server=nas.local,share=comma%20video,user=me/a/b") == \
      ("smb://me@nas.local/comma%20video", "a/b")
  assert archive._gvfs_share("/mnt/nas/drives") == (None, "")


def test_windows_keeps_the_share_behind_a_drive_letter(monkeypatch):
  monkeypatch.setattr(sys, "platform", "win32")
  monkeypatch.setattr(archive, "_drive_share", lambda drive: r"\\nas\drives" if drive == "Z:" else None)
  assert archive._windows_share("Z:\\comma\\realdata") == (r"\\nas\drives", r"comma\realdata")
  assert archive._windows_share("C:\\drives") == (None, "")
  assert archive._windows_share(r"\\nas\drives\comma") == (None, "")
  assert archive._where_now(Folder("Z:\\comma", r"\\nas\drives", "comma")) == ["Z:\\comma", r"\\nas\drives\comma"]
  assert archive._where_now(Folder("Z:\\", r"\\nas\drives", "")) == ["Z:\\", r"\\nas\drives"]


@pytest.mark.parametrize("platform,program", [("darwin", "osascript"), ("linux", "gio")])
def test_a_share_is_connected_by_the_system_once_its_server_answers(monkeypatch, tmp_path, platform, program):
  monkeypatch.setattr(sys, "platform", platform)
  ran, root = [], tmp_path / "share"

  def run(command, **kw):
    ran.append(command)
    if command[0] == program:
      segment(root, R1, 0, LOGS)
    return SimpleNamespace(returncode=0, stdout="")

  monkeypatch.setattr(archive.subprocess, "run", run)
  monkeypatch.setattr(archive, "_server_answers", lambda address: False)
  f = Folder(str(root), "smb://me@nas/share")
  with pytest.raises(SourceError):
    ArchiveSource([f]).look_in(f)
  assert not [c for c in ran if c[0] == program], "away from home nothing is tried"
  monkeypatch.setattr(archive, "_server_answers", lambda address: True)
  assert ArchiveSource([f]).look_in(f).keys() == {R1}
  assert [c for c in ran if c[0] == program][0][-1] == "smb://me@nas/share"


def test_a_share_that_refuses_is_not_asked_again_until_the_user_does(monkeypatch, tmp_path):
  tried = []
  monkeypatch.setattr(archive, "_server_answers", lambda address: True)
  monkeypatch.setattr(archive, "connect", lambda address: tried.append(address))
  f = Folder(str(tmp_path / "share"), "smb://nas/share")
  a = ArchiveSource([f])
  for again in (False, False, True):
    with pytest.raises(SourceError):
      a.look_in(f, again)
  assert len(tried) == 2


def test_settings_add_list_and_remove_a_folder(nas, tmp_path):
  saved = Settings(tmp_path / "settings.json")
  c = TestClient(server.make_app(host="nothing.invalid", connect=None, cache=tmp_path / "cache", settings=saved))
  (tmp_path / "empty").mkdir()
  assert "No drives" in c.post("/settings/archives/add", json={"path": str(tmp_path / "empty")}).json()["detail"]
  assert c.post("/settings/archives/add", json={"path": "smb://nas/share"}).status_code == 422
  assert c.post("/settings/archives/add", json={"path": str(tmp_path / "gone")}).status_code == 422
  for folder in (*nas, nas[0]):
    assert c.post("/settings/archives/add", json={"path": str(folder)}).status_code == 200
  assert c.get("/settings").json()["archives"] == [str(n) for n in nas]
  assert [a["drives"] for a in c.post("/settings/archives/check", json={}).json()] == [2, 1]
  rows = {r["route"]: r for r in c.get("/routes").json()["routes"]}
  assert rows[R1]["on_archive"] and rows[R1]["detail"] == "full" and not rows[R1]["on_device"]
  assert rows[R2]["detail"] == "logs" and rows[R2]["local_start"]
  again = server.make_app(host="nothing.invalid", connect=None, cache=tmp_path / "cache", settings=Settings(tmp_path / "settings.json"))
  assert TestClient(again).get("/settings").json()["archives"] == [str(n) for n in nas], "kept for the next start"
  c.post("/settings/archives/remove", json={"path": str(nas[1])})
  assert c.get("/settings").json()["archives"] == [str(nas[0])] and nas[1].exists()


@pytest.mark.skipif(sys.platform == "win32", reason="Windows finds these names by itself")
@pytest.mark.parametrize("system, said, found", [
  ("darwin", "Got response from 192.0.2.7\nIP address of oldnas: 192.0.2.7\n", True),
  ("linux", "192.0.2.7 oldnas<00>\n", True),
  ("darwin", "", False), ("linux", "name_query failed to find name oldnas\n", False)])
def test_a_nas_known_only_by_its_windows_name_is_found(monkeypatch, system, said, found):
  tried = []

  def dial(where, timeout):
    tried.append(where)
    if where[0] == "oldnas":
      raise archive.socket.gaierror(8, "not known")
    return SimpleNamespace(close=lambda: None)
  monkeypatch.setattr(archive.sys, "platform", system)
  monkeypatch.setattr(archive.socket, "create_connection", dial)
  monkeypatch.setattr(archive.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout=said))
  answers = archive._server_answers("smb://me@oldnas/share")
  monkeypatch.undo()
  assert answers is found
  assert tried == [("oldnas", 445)] + ([("192.0.2.7", 445)] if found else [])
