"""Which is quicker right now for a drive that both have: the comma on this network, or the archive folders.

Neither always is. A comma on the desk can beat a NAS, and one in the driveway, or reached over a VPN, can be many times
slower. So both are read from for a moment, the same part of the same file, and the quicker one does the copy."""
import threading
import time
from typing import Callable

SAMPLE = 8_000_000  # how much is read from each: a second or so at a NAS's usual speed
SMALL = 3 * SAMPLE  # a fetch smaller than this is over sooner than it takes to compare
GRACE_S = 2.0  # how long the other gets once one is done: opening a connection to the comma alone takes about a second
LIMIT_S = 20.0  # when neither gets there, as with a NAS whose disks are starting up and a comma that is far away
REMEMBER_S = 600


class _Runner:
  def __init__(self, source):
    self.source = source
    self.first: tuple[float, int] | None = None  # when the first bytes came, and how many
    self.last = 0.0
    self.bytes = 0
    self.over = False  # has read all there was to read, or failed
    self.failed = False

  def got(self, n: int) -> None:
    self.last = time.monotonic()
    self.bytes += n
    if self.first is None:
      self.first = (self.last, n)

  def speed(self, now: float) -> float:
    """bytes a second since the first came, so that the time it took to connect does not count"""
    if self.failed or self.first is None:
      return 0.0
    since, n = self.first
    return (self.bytes - n) / max((self.last if self.over else now) - since, 0.001)


def compare(a, b, route: str, segment: int, name: str, size: int, waiting: Callable[[], None] = lambda: None):
  """The quicker of two sources, or None when neither could be read. [waiting] is called a few times a second; whatever
  it raises (the job was cancelled) ends the comparison."""
  stop, changed = threading.Event(), threading.Event()
  runners = [_Runner(a), _Runner(b)]

  def run(r: _Runner) -> None:
    try:
      r.source.sample(route, segment, name, min(size, SAMPLE), r.got, stop)
      r.failed = r.bytes < min(size, SAMPLE)
    except Exception:  # whatever is wrong with it, the other one is used
      r.failed = True
    r.over = True
    changed.set()

  began = time.monotonic()
  done_at = None
  try:
    for r in runners:
      threading.Thread(target=run, args=(r,), daemon=True).start()
    while not all(r.over for r in runners):
      now = time.monotonic()
      if done_at is None and any(r.over and not r.failed for r in runners):
        done_at = now
      if now - began >= LIMIT_S or (done_at is not None and now - done_at >= GRACE_S):
        break
      waiting()
      changed.wait(0.2)
      changed.clear()
    now = time.monotonic()
    speeds = [r.speed(now) for r in runners]
  finally:
    stop.set()
  best = max(range(2), key=lambda i: speeds[i])
  if speeds[best] > 0:
    return runners[best].source
  # too small a file to have a speed: whichever was read at all
  return next((r.source for r in runners if r.over and not r.failed), None)


class Fastest:
  """Remembers the answer for a while, so that a preview and the render after it do not both compare."""

  def __init__(self, clock: Callable[[], float] = time.monotonic):
    self._clock = clock
    self._last: tuple[tuple, float, object] | None = None

  @staticmethod
  def _which(device, archive) -> tuple:
    return device.host, tuple(f.path for f in archive.folders)  # another address or folder is another question

  def recent(self, device, archive):
    if self._last is None:
      return None
    which, at, winner = self._last
    return winner if which == self._which(device, archive) and self._clock() - at < REMEMBER_S else None

  def forget(self) -> None:
    self._last = None

  def pick(self, device, archive, route: str, sizes: dict[tuple[int, str], int], progress: Callable[[str], None]):
    """(the one to copy [sizes] from, whether it is known to be the quicker)"""
    winner = self.recent(device, archive)
    if winner is None and sum(sizes.values()) >= SMALL:
      (segment, name), size = max(sizes.items(), key=lambda item: item[1])
      winner = compare(device, archive, route, segment, name, size,
                       lambda: progress("checking whether the comma or the archive is faster"))
      if winner is not None:
        self._last = (self._which(device, archive), self._clock(), winner)
    return (archive, False) if winner is None else (winner, True)
