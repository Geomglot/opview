"""The drive list while the comma has not answered yet: the archive's and Connect's drives first, then all of them."""
import threading

import pytest
from fastapi.testclient import TestClient

from oprivview_replay import server
from oprivview_replay.archive import ArchiveSource
from oprivview_replay.settings import Settings
from oprivview_replay.sources import DeviceSource, SourceError

BOTH, COMMA_ONLY, NAS_ONLY = "0000005a--f16da7af40", "0000005b--aaaaaaaaaa", "00000059--bbbbbbbbbb"


@pytest.fixture
def slow(monkeypatch, tmp_path):
  """a server whose comma answers when told to; counts how often each is asked"""
  class Setup:
    answer = threading.Event()
    says: dict | Exception = {BOTH: {"segments": [0, 1], "start_ms": None}, COMMA_ONLY: {"segments": [0], "start_ms": None}}
    nas: dict = {r: {"segments": [0, 1], "start_ms": None, "detail": "full"} for r in (BOTH, NAS_ONLY)}
    asked = {"comma": 0, "nas": 0}
    settings = Settings(tmp_path / "settings.json")

    def get(self, path="/routes"):
      got = self.client.get(path).json()
      return got, {r["route"]: r for r in got["routes"]}

  s = Setup()
  s.answer, s.asked = threading.Event(), {"comma": 0, "nas": 0}

  def comma(self):
    s.asked["comma"] += 1
    s.answer.wait(10)
    if isinstance(s.says, Exception):
      raise s.says
    return s.says

  def nas(self):
    s.asked["nas"] += 1
    return s.nas
  monkeypatch.setattr(DeviceSource, "listing", comma)
  monkeypatch.setattr(DeviceSource, "is_metric", lambda self: False)
  monkeypatch.setattr(ArchiveSource, "available", lambda self: True)
  monkeypatch.setattr(ArchiveSource, "listing", nas)
  monkeypatch.setattr(server, "COMMA_FIRST_S", 0.2)
  s.client = TestClient(server.make_app(host="x", connect=None, cache=tmp_path / "cache", settings=s.settings))
  yield s
  s.answer.set()


def test_the_others_are_listed_while_the_comma_is_slow_and_then_all_without_asking_twice(slow):
  got, rows = slow.get()
  assert got["waiting"] and got["error"] is None and not got["online"]
  assert set(rows) == {BOTH, NAS_ONLY} and not rows[BOTH]["on_device"]
  threading.Timer(0.2, slow.answer.set).start()
  got, rows = slow.get("/routes?wait=true")
  assert not got["waiting"] and got["online"] and got["metric"] is False
  assert set(rows) == {BOTH, NAS_ONLY, COMMA_ONLY} and rows[BOTH]["on_device"] and rows[BOTH]["on_archive"]
  assert slow.asked == {"comma": 1, "nas": 1}


def test_a_comma_that_answers_in_time_is_in_the_first_list(slow):
  slow.answer.set()
  got, rows = slow.get()
  assert not got["waiting"] and COMMA_ONLY in rows


def test_a_comma_that_turns_out_to_be_away_is_said_only_then(slow):
  slow.says = SourceError("no answer")
  assert slow.get()[0]["error"] is None
  slow.answer.set()
  got, rows = slow.get("/routes?wait=true")
  assert got["error"] == "The comma is not on this network, so the drives are listed from the archive."
  assert set(rows) == {BOTH, NAS_ONLY} and not got["waiting"]


def test_with_nothing_else_to_show_the_comma_is_waited_for(slow):
  slow.nas = {}
  threading.Timer(0.5, slow.answer.set).start()
  got, rows = slow.get()
  assert not got["waiting"] and set(rows) == {BOTH, COMMA_ONLY}


def test_km_or_miles_is_remembered_from_when_the_comma_last_answered(slow):
  assert slow.get()[0]["metric"] is None
  slow.answer.set()
  slow.get("/routes?wait=true")
  slow.answer.clear()
  assert slow.get()[0]["metric"] is False
  assert Settings(slow.settings.path)["metric"] is False
