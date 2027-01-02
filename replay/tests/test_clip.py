from pathlib import Path
from types import SimpleNamespace

import pytest

from oprivview_replay import render
from oprivview_replay.logs import Decoded, opview_params
from oprivview_replay.render import by_frame
from oprivview_replay.timeline import FramePos


def test_path_goes_with_the_frame_it_was_worked_out_from():
  decoded = Decoded(frame_ids=[100, 101, 102], frame_times=[1000, 2000, 3000],
                    messages=[[2900, 100, "late model for the first frame"], [1500, None, "speed"]])
  assert by_frame(decoded) == [(0, "late model for the first frame"), (1, "speed")]


def test_messages_on_one_frame_keep_their_order():
  decoded = Decoded(frame_ids=[1], frame_times=[1000], messages=[[10, None, "a"], [20, None, "b"], [30, None, "c"]])
  assert [text for _, text in by_frame(decoded)] == ["a", "b", "c"]


def test_settings_missing_from_the_log_fall_back_to_off():
  params = opview_params({"IsMetric": b"1", "SpeedLimitMode": b"2"})
  assert params["IsMetric"] is True
  assert params["SpeedLimitMode"] == 2
  assert params["RivianForceTorqueSteer"] is False
  assert params["SPCruiseSpeedOffset"] == 0


def test_screen_part_names_match_the_app():
  import re
  from oprivview_replay.params import SCREEN_PARTS
  source = (Path(__file__).parents[2] / "lib/selfdrive/ui/ui_state.dart").read_text()
  assert tuple(re.search(r"enum ScreenPart \{([^}]*)\}", source)[1].replace(",", " ").split()) == SCREEN_PARTS


def test_a_branch_without_experimental_mode_says_whether_openpilot_controls_longitudinal():
  from oprivview_replay import logs
  cp = logs._car.CarParams.new_message()
  cp.openpilotLongitudinalControl = True
  saved = cp.to_bytes()
  assert opview_params({"CarParamsPersistent": saved})["OpenpilotLongitudinalControl"] is True
  assert opview_params({})["OpenpilotLongitudinalControl"] is False
  # older branches keep the Experimental mode rule, so the key is left out as an older comma leaves it out live
  assert "OpenpilotLongitudinalControl" not in opview_params({"CarParamsPersistent": saved, "ExperimentalMode": b"0"})


def test_the_driving_models_come_from_the_settings_in_the_log():
  picked = {"ModelManager_ActiveBundle": b'{"displayName": "Small One"}',
            "ModelManager_ActiveBundleChestnut": b'{"displayName": "Big One"}'}
  out = opview_params(picked)
  assert (out["ModelName"], out["BigModelName"]) == ("Small One", "Big One")
  # the stock runner drives with the branch's default, which the log does not name
  assert "ModelName" not in opview_params({**picked, "ModelRunnerTypeCache": b"2"})
  assert "ModelName" not in opview_params({})
  assert "ModelName" not in opview_params({"ModelManager_ActiveBundle": b"not json"})


def test_what_the_3x_is_set_to_draw_comes_from_the_log():
  out = opview_params({"DevUIInfo": b"3", "ChevronInfo": b"4", "RainbowMode": b"1", "GpsBadgeSpeedAccMax": b"15"})
  assert (out["DevUIInfo"], out["ChevronInfo"], out["RainbowMode"], out["RocketFuel"]) == (3, 4, True, False)
  assert "TorqueOverrideFriction" not in out
  by_hand = {"EnforceTorqueControl": b"1", "CustomTorqueParams": b"1", "TorqueParamsOverrideEnabled": b"1",
             "TorqueParamsOverrideFriction": b"0.1", "TorqueParamsOverrideLatAccelFactor": b"2.5"}
  out = opview_params(by_hand)
  assert (out["TorqueOverrideFriction"], out["TorqueOverrideLatAccelFactor"]) == (0.1, 2.5)


def _clip(monkeypatch, tmp_path, road: list[int], wide: list[int], camera="wide"):
  """a clip of a whole drive whose cameras have these frame counts, one for each segment"""
  counts = {}
  for seg, (r, w) in enumerate(zip(road, wide)):
    (tmp_path / str(seg)).mkdir()
    for name, frames in (("fcamera.hevc", r), ("ecamera.hevc", w)):
      (tmp_path / str(seg) / name).touch()
      counts[tmp_path / str(seg) / name] = frames
  monkeypatch.setattr(render, "video_frames", counts.get)
  monkeypatch.setattr(render, "local_ms", lambda tl, seg, mono: mono)
  monkeypatch.setattr(render, "load_decoded", lambda folder, log: Decoded(
    frame_ids=list(range(road[int(folder.name)])), frame_times=list(range(road[int(folder.name)])), messages=[], params={}))
  tl = SimpleNamespace(segments=list(range(len(road))))
  end = FramePos(len(road) - 1, road[-1] - 1)
  _, count, _ = render.write_clip(tl, tmp_path, FramePos(0, 0), end, tmp_path / "clip.txt", camera)
  assert (tmp_path / "clip.txt").read_text().count("\nF ") == count
  return count


def test_a_drive_whose_wide_camera_stopped_a_frame_early_still_plays(monkeypatch, tmp_path):
  assert _clip(monkeypatch, tmp_path, [1200, 995], [1200, 994]) == 1200 + 994


def test_an_extra_wide_frame_at_the_end_does_no_harm(monkeypatch, tmp_path):
  assert _clip(monkeypatch, tmp_path, [1200, 995], [1200, 996]) == 1200 + 995


def test_the_road_camera_alone_keeps_every_frame(monkeypatch, tmp_path):
  assert _clip(monkeypatch, tmp_path, [1200, 995], [1200, 994], "road") == 1200 + 995


@pytest.mark.parametrize("road, wide", [([1200, 995], [1199, 995]), ([1200, 995], [1200, 400])])
def test_cameras_that_slip_or_a_cut_off_wide_file_are_refused(monkeypatch, tmp_path, road, wide):
  with pytest.raises(RuntimeError, match="wide camera"):
    _clip(monkeypatch, tmp_path, road, wide)
