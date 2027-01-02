"""Choosing between the comma and the archive when both have the files: the quicker one right now."""
import time
from types import SimpleNamespace

import pytest

from oprivview_replay import fastest, jobs, ssh_source
from oprivview_replay.archive import ArchiveSource, Folder
from oprivview_replay.fastest import SAMPLE, SMALL, Fastest, compare
from oprivview_replay.sources import SourceError

MB = 1_000_000
BIG = {(0, "fcamera.hevc"): SMALL, (0, "rlog.zst"): MB}


@pytest.fixture(autouse=True)
def shorter_grace(monkeypatch):
  monkeypatch.setattr(fastest, "GRACE_S", 0.25)


class Copies:
  """gives [step] bytes every [every] s, after [wait] s; fails after [fails_at] bytes"""
  def __init__(self, name, step=MB, every=0.01, wait=0.0, fails_at=None):
    self.name, self.step, self.every, self.wait, self.fails_at = name, step, every, wait, fails_at
    self.host, self.folders = name, [Folder(name)]
    self.samples, self.fetched, self.stopped = 0, [], False
    self.fetch_fails = False

  def available(self):
    return True

  def sample(self, route, segment, name, size, got, stop):
    self.samples += 1
    if stop.wait(self.wait):
      self.stopped = True
      return
    done = 0
    while done < size:
      if self.fails_at is not None and done >= self.fails_at:
        raise OSError("gone")
      got(min(self.step, size - done))
      done += self.step
      if stop.wait(self.every):
        self.stopped = True
        return

  def sizes(self, route, segments, names):
    return {(s, n): SMALL for s in segments for n in names}

  def fetch(self, route, segments, names, cache, progress=None):
    if self.fetch_fails:
      raise SourceError("it went away")
    self.fetched.append((tuple(segments), names))


def race(a, b, size=SMALL):
  return compare(a, b, "r", 0, "fcamera.hevc", size)


def test_the_quicker_one_wins_either_way_round():
  quick, slow = Copies("quick"), Copies("slow", step=MB // 10)
  assert race(quick, slow) is quick
  assert race(slow, quick) is quick


def test_time_to_connect_does_not_count_against_a_quicker_comma(monkeypatch):
  monkeypatch.setattr(fastest, "GRACE_S", 2)
  comma, nas = Copies("comma", step=4 * MB, wait=0.5), Copies("nas", every=0.03)
  assert race(comma, nas) is comma


def test_one_that_does_not_answer_is_not_waited_for():
  nas, comma = Copies("nas"), Copies("comma", wait=60)
  start = time.monotonic()
  assert race(comma, nas) is nas
  assert time.monotonic() - start < 2
  time.sleep(0.05)
  assert comma.stopped


def test_one_that_fails_loses_even_if_it_was_quick_and_two_that_fail_give_none():
  broken = Copies("broken", step=4 * MB, fails_at=4 * MB)
  assert race(broken, Copies("slow", step=MB // 2)).name == "slow"
  assert race(broken, Copies("other", fails_at=0)) is None


def test_neither_done_in_time_is_decided_by_what_has_come(monkeypatch):
  monkeypatch.setattr(fastest, "LIMIT_S", 0.5)
  assert race(Copies("a", step=1000), Copies("b", step=10_000)).name == "b"


def test_cancel_ends_it_and_stops_both():
  a, b = Copies("a", step=1000), Copies("b", step=1000)

  def cancelled():
    raise KeyboardInterrupt
  with pytest.raises(KeyboardInterrupt):
    compare(a, b, "r", 0, "f", SAMPLE, cancelled)
  time.sleep(0.1)
  assert a.stopped and b.stopped


def test_the_answer_is_kept_for_ten_minutes_and_for_the_same_places_only():
  now = [0.0]
  f, comma, nas = Fastest(lambda: now[0]), Copies("comma"), Copies("nas", step=MB // 10)
  say = lambda text: None  # noqa: E731
  assert f.pick(comma, nas, "r", {(0, "qlog.zst"): MB}, say) == (nas, False)  # too little to compare: the archive
  assert comma.samples == 0
  assert f.pick(comma, nas, "r", BIG, say) == (comma, True)
  assert f.pick(comma, nas, "r", BIG, say) == (comma, True)
  assert f.pick(comma, nas, "r", {(0, "qlog.zst"): MB}, say) == (comma, True)
  assert comma.samples == 1
  now[0] = 601
  f.pick(comma, nas, "r", BIG, say)
  assert comma.samples == 2
  comma.host = "another address"
  f.pick(comma, nas, "r", BIG, say)
  assert comma.samples == 3


def both(comma, nas, on_device=(0, 1)):
  s = jobs.Sources(comma, None, nas)
  s.on_device = {"r": list(on_device)}
  return s


FILES = [(0, "fcamera.hevc"), (1, "fcamera.hevc")]


def test_a_job_uses_the_quicker_one_and_says_so(tmp_path):
  comma, nas = Copies("device", step=MB // 10), Copies("archive")
  assert jobs._quicker(both(comma, nas), comma, tmp_path, "r", FILES, print) == (nas, comma, ", faster than the comma right now")
  comma, nas = Copies("device"), Copies("archive", step=MB // 10)
  assert jobs._quicker(both(comma, nas), nas, tmp_path, "r", FILES, print) == (comma, nas, ", faster than the archive right now")


def test_nothing_is_compared_when_only_one_has_the_files(tmp_path):
  comma, nas = Copies("device"), Copies("archive")
  assert jobs._quicker(both(comma, nas, [0]), nas, tmp_path, "r", FILES, print) == (nas, None, "")
  nas.sizes = lambda *a: {FILES[0]: SMALL}
  assert jobs._quicker(both(comma, nas), nas, tmp_path, "r", FILES, print) == (comma, None, "")
  connect = object()
  assert jobs._quicker(both(comma, nas), connect, tmp_path, "r", FILES, print) == (connect, None, "")
  assert comma.samples == nas.samples == 0


def test_the_other_one_takes_over_when_the_copy_fails(tmp_path, monkeypatch):
  comma, nas = Copies("device", step=MB // 10), Copies("archive")
  nas.fetch_fails = True
  s = both(comma, nas)
  monkeypatch.setattr(jobs, "choose_files", lambda *a, **k: (comma, "full"))
  monkeypatch.setattr(jobs.render, "preroll_segment", lambda *a: None)
  monkeypatch.setattr(jobs.render, "wide_segments", lambda *a: [1])
  monkeypatch.setattr(jobs.render, "prepare", lambda *a, **k: "ready")
  end = SimpleNamespace(segment=0), SimpleNamespace(segment=1)
  r = jobs.Resolved("r", [0, 1], tmp_path / "r", None, *end, comma)
  said = []
  assert jobs.render_resolved(r, s, tmp_path, {"detail": "auto", "camera": "auto"}, tmp_path, tmp_path, said.append, preview=True) == "ready"
  assert comma.fetched == [((0, 1), ("rlog.zst", "fcamera.hevc")), ((1,), ("ecamera.hevc",))]
  assert "fetching the full files from archive, faster than the comma right now" in said
  assert s.fastest.recent(comma, nas) is None


def test_the_archive_is_read_only_as_far_as_asked(tmp_path):
  d = tmp_path / "0000005a--f16da7af40--0"
  d.mkdir()
  (d / "qlog.zst").write_bytes(b"x" * 1000)
  a, got = ArchiveSource([Folder(str(tmp_path))]), []
  a.routes()
  a.sample("0000005a--f16da7af40", 0, "qlog.zst", 300, got.append, SimpleNamespace(is_set=lambda: False))
  assert sum(got) == 300


def test_a_comma_that_goes_quiet_does_not_hold_the_comparison(tmp_path, monkeypatch):
  import sys
  import threading
  real = ssh_source.subprocess.Popen
  talk = "import sys,time; sys.stdout.write('x'*500); sys.stdout.flush(); time.sleep(60)"
  monkeypatch.setattr(ssh_source.subprocess, "Popen", lambda args, **k: real([sys.executable, "-c", talk], **k))
  got, stop = [], threading.Event()
  t = threading.Thread(target=ssh_source.sample, args=("comma", "x", 1000, got.append, stop))
  t.start()
  t.join(1.5)
  assert t.is_alive() and sum(got) == 500
  stop.set()
  t.join(3)
  assert not t.is_alive()
