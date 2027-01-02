"""Local server the desktop app talks to. Listens on 127.0.0.1 only.

  python -m oprivview_replay.server --port 8765
"""
import argparse
import concurrent.futures
import os
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

import uvicorn
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

from . import admin, folders, jobs, params, places, render, ssh_source, sun
from .archive import ArchiveSource, Folder, how_to_connect, may_be_a_share
from .settings import Settings, default_file as settings_file
from .uploads import UploadRequests
from .sources import FULL_FILES, LOGS_FILES, QUICK_FILES, ConnectSource, DeviceSource, SourceError, incomplete_marker, parse_drive_ref
from .cli import DEFAULT_APP, DEFAULT_CACHE, default_cache
from .logs import index_segment
from .timeline import RangeError


COMMA_FIRST_S = 1.5  # how long a list waits for the comma once the others have answered, counted from when all were asked


@dataclass
class Asked:
  """the drive lists being fetched, each on its own"""
  comma: concurrent.futures.Future
  archive: concurrent.futures.Future | None
  connect: concurrent.futures.Future | None
  at: float = field(default_factory=time.monotonic)


def later(work: Callable[[], object]) -> concurrent.futures.Future:
  """[work] on a thread of its own, one that does not keep the server from quitting"""
  f: concurrent.futures.Future = concurrent.futures.Future()

  def run() -> None:
    try:
      f.set_result(work())
    except BaseException as e:
      f.set_exception(e)
  threading.Thread(target=run, daemon=True).start()
  return f


class Cancelled(Exception):
  """the user stopped this job; raised out of its progress report, which every long step makes"""


class Range(BaseModel):
  route: str
  start_segment: int | None = None
  end_segment: int | None = None
  start_time: str | None = None
  end_time: str | None = None


class RenderRequest(Range):
  options: dict = {}
  output: str | None = None
  preview: bool = False  # prepare the drive for the window to play, without encoding an MP4
  check: bool = False  # only check the range: fetch the drive's logs, and say where the range starts and ends


class SettingsChange(BaseModel):
  host: str | None = None
  dongle: str | None = None
  output_dir: str | None = None
  test_versions: bool | None = None
  via_server: bool | None = None
  keep_on_connect: bool | None = None
  ask_segments_home: int | None = Field(None, ge=0, le=10000)
  ask_segments_away: int | None = Field(None, ge=0, le=10000)


class Address(BaseModel):
  address: str


class ArchivePath(BaseModel):
  path: str


class ArchiveCheck(BaseModel):
  again: bool = False


class Token(BaseModel):
  token: str


class Drive(BaseModel):
  text: str


class Answer(BaseModel):
  copy_now: bool


class Seek(BaseModel):
  job_file: str
  frame: int


def default_output(folder: Path, range_: dict, route: str) -> Path:
  """a name that says which part of the drive this is, and never replaces an earlier clip"""
  first, last = range_["start_segment"], range_["end_segment"]
  stem = f"{route}--seg{first}" if first == last else f"{route}--seg{first}-{last}"
  path = folder / f"{stem}.mp4"
  n = 2
  while path.exists():
    path = folder / f"{stem} ({n}).mp4"
    n += 1
  return path


def _chosen_output(text: str) -> Path:
  path = Path(text).expanduser()
  return path if path.suffix.lower() == ".mp4" else path.with_name(path.name + ".mp4")


def _linux_videos() -> Path:
  """the Videos folder the desktop names (xdg-user-dir; another language may call it something else), else ~/Videos"""
  try:
    named = subprocess.run(["xdg-user-dir", "VIDEOS"], capture_output=True, text=True, timeout=5).stdout.strip()
  except (OSError, subprocess.TimeoutExpired):
    named = ""
  # with no Videos folder set, xdg-user-dir answers the home folder itself, which is no place for clips
  return Path(named) if named and Path(named) != Path.home() else Path.home() / "Videos"


if sys.platform == "win32":
  DEFAULT_OUTPUT_DIR = Path.home() / "Videos"
elif sys.platform.startswith("linux"):
  DEFAULT_OUTPUT_DIR = _linux_videos()
else:
  DEFAULT_OUTPUT_DIR = Path.home() / "Movies"


def make_app(host: str | None = None, cache: Path = DEFAULT_CACHE, renderer: Path = DEFAULT_APP, output_dir: Path = DEFAULT_OUTPUT_DIR,
             connect: ConnectSource | None = ConnectSource(), settings: Settings | None = None) -> FastAPI:
  """[settings] is the user's saved choices; [host] is one given on the command line, which wins over them"""
  app = FastAPI(title="GeoRivView replay")
  settings = settings or Settings(Path(tempfile.mkdtemp()) / "settings.json")
  if connect is not None and settings["dongle"]:
    connect.use_device(settings["dongle"])

  def through_server() -> DeviceSource | None:
    """the comma through comma's SSH server, if this user may use it: the setting is on, and Connect says the device is
    theirs (a shared one may list as prime yet refuse their key) and has comma prime, which the server needs"""
    if not settings["via_server"] or connect is None or not connect.available() or getattr(connect, "public", False):
      return None
    try:
      dongle = connect.dongle()
      device = next((d for d in connect.devices() if d.get("dongle_id") == dongle), None)
    except SourceError:
      return None
    if device is None or not device.get("prime") or not device.get("is_owner"):
      return None
    return DeviceSource(ssh_source.ThroughServer(dongle, cache / "through-server"))

  upload_requests = UploadRequests(cache / "upload-requests.json")

  def request_upload(route: str, files: list[tuple[int, str]]) -> str | None:
    """ask the comma to put those of [files] that Connect lacks on Connect, unless "Keep a copy on comma Connect" is off,
    or they were asked for in the last 7 days. Says what was done, for the job's note."""
    if not settings["keep_on_connect"] or connect is None or not connect.available() or getattr(connect, "public", False):
      return None
    connect.forget_route(route)  # what Connect has now, not when the drive was listed
    wanted = [(s, n) for s, n in files if connect.missing(route, [s], (n,))]
    if not wanted:
      return None
    if upload_requests.asked_recently(route, wanted):
      return "The comma was already asked to upload the full files to comma Connect."
    result = connect.request_upload(route, wanted)
    asked = [f for f in wanted if f not in result["missing"]]
    if asked:
      upload_requests.add(route, asked, result["offline"])
    gone = f" The comma no longer has {len(result['missing'])} of them." if result["missing"] else ""
    if not asked:
      return "The comma no longer has the full files of this range, so they cannot be put on comma Connect."
    if result["offline"]:
      return f"Asked the comma to upload the full files to comma Connect when it is next online.{gone}"
    return f"Asked the comma to upload the full files to comma Connect, on an unmetered connection.{gone}"

  archive = ArchiveSource([Folder(**f) for f in settings["archives"]])
  sources = jobs.Sources(DeviceSource(host or settings["host"]), connect, archive, through_server=through_server,
                         request_upload=request_upload,
                         ask_segments=lambda: (settings["ask_segments_home"], settings["ask_segments_away"]))
  public_sources: dict[str, ConnectSource] = {}
  state: dict[str, dict] = {}
  renderers: dict[str, object] = {}  # job -> its running renderer process
  answers: dict[str, tuple[threading.Event, dict]] = {}  # job -> what its open question is waiting on, and the answer
  lock = threading.Lock()

  @app.get("/health")
  def health():
    return {"ok": True}

  @app.get("/params")
  def get_params():
    return params.describe()

  lists: dict[str, Asked] = {}  # the last asking, for a window that was shown a list before the comma had answered

  def ask_for_lists() -> Asked:
    def comma() -> tuple[dict, bool | None]:
      return sources.device.listing(), sources.device.is_metric()
    connect_listed = sources.connect is not None and sources.connect.available()
    return Asked(comma=later(comma), archive=later(archive.listing) if archive.available() else None,
                 connect=later(sources.connect.listing) if connect_listed else None)

  @app.get("/routes")
  def routes(wait: bool = False):
    """One row per drive, newest first, from the comma, the archive folders and comma Connect together, all asked at
    once. A comma on a weak link can take many seconds: when it has not answered soon after the others, the drives they
    have are given, with "waiting" true. Asking again with [wait] then gives the whole list once the comma has answered,
    without reading the others again."""
    asked = lists.get("last") if wait else None
    if asked is None:
      asked = lists["last"] = ask_for_lists()
    others = [f for f in (asked.archive, asked.connect) if f is not None]
    concurrent.futures.wait(others)
    waiting = False
    if not wait and any(f.exception() is None and f.result() for f in others):
      concurrent.futures.wait([asked.comma], max(0.0, asked.at + COMMA_FIRST_S - time.monotonic()))
      waiting = not asked.comma.done()
    rows: dict[str, dict] = {}
    problems = []
    device_up = False
    away = None
    metric = None
    try:
      listing, metric = ({}, None) if waiting else asked.comma.result()
      for route, info in listing.items():
        # the comma's own start time is from its file times; Connect's, below, replaces it where Connect has the drive
        rows[route] = {"route": route, "segments": info["segments"], "on_device": True, "on_connect": False,
                       "start_ms": info["start_ms"]}
      device_up = not waiting
    except SourceError as e:
      away = str(e)
    if metric is None:
      metric = settings["metric"]  # as the comma last said, so the distances do not change unit when it answers
    elif metric != settings["metric"]:
      settings.update(metric=metric)
    archive_up = False
    if asked.archive is not None:
      try:
        for route, info in asked.archive.result().items():
          row = rows.setdefault(route, {"route": route, "on_device": False, "on_connect": False, **info})
          row["on_archive"] = True
          if len(info["segments"]) > len(row["segments"]):  # the comma has deleted some of it: see jobs.Sources.listed
            row.update(segments=info["segments"], start_ms=info["start_ms"])
        archive_up = True
      except SourceError:
        pass  # said below
      problems += archive.problems
    connect_up = False
    if asked.connect is not None:
      try:
        for route, info in asked.connect.result().items():
          row = rows.setdefault(route, {"route": route, "segments": info["segments"], "on_device": False})
          _connect_details(row, info)
        connect_up = True
      except SourceError as e:
        problems.append(str(e))
    if away is not None:
      # with Connect answering, a comma away from this network is a normal case, not a fault: say what happens instead,
      # and keep ssh's own words for the log
      print(f"the comma on this network did not answer: {away}", file=sys.stderr)
      if connect_up:
        problems.insert(0, f"The comma is not on this network, so the drives are listed from {'the archive and ' if archive_up else ''}comma Connect."
                        + (" With comma prime, full detail comes from the comma through comma's server." if settings["via_server"] else ""))
      elif archive_up:
        problems.insert(0, "The comma is not on this network, so the drives are listed from the archive.")
      else:
        problems.insert(0, away)
    problems += _add_public_rows(rows)
    for row in rows.values():
      segs = row["segments"]
      row["first"], row["last"] = segs[0], segs[-1]
      position = _position(row)
      row["local_start"] = _local_start(row, position)
      # for the list's filters: the day in the drive's own time, whether the sun was up when it started, and what of it
      # is already on this computer
      row["local_date"] = row["local_start"][:10] if row["local_start"] else None
      row["daylight"] = (sun.daylight(*position, row["start_ms"])
                         if position is not None and row.get("start_ms") is not None else None)
      row["stored"] = _stored(row["route"], segs)
      # what a replay can show: everything if the comma has it, otherwise only what Connect keeps
      row["detail"] = "full" if row["on_device"] else row.get("detail", "small")
    # drives added by hand first, where they can be found, and then the user's own, newest first
    ordered = sorted(sorted(rows.values(), key=lambda r: r["route"], reverse=True), key=lambda r: not r.get("public"))
    return {"online": device_up, "waiting": waiting, "metric": metric, "error": "; ".join(problems) or None, "routes": ordered}

  def _connect_details(row: dict, info: dict) -> None:
    row.update(on_connect=True, start_ms=info["start_ms"], end_ms=info["end_ms"], km=info["km"], lat=info["lat"], lon=info["lon"],
               place=places.journey(info["start"], info["end"]),
               start_place=places.nearest_town(*info["start"]), end_place=places.nearest_town(*info["end"]))

  def _stored(route: str, segments: list[int]) -> str | None:
    """the most detail this computer already has for every segment of the drive ('full', 'logs' or 'quick'), so it plays
    without fetching anything; None if any segment is missing them"""
    def whole(names: tuple[str, ...]) -> bool:
      for s in segments:
        for n in names:
          f = cache / route / str(s) / n
          if not f.exists() or incomplete_marker(f).exists():
            return False
      return True
    for level, names in (("full", FULL_FILES), ("logs", LOGS_FILES), ("quick", QUICK_FILES)):
      if whole(names):
        return level
    return None

  def _public_source(dongle: str) -> ConnectSource:
    return public_sources.setdefault(dongle, ConnectSource(dongle=dongle, public=True))

  def _add_public_rows(rows: dict[str, dict]) -> list[str]:
    """someone else's drives the user has added; anything that has stopped being public is reported, not fatal"""
    problems = []
    sources.added.clear()
    for entry in settings["added"]:
      try:
        dongle, route = parse_drive_ref(entry)
        source = _public_source(dongle)
        found = {route: source.route_info(route)} if route else source.listing()
        for name, info in found.items():
          if name in rows:
            continue  # the user's own comma or account has it, with more files
          sources.added[name] = source
          rows[name] = {"route": name, "segments": info["segments"], "on_device": False, "public": True, "entry": entry, "dongle": dongle,
                        "detail": source.best_detail(name, info["segments"])}
          _connect_details(rows[name], info)
      except SourceError as e:
        problems.append(f"{entry}: {e}")
    return problems

  def _local_start(row: dict, place: tuple[float, float] | None) -> str | None:
    if row.get("start_ms") is None:
      return None
    from datetime import datetime
    from .timeline import zone_for
    when = datetime.fromtimestamp(row["start_ms"] / 1000)
    if place is None:  # where the drive was is not known
      if sys.platform == "win32":  # Windows names zones in full ("SA Pacific Standard Time") and has no abbreviations
        local = when.astimezone()
        offset = local.strftime("%z")
        return local.strftime("%Y-%m-%d %H:%M") + f" UTC{offset[:3]}:{offset[3:]} (this computer's time)"
      return when.astimezone().strftime("%Y-%m-%d %H:%M %Z") + (" (Mac time)" if sys.platform == "darwin" else " (this computer's time)")
    return when.astimezone(zone_for(*place)).strftime("%Y-%m-%d %H:%M %Z")

  def _position(row: dict) -> tuple[float, float] | None:
    """where the drive was, for its time zone: from Connect, which has none for some drives, or from a log already here"""
    if row.get("lat") or row.get("lon"):
      return row["lat"], row["lon"]
    for log in sorted((cache / row["route"]).glob("*/qlog.zst"))[:3]:
      i = index_segment(log)
      if i.lat is not None:
        return i.lat, i.lon
    return None

  def _resolve(r: Range):
    try:
      return jobs.resolve(sources, cache, r.route, r.start_segment, r.end_segment, r.start_time, r.end_time)
    except RangeError as e:
      raise HTTPException(422, str(e))

  @app.post("/resolve")
  def resolve(r: Range):
    return _resolve(r).describe()

  @app.post("/jobs")
  def start_job(req: RenderRequest):
    """Start a job, and return it at once. It finds the range first, which for a drive whose logs are not here yet means
    fetching them, so that is in the job too, with its progress and Cancel; a range that cannot be found ends the job
    as failed. With [check] that is all it does, and the job ends done with the range."""
    try:
      options = params.settings_from_dict(req.options)
    except ValueError as e:
      raise HTTPException(422, str(e))
    job_id = uuid.uuid4().hex[:8]
    state[job_id] = {"id": job_id, "state": "running", "message": "starting", "progress": None, "output": None, "error": None,
                     "preview": req.preview, "check": req.check, "job_file": None, "snapshot": None, "stopping": False,
                     "question": None, "question_kind": None, "note": None, "range": None,
                     # while files are coming: {what, done, total (bytes), seconds_left (None until it can be told)}
                     "fetch": None}

    def note(text: str) -> None:
      with lock:
        state[job_id]["note"] = text

    def ask(question: str, kind: str = "metered") -> bool:
      """wait for the window to answer [question] (POST /jobs/{id}/answer); Cancel ends the wait, and the job. [kind]
      says which it is, for the window's buttons: "metered" (copy now, or not now) or "many" (fetch, or cancel)"""
      answered = threading.Event()
      with lock:
        answers[job_id] = (answered, {})
        state[job_id].update(question=question, question_kind=kind, message="waiting for an answer")
      try:
        while not answered.wait(0.5):
          with lock:
            if state[job_id]["state"] == "cancelled":
              raise Cancelled()
        return answers[job_id][1]["copy"]
      finally:
        with lock:
          answers.pop(job_id, None)
          state[job_id].update(question=None, question_kind=None)

    def progress(text: str):
      with lock:
        if state[job_id]["state"] == "cancelled":
          raise Cancelled()
        if not state[job_id]["stopping"]:
          state[job_id]["message"] = text
        if text.startswith("frame "):
          parts = text.split()
          state[job_id]["progress"] = int(parts[1]) / int(parts[3])
          # the picture the renderer has reached, once it has written one, for the window to show while it waits
          if not req.preview and resolved is not None and render.snapshot_file(resolved.route_dir).exists():
            state[job_id]["snapshot"] = str(render.snapshot_file(resolved.route_dir))

    def fetching(status: dict | None) -> None:
      """the bar shows how much of a fetch has come; it is the render's own progress again after"""
      with lock:
        state[job_id]["fetch"] = status
        state[job_id]["progress"] = status["done"] / status["total"] if status and status["total"] else None

    resolved = None

    def work():
      nonlocal resolved
      try:
        resolved = jobs.resolve(sources, cache, req.route, req.start_segment, req.end_segment, req.start_time, req.end_time,
                                progress=progress, ask=ask, fetching=fetching)
        folder = Path(settings["output_dir"]).expanduser() if settings["output_dir"] else output_dir
        output = _chosen_output(req.output) if req.output else default_output(folder, resolved.describe(), req.route)
        with lock:
          state[job_id].update(range=resolved.describe(), output=str(output))
        if req.check:
          progress("checked")
          with lock:
            if state[job_id]["state"] == "running":
              state[job_id].update(state="done", message="checked", progress=1.0)
          return
        if not req.preview:
          output.parent.mkdir(parents=True, exist_ok=True)
        made = jobs.render_resolved(resolved, sources, cache, options, output, renderer, progress, preview=req.preview,
                                    started=lambda p: renderers.__setitem__(job_id, p), ask=ask, note=note,
                                    fetching=fetching)
        with lock:
          if state[job_id]["state"] != "running":
            pass
          elif req.preview:
            state[job_id].update(state="done", message="ready", progress=1.0, job_file=str(made) if made else None)
          elif state[job_id]["stopping"] and made is None:
            state[job_id].update(state="cancelled", message="stopped before the first frame", snapshot=None)
          elif state[job_id]["stopping"]:
            state[job_id].update(state="done", message="Stopped early. The clip ends where the render stopped.", progress=1.0,
                                 snapshot=None, output=str(made))
          else:
            state[job_id].update(state="done", message="finished", progress=1.0, snapshot=None)
      except Cancelled:
        pass
      except Exception as e:  # report anything to the interface rather than lose it in the thread
        detail = getattr(e, "stderr", None) or str(e)
        with lock:
          if state[job_id]["state"] == "running":
            state[job_id].update(state="failed", error=str(detail)[-2000:], snapshot=None)
      finally:
        renderers.pop(job_id, None)

    threading.Thread(target=work, daemon=True).start()
    return state[job_id]

  @app.post("/jobs/{job_id}/cancel")
  def cancel(job_id: str):
    if job_id not in state:
      raise HTTPException(404, "no such job")
    with lock:
      if state[job_id]["state"] == "running":
        state[job_id].update(state="cancelled", message="stopped", snapshot=None, fetch=None)
      running = renderers.get(job_id)
    if running is not None:
      running.kill()
    with lock:
      return dict(state[job_id])

  @app.post("/jobs/{job_id}/answer")
  def answer(job_id: str, a: Answer):
    """the user's answer to the job's question: whether to copy over the comma's metered connection now"""
    with lock:
      waiting = answers.get(job_id)
      if waiting is None:
        raise HTTPException(409, "this job is not waiting for an answer")
      waiting[1]["copy"] = a.copy_now
      waiting[0].set()
      return dict(state[job_id])

  @app.post("/jobs/{job_id}/finish")
  def finish(job_id: str):
    """stop a render early and keep what it has made so far, as a clip marked partial. Before the renderer has started
    there is nothing to keep, so it is the same as cancel."""
    if job_id not in state:
      raise HTTPException(404, "no such job")
    with lock:
      running = renderers.get(job_id)
      if running is not None and state[job_id]["state"] == "running" and not state[job_id]["preview"]:
        state[job_id].update(stopping=True, message="saving what is done so far")
        render.request_stop(running)
        return dict(state[job_id])
    return cancel(job_id)

  @app.post("/preview/seek")
  def preview_seek(s: Seek):
    job_file = Path(s.job_file)
    if job_file.name != "preview-job.json" or cache.resolve() not in job_file.resolve().parents:
      raise HTTPException(422, "that is not a prepared preview")
    return render.seek(job_file, s.frame)

  @app.get("/settings")
  def get_settings():
    devices, signed_in = [], connect is not None and admin.token_status(connect)["state"] == "ok"
    if signed_in:
      try:
        devices = [{"dongle": d["dongle_id"], "name": d.get("alias") or d["dongle_id"]} for d in connect.devices()]
      except SourceError:
        pass
    return {"host": sources.device.host, "dongle": connect.dongle() if devices else settings["dongle"], "devices": devices,
            "output_dir": settings["output_dir"] or str(output_dir), "token": admin.token_status(connect) if connect else None,
            "key": admin.key_info(), "cache_bytes": admin.cache_size(cache), "cache_path": str(cache),
            "test_versions": settings["test_versions"], "via_server": settings["via_server"],
            "keep_on_connect": settings["keep_on_connect"], "ask_segments_home": settings["ask_segments_home"],
            "ask_segments_away": settings["ask_segments_away"], "archives": [f.path for f in archive.folders]}

  def _check_archive(folder: Folder, again: bool) -> dict:
    """{path, drives, error}"""
    try:
      return {"path": folder.path, "drives": len(archive.look_in(folder, again)), "error": None}
    except SourceError as e:
      return {"path": folder.path, "drives": None, "error": f"{e}. {how_to_connect()}." if folder.address else str(e)}

  def _save_archives(folders: list[Folder]) -> None:
    archive.folders = folders
    settings.update(archives=[f.saved() for f in folders])

  @app.post("/settings/archives/check")
  def check_archives(c: ArchiveCheck):
    """how each folder is now; with [again], a share that would not connect before is tried once more"""
    with ThreadPoolExecutor(8) as pool:
      return list(pool.map(lambda f: _check_archive(f, c.again), archive.folders))

  @app.post("/settings/archives/add")
  def add_archive(a: ArchivePath):
    if not a.path.strip():
      raise HTTPException(422, "Choose a folder first.")
    if "://" in a.path:
      raise HTTPException(422, f"That is a network address. {how_to_connect()}, and then choose the folder.")
    folder = Folder.chosen(a.path)
    found = _check_archive(folder, True)
    if found["error"]:
      hint = f". If it is on a NAS: {how_to_connect()}." if not folder.address and may_be_a_share(folder) else ""
      raise HTTPException(422, found["error"] + hint)
    if not found["drives"]:
      raise HTTPException(422, f"No drives were found in {folder.path}. It should hold folders named as on the comma, such as "
                          "0000005a--f16da7af40--0, or the realdata folder or device folder they are in.")
    if folder.path not in [f.path for f in archive.folders]:
      _save_archives([*archive.folders, folder])
    return found

  @app.post("/settings/archives/remove")
  def remove_archive(a: ArchivePath):
    """only takes it off the list; nothing in the folder is touched"""
    _save_archives([f for f in archive.folders if f.path != a.path])
    return {"ok": True}

  @app.put("/settings")
  def put_settings(c: SettingsChange):
    changes = c.model_dump(exclude_unset=True)
    if "host" in changes:
      changes["host"] = admin.host_for(changes["host"])
      sources.device.host = changes["host"]
    if "dongle" in changes and connect is not None:
      connect.use_device(changes["dongle"])
    settings.update(**changes)
    return get_settings()

  @app.post("/settings/check-host")
  def check_host(a: Address):
    return admin.check_host(admin.host_for(a.address))

  @app.post("/settings/find-comma")
  def find_comma():
    return admin.find_commas()

  @app.post("/settings/ssh-key")
  def ssh_key():
    return admin.create_key()

  @app.post("/settings/token")
  def set_token(t: Token):
    if connect is None:
      raise HTTPException(422, "comma Connect is turned off")
    try:
      admin.save_token(connect, t.token)
    except SourceError as e:
      raise HTTPException(422, str(e))
    return admin.token_status(connect)

  @app.post("/settings/clear-cache")
  def clear_cache():
    with lock:
      busy = any(j["state"] == "running" for j in state.values())
    if busy:
      raise HTTPException(409, "wait for the job in progress to finish")
    admin.clear_cache(cache)
    return {"cache_bytes": admin.cache_size(cache)}

  @app.post("/drives/add")
  def add_drive(d: Drive):
    """a public drive of someone else's, from a Connect link, or every public drive of a device from its id"""
    try:
      dongle, route = parse_drive_ref(d.text)
      source = _public_source(dongle)
      found = [route] if route else list(source.listing())
      if route:
        source.route_info(route)
    except SourceError as e:
      raise HTTPException(422, str(e))
    entry = f"{dongle}|{route}" if route else dongle
    if entry not in settings["added"]:
      settings.update(added=[*settings["added"], entry])
    return {"entry": entry, "routes": found}

  @app.post("/drives/remove")
  def remove_drive(d: Drive):
    settings.update(added=[e for e in settings["added"] if e != d.text])
    return {"ok": True}

  @app.get("/uploads/{route}")
  def upload_status(route: str):
    """How an upload to Connect the app asked for is going, for the drive pane: how many of the files Connect has now,
    and what the comma says about its queue (it may not answer while offline). Once Connect has them all the request is
    forgotten and "done" is true once, so the window can list the drive again at its new detail."""
    asked = upload_requests.get(route)
    if asked is None or connect is None:
      return {"requested": False}
    files = [tuple(f) for f in asked["files"]]
    connect.forget_route(route)
    try:
      still = [(s, n) for s, n in files if connect.missing(route, [s], (n,))]
    except SourceError:
      still = files
    out = {"requested": True, "at": asked["at"], "files": len(files), "uploaded": len(files) - len(still), "done": not still}
    if not still:
      upload_requests.drop(route)
      return out
    queue = connect.upload_queue()
    mine = [q for q in queue or [] if q["route"] == route]
    current = next((q for q in mine if q["current"]), None)
    out.update(answered=queue is not None, queued=len(mine),
               current={"segment": current["segment"], "file": current["file"], "progress": current["progress"]} if current else None)
    if mine and current is None:  # queued but not going: say whether the comma is holding back for a metered connection
      network = connect.network()
      out["metered"] = None if network is None else network["metered"]
    return out

  @app.get("/jobs/{job_id}")
  def job(job_id: str):
    if job_id not in state:
      raise HTTPException(404, "no such job")
    with lock:
      return dict(state[job_id])

  return app


def _windows_parent_watch(parent: int):
  """On Windows a process keeps the parent id it was started with after the parent ends, so watching os.getppid() never
  sees a change. Hold the parent's process handle instead (opened now, so a reused id cannot fool it) and wait on it."""
  import ctypes
  from ctypes import wintypes

  kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
  kernel32.OpenProcess.restype = wintypes.HANDLE
  kernel32.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
  kernel32.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
  synchronize, infinite = 0x00100000, 0xFFFFFFFF
  handle = kernel32.OpenProcess(synchronize, False, parent)

  def watch():
    if handle:  # no handle means the parent has already gone
      kernel32.WaitForSingleObject(handle, infinite)
    os._exit(0)

  return watch


def main() -> None:
  p = argparse.ArgumentParser()
  p.add_argument("--port", type=int, default=8765)
  p.add_argument("--host", help="SSH host of the comma; without this, the one chosen in the app's settings")
  p.add_argument("--cache", type=Path, help="where stored drives are kept; without this, the app's own folder")
  p.add_argument("--app", type=Path, default=DEFAULT_APP, help="the built renderer")
  p.add_argument("--no-connect", action="store_true", help="do not use comma Connect")
  p.add_argument("--exit-with-parent", action="store_true", help="stop when the program that started this server ends")
  # on Windows a venv's python.exe is a launcher that starts the real Python as its own child and waits for it, so the
  # parent this server sees is the launcher, which never ends first. The app says who it is instead.
  p.add_argument("--parent-pid", type=int, help="with --exit-with-parent on Windows: the app to watch, if not the direct parent")
  a = p.parse_args()
  # the app was OPRivView Replay until November 2026: its folders take the new name before anything reads them
  for left in folders.move_old():
    print(f"kept using the folder of the app's old name, which could not be moved yet: {left}", file=sys.stderr)
  if a.exit_with_parent:
    parent = os.getppid()
    if sys.platform == "win32":
      watch = _windows_parent_watch(a.parent_pid or parent)
    else:
      def watch():
        while os.getppid() == parent:
          time.sleep(1)
        os._exit(0)

    threading.Thread(target=watch, daemon=True).start()
  uvicorn.run(make_app(a.host, a.cache or default_cache(), a.app, connect=None if a.no_connect else ConnectSource(), settings=Settings(settings_file())), host="127.0.0.1", port=a.port, log_level="warning")


if __name__ == "__main__":
  main()
