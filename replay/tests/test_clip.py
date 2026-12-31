from oprivview_replay.logs import Decoded, opview_params
from oprivview_replay.render import by_frame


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


def test_panel_choices_match_the_names_the_app_checks():
  from pathlib import Path
  from oprivview_replay.params import PARAMS
  source = (Path(__file__).parents[2] / "lib/selfdrive/ui/onroad/detailed/detailed_layout.dart").read_text()
  panels = next(p for p in PARAMS if p.name == "collapsed_panels")
  assert all(f"collapsedPanels.contains('{name}')" in source for name in panels.choices)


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
