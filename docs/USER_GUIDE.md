# GeoRivView user guide

GeoRivView was called OPRivView until November 2026. Only the name has changed: an update keeps your
settings.

GeoRivView shows your comma device's driving screen live on an Android phone, tablet or car head
unit, including the EV Play box that puts Android on a Rivian's center screen. You see the road
camera with the openpilot / sunnypilot overlay on top: the planned path, lane lines, lead car,
speeds, alerts and the status of steering and cruise control.

It only watches. Nothing you do in GeoRivView changes how the car drives or any setting on the comma.

This guide covers version 0.1.2-rivian.12.

## What you need

- **A comma device** (comma 3X or comma four) running a build that streams to GeoRivView, with
  streaming turned on. [AdventurePilot](https://github.com/AdventurePilotDev/AdventurePilot)
  (branch `dev`) does; see
  [Turning on streaming on the comma](#turning-on-streaming-on-the-comma). Other openpilot and
  sunnypilot builds work if their streaming service runs while driving; see the README. Some
  readouts, such as lane centering, need AdventurePilot.
- **An Android device** running Android 7.0 or later: a phone, a tablet, a head unit, or the
  EV Play Max in a Rivian.
- **One network for both.** The comma and the Android device must be on the same Wi-Fi network.
  See [Connecting](#connecting).

## Turning on streaming on the comma

On AdventurePilot, streaming is off until you turn it on.

**On a comma 3X:** open **Settings**, then **Developer**. Turn on **Show Advanced Controls** if it is
not already on, then turn on **opview Screen Streaming**.

**On a comma four:** open **developer** in settings and turn on **opview streaming**.

It takes effect the next time the car is turned on. If the switch is not there after an update,
reboot the comma: a new setting only appears after a full restart.

While this is on, anyone on the same network can watch the stream. There is no login, so use a
network you trust, such as your own hotspot.

The comma also ignores anything sent to it over the stream while this is on, so a viewer can only
read. Remote joystick control through comma Connect does not work while it is on.

## Installing

Download the newest `GeoRivView-<version>.apk` from
[Geomglot/opview releases](https://github.com/Geomglot/opview/releases). Releases are marked
"Pre-release"; that is normal.

### On a phone or tablet
1. Open the releases page in the phone's browser and tap the `.apk` file under **Assets**.
2. Open the downloaded file. Android asks you to allow installs from your browser the first time:
   allow it, go back, and tap **Install**.

### On the EV Play
> **EV Play warning: never set a password on the EV Play while installing GeoRivView.** If anything on
> the EV Play asks you to set a password, PIN or screen lock, do not do it. Back out instead. A password
> makes the EV Play unreachable, and getting it back takes a tricky recovery process. If it happens,
> contact EV Play support at alex@evplay.net for recovery instructions.

The EV Play Max is an Android computer, so GeoRivView installs on it like any Android app. Either:
- open the releases page in the EV Play's web browser and download the `.apk` there, or
- download the `.apk` on a computer, copy it to a USB thumb drive, plug the drive into the EV Play
  and open the file with its file manager.

Then allow installs from that app when Android asks, and tap **Install**. The menu names on the
EV Play may differ slightly from a phone's.

### Updating
GeoRivView checks for new releases itself: open **Settings** (press and hold anywhere on the
driving screen) and look under **GeoRivView updates**. Tap to download, then confirm Android's
install prompt. Your settings are kept.

If you cancel Android's install prompt by mistake, just tap **Update** again: the app reuses the
file it already downloaded (after checking it is complete and undamaged) instead of downloading it
again. This works from version 0.1.2-rivian.6 on.

You can also install a newer `.apk` over the old one by hand. Every release is signed with the same
key, so it installs as an update with no need to uninstall first.

## Connecting

Put the comma and the Android device on one Wi-Fi network. Common ways:
- **The Rivian's own hotspot,** if it is turned on: join it from both the comma and the EV Play (or
  phone).
- **The comma's hotspot:** on the comma, turn on tethering (Settings, Network, Advanced). Join that network from
  the phone or the EV Play.
- **A phone hotspot:** turn on your phone's hotspot and join it from both the comma and the EV Play.
- **Home Wi-Fi**, for trying things out in the driveway.

Make sure streaming is turned on (see
[Turning on streaming on the comma](#turning-on-streaming-on-the-comma)), then open GeoRivView. It
finds the comma on the network by itself and shows what it is doing on the
**Connecting** screen, along with the installed version. The Rivian hotspot gives the comma a new
address on most drives, so alongside the usual search the app checks every address on the network it
is on, counting up from the low numbers the Rivian hands out. It takes a few seconds at most, and
either way it connects without your help. When the comma starts driving (the car is
on), the camera picture and overlay appear.

If it cannot find the comma, open **Settings**, tap **Change** next to **Comma device**, and type the
comma's IP address (shown on the comma under Settings, Network, Advanced). The app remembers it and
uses it whenever it is on that network; on any other network it searches as usual. On the Rivian
hotspot, where the address changes, a typed address goes stale, so clear it afterward (tap **Change**,
empty the box and tap **Save**).

The connection repairs itself: if the picture or data stalls, GeoRivView rebuilds the stream on its
own, and it reconnects after the network drops or you switch apps.

## Using it

| To do this | Do this |
|---|---|
| Open settings | Press and hold anywhere on the driving screen |
| Switch between Classic and Detailed | Tap the button that names the other view, or swipe sideways |
| Change the bottom bar | In Classic, tap the bottom center of the screen |
| Choose what the screen shows | Settings, **Choose parts** |
| Switch the clock between 12 and 24 hour time | Tap the clock |

A swipe that starts right at the edge of the screen is left to Android (for its Back gesture). Start
a little way in.

After a swipe or a tap on the bottom bar, the new choice's name shows briefly in the middle of the
screen.

## The two views

Both show the road camera, the path and lane lines, alerts, and a colored border for the driving state.

### Classic
The comma 3X's own screen: set speed and current speed, the speed limit sign and the Speed Limit Assist badge, road
name, steering wheel, turn signals, curve slowing badges, the driver's face, the lead car's figures, the developer
figures, the acceleration bar, alerts, and a clock. Each part follows the setting on the comma, unless you choose
otherwise here.

Some of these need a comma version that sends them. On an older one they stay hidden.

### Detailed
The comma's screen in small, with the driving data in cards around it:
- **Steering:** target and actual angle with a graph, rate, torque command, driver torque, lateral acceleration, friction
  and acceleration factor, and the lane centering readout when it is on.
- **Speed limit:** the limit, the speed Speed Limit Assist is holding and what it is doing, where the limit comes from, the
  offset, and the next limit when one is coming up.
- **Longitudinal:** who controls the speed (**Model** or **Legacy (Chill)**), commanded and actual acceleration with a
  graph, throttle and brake, and driving personality.
- **Lead:** distance, gap, closing speed, lead speed, time to impact, and a second lead car.
- **Driver & road:** face, attention and monitoring, the two lane lines, how confident the driving model is, and road curvature.
- **Along the bottom:** the driving model in use (marked **BIG** when the big model is driving), the road name, the
  comma's health and the clock.

Messages along the bottom show on the small camera picture, so they do not hide the cards. Warnings that fill the
screen, which includes every red one, still cover all of it.

### Choosing what shows
In **Settings**, press **Choose parts**. It opens a picture of the comma's screen: tap a part to show or hide it in this
app, whatever the comma's own setting. A dot marks what differs from the comma, and **Reset to the comma** puts all of
it back. Nothing changes on the comma itself. Alerts always show.

### Light blue set speed
On comma branches with the **Use Legacy (Chill) Speed Control** setting, the set speed number turns light
blue in both views while that setting is on, as it does on the comma: cruise then holds the set speed and
slows only for a lead car, not for what the driving model sees. A switch made while driving (a tap on
the MAX box) shows within about half a second, live and in a replay.

## The bottom bar

The space at the bottom center can show one of four things, the same in both views:

| Choice | Shows |
|---|---|
| **Torque** | How hard openpilot is steering, as an arc that fills left or right |
| **Lane centering** | What lane centering is doing (below) |
| **Auto** | Lane centering while it is turned on in the comma's settings, otherwise Torque |
| **Off** | Nothing |

Change it in **Settings** under **Bottom bar**, or in Classic tap the bottom center of the screen to step
through the choices. It starts at Off. This is the app's own choice: the comma 3X has its own, and a tap on
one does not change the other.

### Lane centering
Lane centering is a feature of AdventurePilot that nudges the car back toward the middle of the
lane. It is explained in the
[AdventurePilot guide](https://github.com/AdventurePilotDev/AdventurePilot/blob/instructions/lane-centering.md). It must be turned on in the comma's settings for anything to show here. It only
shows while openpilot is steering.

- **The bar** fills from the center toward the side the car is being pushed.
- **The figures** show how hard it is pushing (in m/s2, meters per second squared, with an arrow for the direction) and how far
  the car is from the center of the lane (in cm, or inches when the comma is set to imperial units).
  When it is not correcting, a word shows instead: "centered", "clear of line" in One-Line Mode,
  or "no lines".
- **Colors:**

| Color | Meaning |
|---|---|
| Mint | Centering between two lane lines |
| Light blue | One-Line Mode: only one lane line is visible, and "one line" shows instead of the distance |
| Amber | A hard push, or One-Line Mode pushing as hard as it is allowed to (routine on town streets) |
| Red | Centering between two lines wanted to push harder than it is allowed to, mostly in bends. A few short flashes an hour are normal |
| Gray | Paused: no lane lines to center on ("no lines") |
| Dim white | Holding: nothing to correct |

Where it appears:
- **Classic:** a panel at the bottom of the screen, with the figures over a straight bar. While an
  alert shows, it moves up above the alert.
- **Detailed:** the same on the small camera picture, plus a **Centering** line in the Steering card.

## Settings

Press and hold anywhere on the driving screen.

| Setting | What it does |
|---|---|
| **View** | Classic or Detailed. Same as the button and swiping |
| **Bottom bar** | Torque, Lane centering, Auto or Off, for both views |
| **Speed limit** | Auto (shown once the comma knows the limit), Always, or Off. Both views |
| **Brightness** | Auto follows the device's own setting; a level set here applies while GeoRivView is open |
| **Comma device** | The comma's address, found automatically or entered by hand with **Change** |
| **Screen parts** | **Choose parts** opens a picture of the comma's screen to choose from. See [Choosing what shows](#choosing-what-shows) |
| **Clock** | 12 hr or 24 hr time for the clock shown in both views. Tapping the clock does the same |
| **Picture-in-picture** | On: when you leave GeoRivView, a small floating view stays on screen (where the device supports it) |
| **GeoRivView updates** | Checks for, downloads and installs new releases |

The installed version is shown at the bottom of the settings, next to **Share connection log**.

### Connection log
If the picture or the data stalls, **Share connection log** saves a log to Downloads and opens Android's share menu,
so you can send it with a report. It has the Wi-Fi signal, how much video and data arrived, and how busy the app
was. It holds no positions and no network names.

## Picture-in-picture
With **Picture-in-picture** on, going to the Home screen or opening another app shrinks GeoRivView to
a small floating window with the essentials. Tap it to return to full screen. Not every head unit
supports this; where it doesn't, the switch has no effect.

## Troubleshooting

| Problem | Try |
|---|---|
| Stuck on "searching for comma device" | Check both are on the same Wi-Fi network, and that streaming is turned on and the car has been started since; enter the comma's IP address under **Comma device** |
| Connected but no picture | The picture only appears while the comma is driving (car on). Wait a few seconds after starting the car |
| Picture freezes | It should recover on its own within a few seconds; if not, leave the app and come back |
| No lane centering readout | Turn lane centering on in the comma's settings; it shows only while openpilot is steering. The comma needs AdventurePilot |
| No opview switch on the comma | Turn on **Show Advanced Controls** first, then reboot if it is still missing. On AdventurePilot it needs `dev` |
| Update won't install | Uninstall only if the old app came from somewhere other than Geomglot's releases (a different signing key) |
| Swipe doesn't change the view | Start the swipe a little way in from the edge, or use the button |
| The picture is less sharp at first | Normal. The app starts with a light picture and asks for a better one while the data arrives on time. On a good link that takes about 20 seconds |
| Something the comma shows is missing | The comma may run an older version that does not send it. In **Choose parts**, check that it is not turned off |

## Credits

GeoRivView builds on:
- [comma.ai openpilot](https://github.com/commaai/openpilot), whose driving screen it reproduces.
- [eFiniLan/opview](https://github.com/eFiniLan/opview), the original Flutter app.
- [Gerrylum/opview](https://github.com/gerrylum/opview): the settings
  menu, swiping between views, brightness control, picture-in-picture, in-app updates, signed
  release builds, and the OPRivView name and the icon's design.
- [RiView](https://github.com/gerrylum/RiView) by Gerrylum and contributors: the cards in Detailed and the picture for
  choosing screen parts.
- Geomglot: sunnypilot support, MADS colors, lane centering and the bottom bar, the Rivian
  releases, and the GeoRivView name.
- [AdventurePilot](https://github.com/AdventurePilotDev/AdventurePilot), which carries the comma side
  of the stream on `dev`. Its guide to setting this up is
  [OPRivView](https://github.com/AdventurePilotDev/AdventurePilot/blob/instructions/oprivview.md).
