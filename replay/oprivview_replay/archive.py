"""Drives the user keeps in folders of their own: on a NAS, a USB disk or this computer. Only ever read.

The computer signs in to a NAS, not this app: the user opens the share once in Finder, File Explorer or the Linux file
manager, which keeps the password, and then chooses the folder here. What differs between the three is finding a share's
address, and connecting it again when it is not there:
- Mac: shares are folders in /Volumes, gone when not connected. "mount volume" connects one with the Keychain's password.
- Windows: \\\\server\\share always works as a folder, and Windows signs in by itself with the password it saved. A drive
  letter may be there and not connected, so the share behind it is kept too.
- Linux: the file manager's shares are folders under gvfs, and "gio mount" connects one with the keyring's password. A
  share the system mounts (fstab) is a plain folder, and the system's to connect."""
import os
import re
import socket
import subprocess
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Callable
from urllib.parse import quote, unquote, urlsplit

from . import ssh_source
from .sources import FULL_FILES, LOGS_FILES, SourceError, incomplete_marker

_SEGMENT = re.compile(r"^(?P<route>[0-9a-f]{8}--[0-9a-f]{10})--(?P<seg>\d+)$")
_DEVICE = re.compile(r"^[0-9a-f]{16}$")
ANSWER_S = 15  # a share whose server has gone can hold a program for minutes; longer than this counts as not there
CONNECT_S = 20
_MOUNT = re.compile(r"^(?P<what>//\S+) on (?P<where>.+) \((?:smbfs|afpfs)\b")


@dataclass
class Folder:
  """[path] as the user chose it. On a share also its [address], and the way to the folder [inside] it, to connect it
  again; a Mac may then put it somewhere else."""
  path: str
  address: str | None = None
  inside: str = ""

  @staticmethod
  def chosen(text: str) -> "Folder":
    path = str(Path(text.strip()).expanduser())
    if sys.platform == "win32":
      return Folder(path, *_windows_share(path))
    if sys.platform.startswith("linux"):
      return Folder(path, *_gvfs_share(path))
    return Folder(path, *_mac_share(path, _mounts()))

  def saved(self) -> dict:
    return {"path": self.path, "address": self.address, "inside": self.inside}


# ---- what differs between the systems ----

def _mounts(listing: str | None = None) -> dict[str, str]:
  """Mac: where each connected share is -> its address, with the user's name as Finder connected it; never a password"""
  if listing is None:
    try:
      listing = subprocess.run(["/sbin/mount"], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
      return {}
  found = {}
  for line in listing.splitlines():
    if m := _MOUNT.match(line):
      found[m["where"]] = ("afp:" if "(afpfs" in line else "smb:") + m["what"]
  return found


def _mac_share(path: str, mounts: dict[str, str]) -> tuple[str | None, str]:
  for where, address in mounts.items():
    if path == where or path.startswith(where + "/"):
      return address, path[len(where) + 1:]
  return None, ""


def _gvfs_share(path: str) -> tuple[str | None, str]:
  """Linux: /run/user/1000/gvfs/smb-share:server=nas,share=drives,user=me/sub -> ("smb://me@nas/drives", "sub")"""
  m = re.match(r"^.*/(?:\.gvfs|gvfs)/smb-share:(?P<parts>[^/]+)(?:/(?P<inside>.*))?$", path)
  if not m:
    return None, ""
  parts = dict(p.split("=", 1) for p in m["parts"].split(",") if "=" in p)
  if "server" not in parts or "share" not in parts:
    return None, ""
  user = f"{quote(unquote(parts['user']))}@" if "user" in parts else ""
  return f"smb://{user}{parts['server']}/{quote(unquote(parts['share']))}", m["inside"] or ""


def _windows_share(path: str) -> tuple[str | None, str]:
  """Windows: the share behind a drive letter; a path that starts with the share needs nothing else"""
  m = re.match(r"^(?P<drive>[A-Za-z]:)[\\/]*(?P<inside>.*)$", path)
  share = _drive_share(m["drive"]) if m else None
  return (share, m["inside"]) if share else (None, "")


def _drive_share(drive: str) -> str | None:
  import ctypes
  from ctypes import wintypes
  size = wintypes.DWORD(1024)
  name = ctypes.create_unicode_buffer(size.value)
  return name.value if ctypes.WinDLL("mpr").WNetGetConnectionW(drive, name, ctypes.byref(size)) == 0 else None


def _where_now(folder: Folder) -> list[str]:
  """the places the folder may be, the chosen one first"""
  places = [folder.path]
  if folder.address is not None and sys.platform == "win32":
    places.append(f"{folder.address}\\{folder.inside}".rstrip("\\"))
  elif folder.address is not None and sys.platform == "darwin":
    places += [str(Path(where) / folder.inside) for where, address in _mounts().items() if address == folder.address]
  return list(dict.fromkeys(places))


def _server_answers(address: str) -> bool:
  """Asked before connecting a share, so that away from home nothing waits for it and no system message appears. A Mac
  may name a server as it found it ("nas._smb._tcp.local"); that is its ".local" name on the network."""
  parts = urlsplit(address)
  host = re.sub(r"\._(smb|afpovertcp)\._tcp\.local\.?$", ".local", unquote(parts.hostname or ""))
  port = parts.port or (548 if parts.scheme == "afp" else 445)
  try:
    socket.create_connection((host, port), timeout=2).close()
    return True
  except socket.gaierror:
    found = None if "." in host else _windows_name(host)
  except (OSError, UnicodeError):
    return False
  if found is None:
    return False
  try:
    socket.create_connection((found, port), timeout=2).close()
    return True
  except OSError:
    return False


def _windows_name(host: str) -> str | None:
  """the address of a NAS known only by its old-style Windows (NetBIOS) name, such as "ls210d9b6". Finder and the Linux
  file managers find those, but the usual lookup of names does not."""
  command = ["/usr/bin/smbutil", "lookup", host] if sys.platform == "darwin" else ["nmblookup", host]
  try:
    said = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=5).stdout
  except (OSError, subprocess.TimeoutExpired):
    return None
  answer = (re.search(r"^IP address of .*: ([\d.]+)$", said, re.M) if sys.platform == "darwin"
            else re.search(r"^([\d.]+) \S+<00>", said, re.M))
  return answer[1] if answer else None


def connect(address: str) -> bool:
  """Have the system connect a share with the password it keeps. It may put its own sign-in window up if it has none."""
  if sys.platform == "win32" or not _server_answers(address):
    return False  # Windows connects by itself when the folder is opened
  if sys.platform == "darwin":
    command = ["osascript", "-e", "on run a", "-e", "mount volume (item 1 of a)", "-e", "end run", address]
  else:
    command = ["gio", "mount", address]
  try:
    return subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, timeout=CONNECT_S).returncode == 0
  except (OSError, subprocess.TimeoutExpired):
    return False


def how_to_connect() -> str:
  if sys.platform == "win32":
    return "Open it in File Explorer first, and sign in with Remember my credentials ticked if it asks"
  if sys.platform == "darwin":
    return "Connect to it in Finder first (Go, Connect to Server), and keep the password in the keychain if it asks"
  return "Open it in the file manager first, and choose to remember the password if it asks"


def may_be_a_share(folder: Folder) -> bool:
  """for a folder that is not there: whether it could be on a NAS that is not connected, so [how_to_connect] is worth
  saying. A share that is not connected often has no address to go by, only a place where shares go."""
  if folder.address:
    return True
  if sys.platform == "win32":  # a drive letter that is not there; on one that is, the folder itself is missing
    drive = os.path.splitdrive(folder.path)[0]
    return bool(drive) and not os.path.exists(drive + os.sep)
  return folder.path.startswith("/Volumes/" if sys.platform == "darwin" else ("/mnt/", "/media/", "/run/", "/net/"))


# ---- reading ----

def _within(seconds: float, work: Callable[[], object]):
  """[work]'s result, or TimeoutError: reading a share that has gone cannot be stopped, only left behind"""
  box: dict = {}

  def run() -> None:
    try:
      box["result"] = work()
    except BaseException as e:
      box["error"] = e

  t = threading.Thread(target=run, daemon=True)
  t.start()
  t.join(seconds)
  if t.is_alive():
    raise TimeoutError("it did not answer")
  if "error" in box:
    raise box["error"]
  return box["result"]


def find_segments(root: str) -> dict[str, dict[int, str]]:
  """route -> segment -> its folder. [root] may be the folder that holds the segments (realdata on the comma), or up to
  two above it: the device's folder, or the archive's own. Nothing else is searched, as a NAS can hold a lot."""
  found: dict[str, dict[int, str]] = {}

  def look(folder: str, deeper: int) -> None:
    names = os.listdir(folder)
    here = False
    for name in names:
      if m := _SEGMENT.match(name):
        here = True
        found.setdefault(m["route"], {}).setdefault(int(m["seg"]), os.path.join(folder, name))
    if not here and deeper:
      for name in sorted(names):
        if name == "realdata" or _DEVICE.match(name):
          try:
            look(os.path.join(folder, name), deeper - 1)
          except NotADirectoryError:
            pass

  look(root, 2)
  return found


class ArchiveSource:
  name = "archive"

  def __init__(self, folders: list[Folder]):
    self.folders = folders
    self.problems: list[str] = []  # the folders the last look could not read, in words for the window
    self._refused: set[str] = set()  # shares that would not connect; not tried again until the user asks
    self._found: dict[str, dict[int, list[str]]] = {}  # route -> segment -> its folders, as of the last look
    self._described: dict[str, tuple[dict, dict | None]] = {}  # route -> what was found, and what [listing] says of it

  def available(self) -> bool:
    return bool(self.folders)

  def look_in(self, folder: Folder, again: bool = False) -> dict[str, dict[int, str]]:
    """What is in one folder, connecting its share if need be. [again]: the user asked, so a share that refused before
    is tried once more. Raises SourceError."""
    def first_there() -> dict[str, dict[int, str]]:
      problem: OSError = FileNotFoundError("it is not there")
      for place in _where_now(folder):
        try:
          return find_segments(place)
        except OSError as e:
          problem = e
      raise problem

    try:
      return _within(ANSWER_S, first_there)
    except OSError as first:  # TimeoutError is one too
      problem, address = first, folder.address
      if address is not None and (again or address not in self._refused):
        if connect(address):
          self._refused.discard(address)
          try:
            return _within(ANSWER_S, first_there)
          except OSError as later:
            problem = later
        elif _server_answers(address):  # it is there but did not let us in; away from home it may work next time
          self._refused.add(address)
      raise SourceError(f"the archive folder {folder.path} cannot be read: {problem.strerror or problem}")

  def _look(self) -> dict[str, dict[int, list[str]]]:
    """All folders together: one may hold the logs of a drive and another its full video. They are read side by side, so
    one that does not answer costs its own wait only."""
    results: list = [None] * len(self.folders)

    def one(i: int, folder: Folder) -> None:
      try:
        results[i] = self.look_in(folder)
      except SourceError as e:
        results[i] = str(e)

    threads = [threading.Thread(target=one, args=(i, f), daemon=True) for i, f in enumerate(self.folders)]
    for t in threads:
      t.start()
    for t in threads:
      t.join()
    self.problems = [r for r in results if isinstance(r, str)]
    found: dict[str, dict[int, list[str]]] = {}
    for r in results:
      if isinstance(r, dict):
        for route, segments in r.items():
          for seg, place in segments.items():
            found.setdefault(route, {}).setdefault(seg, []).append(place)
    self._found = found
    if self.problems and not found:
      raise SourceError("; ".join(self.problems))
    return found

  def routes(self) -> dict[str, list[int]]:
    return {route: info["segments"] for route, info in self.listing().items()}

  def listing(self) -> dict[str, dict]:
    """route -> {segments, start_ms, detail}, the last two from the first segment's files: the start from when its small
    log was written, as the comma's own list does it, None where that is not believable. Segments at the start with no
    log are left out, as an empty folder is what is left when the comma deleted a drive while it was being copied."""
    from concurrent.futures import ThreadPoolExecutor
    found = self._look() if self.folders else {}

    def describe(route: str) -> dict | None:
      segments = found[route]
      known = self._described.get(route)
      if known is None or known[0] != segments:
        known = self._described[route] = (segments, first_with_log(segments))
      return known[1]

    def first_with_log(segments: dict[int, list[str]]) -> dict | None:
      for first in sorted(segments):
        if (info := at(segments, first)) is not None:
          return info
      return None  # only video, say because the folder with the logs was not added: nothing can play without a log

    def at(segments: dict[int, list[str]], first: int) -> dict | None:
      files: dict[str, float] = {}
      for place in segments[first]:
        try:
          with os.scandir(place) as entries:
            files.update({e.name: e.stat().st_mtime for e in entries if e.name not in files})
        except OSError:
          pass
      if "qlog.zst" not in files:
        return None
      start = round(files["qlog.zst"] * 1000) - (first + 1) * ssh_source._SEGMENT_MS
      detail = "full" if all(n in files for n in FULL_FILES) else "logs" if all(n in files for n in LOGS_FILES) else "quick"
      return {"segments": [s for s in sorted(segments) if s >= first], "start_ms": start if start >= ssh_source._CLOCK_SET_MS else None, "detail": detail}

    with ThreadPoolExecutor(8) as pool:
      described = dict(zip(found, pool.map(describe, found)))
    return {route: info for route, info in described.items() if info is not None}

  def _file(self, route: str, segment: int, name: str) -> Path | None:
    for place in self._found.get(route, {}).get(segment, []):
      if (f := Path(place) / name).is_file():
        return f
    return None

  def _files(self, route: str, segments: list[int], names: tuple[str, ...]) -> dict[tuple[int, str], tuple[Path, int]]:
    """(segment, name) -> (file, size) for those the archive has"""
    if route not in self._found:
      self._look()

    def read() -> dict[tuple[int, str], tuple[Path, int]]:
      return {(s, n): (f, f.stat().st_size) for s in segments for n in names if (f := self._file(route, s, n)) is not None}
    try:
      return _within(ANSWER_S + len(segments), read)
    except OSError as e:
      raise SourceError(f"the archive cannot be read: {e.strerror or e}")

  def missing(self, route: str, segments: list[int], names: tuple[str, ...]) -> list[str]:
    have = self._files(route, segments, names)
    return [n for n in names if any((s, n) not in have for s in segments)]

  def sizes(self, route: str, segments: list[int], names: tuple[str, ...]) -> dict[tuple[int, str], int]:
    return {item: size for item, (_, size) in self._files(route, segments, names).items()}

  def sample(self, route: str, segment: int, name: str, size: int, got: Callable[[int], None], stop: threading.Event) -> None:
    """read the first [size] bytes of a file and throw them away, telling [got] as they come: see fastest.compare"""
    file = self._file(route, segment, name)
    if file is None:
      raise SourceError(f"the archive does not have {name}")
    with open(file, "rb", buffering=0) as f:
      while size > 0 and not stop.is_set() and (chunk := f.read(min(size, 1 << 18))):
        size -= len(chunk)
        got(len(chunk))

  def fetch(self, route: str, segments: list[int], names: tuple[str, ...], cache: Path,
            progress: Callable[[int, int], None] | None = None) -> None:
    """Copy to this computer. [progress] is told, about once a second, how many bytes have come out of how many in all.
    Whatever it raises (the job was cancelled) stops the copy: whole files stay, and the one part-way is dropped."""
    have = self._files(route, segments, names)
    gone = [n for n in names if any((s, n) not in have for s in segments)]
    if gone:
      raise SourceError(f"the archive does not have {', '.join(gone)} for all of this range")

    def here(item: tuple[int, str]) -> bool:
      """whole already; one shorter than the archive's is not, as from an archive that was still being copied to"""
      f = cache / route / str(item[0]) / item[1]
      return f.exists() and not incomplete_marker(f).exists() and f.stat().st_size >= have[item][1]

    wanted = [(s, n) for s in segments for n in names if not here((s, n))]
    total, done, last = sum(have[i][1] for i in wanted), 0, 0.0

    def report(force: bool = False) -> None:
      nonlocal last
      if progress is not None and (force or time.monotonic() - last >= 1):
        last = time.monotonic()
        progress(done, total)

    report(force=True)
    for seg, name in wanted:
      file, size = have[(seg, name)]
      dest = cache / route / str(seg) / name
      dest.parent.mkdir(parents=True, exist_ok=True)
      part = dest.with_name(dest.name + ".part")
      copied = 0
      try:
        with open(file, "rb") as source, open(part, "wb") as f:
          while chunk := source.read(1 << 20):
            f.write(chunk)
            copied += len(chunk)
            done += len(chunk)
            report()
        if copied < size:
          raise OSError("the file ended early")
      except OSError as e:
        part.unlink(missing_ok=True)
        raise SourceError(f"could not copy {name} of segment {seg} from the archive: {e.strerror or e}")
      except BaseException:  # cancelled
        part.unlink(missing_ok=True)
        raise
      part.replace(dest)
      incomplete_marker(dest).unlink(missing_ok=True)
    report(force=True)
