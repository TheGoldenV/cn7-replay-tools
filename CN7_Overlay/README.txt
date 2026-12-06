CN7 Overlay Studio — Processing sketch
=====================================

Put comma four telemetry on top of your dashcam footage: load the rlog, load the
video, tick the signals you want, drag them where you want them, export an MP4.


SETUP (once)
------------
1. Processing 4 → Sketch → Import Library → Manage Libraries…
   install "Video | GStreamer-based video library". Restart Processing.

2. Everything else lives behind the SETUP button in the toolbar:

     ffmpeg     needed to load .hevc footage and to export. If it isn't on PATH,
                click Locate and point at ffmpeg.exe — it's remembered in
                settings.json. No ffmpeg yet? gyan.dev/ffmpeg/builds →
                "essentials" zip → unzip anywhere → bin\ffmpeg.exe
     Python     needed to convert rlogs. Locate python.exe if it isn't on PATH.
     Packages   click Install and it runs
                    pip install pycapnp zstandard cantools
                for you. Check reports what's actually importable.

   The panel opens by itself when something it needs turns out to be missing.

   If pip fails building pycapnp, you're probably on a very new Python — 3.11 or
   3.12 have prebuilt wheels and need no compiler.

The capnp schema and the Hyundai DBC ship inside tools/ — nothing else to fetch.


LOADING FILES
-------------
Load rlog / CSV   Point it at the file you downloaded from connect:
                      <dongle>_<route>--<segment>--rlog
                  .zst, .bz2 or no extension at all — it sniffs the format. The
                  sketch runs tools/rlog_to_telemetry.py on it and loads the
                  result. Converted CSVs land in telemetry/ and are reused, so a
                  segment only ever converts once. An already-converted
                  *-telemetry.csv can be picked directly too.

                  Conversion takes 1-3 minutes for a 60s segment — the log has
                  ~107,000 messages and every CAN frame gets decoded.

Load video        fcamera.hevc (narrow), ecamera.hevc (wide), qcamera.ts or any
                  mp4. Raw .hevc has no container and no framerate, which is what
                  GStreamer chokes on, so those get remuxed into mp4 first
                  (-c copy at 20fps — no re-encode, no quality loss). If the
                  preview still won't decode, an H.264 copy is made for preview
                  only; export always composites onto the lossless remux.
                  Remuxes are cached in proxy/.

Whichever camera you load, the telemetry is aligned to the narrow camera by
default. For the wide camera, convert with:
    python tools/rlog_to_telemetry.py <rlog> -o telemetry --camera wideRoad


THREE TABS
----------
The left panel has a Stats tab, a Visualisation tab and a 3D tab. They are three
independent overlays — only the active one draws and only the active one
exports. All three are kept in the same layout file, so one save holds them all.

Stats          plain text readouts, placed wherever you drag them.

Visualisation  instrument-style graphics, borrowed from op-replay-clipper's
               telemetry sidebar but overlaid on the footage rather than beside
               it, so the output stays the video's own size.

                 Steering wheel   rotates with the real steering angle and is
                                  ringed by three torque arcs — openpilot's
                                  target (blue, outer), what actually reached the
                                  EPS (green, middle), and your own hands (amber,
                                  inner). Each arc starts at twelve o'clock; a
                                  full arc is 42% of the circle. The wheel is blue
                                  under openpilot, amber when you override, grey
                                  when nothing is steering.

                                  DIRECTION: on this car positive is RIGHT, for
                                  the steering angle and for all three torque
                                  channels, so the arcs sweep clockwise for right
                                  and anticlockwise for left. Small L and R marks
                                  either side of twelve say so on the graphic.
                                  Verified from the log: with hands on, driver
                                  torque tracks the angle at r=+0.50; with
                                  openpilot steering, applied torque tracks the
                                  angle at r=+0.62 and the rate of angle change
                                  at r=+0.47; target tracks applied at r=+0.93.

                                  The driver arc is faded while your hands are
                                  off, because that channel still reads about 50
                                  units of road feedback hands-off and would
                                  otherwise draw as if you were pushing.
                 Row              label left, signed value right
                 Bar              horizontal gauge with its own range
                 Tile             compact label-over-value block
                 Chip             state pill, coloured by what it says

               Pick the shape with the ADD SIGNALS AS buttons, then click any
               signal to add it in that shape. New ones stack down a column on
               the right automatically and can be dragged anywhere afterwards.
               Bar ranges are set in the inspector (lo-/lo+/hi-/hi+).


3D
--
The drive, rebuilt as a scene you can fly around. Everything in it comes out of
the log; nothing is invented.

  Road            the model's four lane lines, faded by how sure it was, its two
                  road edges drawn as a low kerb, and a grid that scrolls at the
                  speed the car was actually doing.
  Model path      openpilot's own predicted path, 100 m of it, coloured by who
                  was driving and tinted red while you were braking and green
                  while you were accelerating.
  OP wants        a band on openpilot's desired curvature — where it was asking
                  the car to go.
  Wheels aim      a band on the arc your front wheels were actually describing,
                  from the steering angle through the steering ratio and
                  wheelbase. When the two bands separate, openpilot was asking
                  for something the wheels were not doing.
  Your car        steered front wheels, brake lights on the brake signal, and
                  indicators that flash on the real blinker — corner lamps plus
                  chevrons on the road, so the direction reads from any camera.
  Lead cars       the model's lead hypotheses, placed at their real distance and
                  offset, the strongest solid and the others ghosted, tagged
                  with distance and closing speed. Without a scene track the
                  radar/lead columns still put one car out there.

  Raw video       the footage itself, floating in the scene. Raw means raw —
                  the camera as shot, with none of the Stats or Visualisation
                  readouts on it. Those belong to their own tabs and are not
                  carried in here.
  Camera          Low · Chase · Cockpit · Top · Side, or drag the scene to orbit
                  and use the wheel to zoom.
  Backdrop        on, the scene is opaque and exports as a finished picture.
                  Off, everything outside the graphics is transparent, so an
                  export over Video lays the path and the cars onto the footage.
                  Turn Ground off too for that — otherwise the road surface
                  covers the video.
  Mirror L↔R      flips the whole world, the same argument-settler as the
                  inverse checkboxes but for the scene.
  HUD             the signal list still works: click a signal and it lands on
                  top of the 3D scene as a row, bar, tile or chip.

The lane lines and the predicted path come from a -scene.bin written next to the
CSV by the converter. CSVs converted before this existed have no scene track —
the tab says so and falls back to the ground, your car, the two arcs and the
lead. Re-convert the rlog and the road comes with it.

WHICH WAY IS WHICH, IN 3D
-------------------------
openpilot's model frame is x forward, y LEFT, z DOWN. That was settled against
this log, not assumed: the predicted path, the lane centre and the road-edge
centre all bend toward negative y when the wheel goes right (r = -0.78, -0.56
and -0.57 against steering angle; +0.88 against openpilot's own curvature, which
is positive-left). The vertical was checked against GPS altitude.

The frame's origin is the road-facing camera. Lead distance in the CSV is
measured 1.52 m further forward — openpilot's RADAR_TO_CAMERA — which is why the
car is drawn with its front bumper at x = +1.52.


THE RAW VIDEO INSET
-------------------
+ Raw video inset, in the 3D panel, drops the footage into the scene as a
picture-in-picture.

  move            drag it
  scale           corner handle, or the wheel while it is selected
  zoom            shift + wheel, or the inspector's zoom - / zoom + — this zooms
                  into the picture rather than resizing the box, so you can crop
                  to the road and drop the bonnet and the sky
  pan             shift + drag inside it, once it is zoomed in
  reset           the inspector's reset button puts the zoom back to the full
                  frame

It follows playback and scrubbing like everything else, and the readouts you
place stay on top of it rather than hiding behind it.

On export it is frame-exact without decoding anything twice. The overlay PNGs
are rendered from the telemetry alone, so instead of drawing the footage the
inset punches a genuinely transparent hole in the PNG, and ffmpeg lays the
cropped, scaled video into that hole underneath — same crop, same position, same
size as the preview. Audio from the footage is carried through even on a black,
green or blue background.


INVERTING A SIGNAL
------------------
Every numeric signal in the left panel has a small arrow on its right. Click it
and the row opens with one option: inverse data. Tick it and that channel is
negated — the live value in the list, the readouts on the frame, bar fills, and
the wheel's torque arcs. The row shows an INVERTED badge so you can't forget.

It is there so a direction argument can be settled by looking rather than by
reasoning: put the signal on screen, scrub to a moment where you know what the
car did, and flip it until the overlay agrees with your memory of the road.

INVERSIONS ARE PER TAB. Ticking a signal in Visualisation does not touch 3D, and
the layout file keeps three separate lists (invertedStats, invertedVisualisation,
invertedScene3d). A layout written before this change has one list, and it is
applied to all three tabs on load.

Per tab, because the two tabs are not equally good at answering the question. In
3D the steered front wheels and the yellow arc are drawn against the model's own
lane lines and predicted path, and nothing in that geometry is affected by any
inversion — so a wrong sign there shows up immediately as wheels that disagree
with the road. Over the footage there is nothing to compare a small wheel graphic
against, and the same error is nearly invisible. If the two tabs want opposite
settings, believe the 3D one.


CONTROLS
--------
Left panel     click a signal to put it on the frame (click again to remove)
               click the arrow at its right to open the inverse data option
               mouse wheel scrolls; live values update as you scrub
On the frame   drag to move · corner handle or mouse wheel to resize
               arrow keys nudge · Delete removes · click empty space to deselect
Inspector      A- / A+ size · label on/off · plate = dark backing for legibility
               colour "auto" = green when openpilot is driving, amber when it's
               your right foot, red when you're braking
In 3D          drag the scene to orbit · wheel to zoom · camera buttons reset
Video inset    drag to move · corner or wheel to scale
               shift-wheel zooms the picture · shift-drag pans it
Transport      space play/pause · , and . step a frame
               the scrub bar is tinted by who was driving across the segment
Save layout    opens a save dialog — keep one layout per camera or per look
s              quick-save to layout.json in the sketch folder, no dialog
e              open the export window


EXPORT
------
The Export video button opens a window where you choose:

  Composite over   Video   — burned onto the footage, audio copied through
                   Black / Green / Blue — flat background, for keying the
                   readouts over other footage in an editor. No video needed.
  Save to          a normal Windows save dialog
  ffmpeg           shown here, with a Locate button if it wasn't found
  delete frames    whether to bin the intermediate PNGs once the mp4 is written

It renders a transparent overlay PNG per frame at full resolution into
export/<segment>/, then ffmpeg composites and encodes (h264_nvenc if your card
has it, else libx264) to wherever you chose.

Overlays are rendered from the telemetry alone — no video decoding — so the
result is frame-exact even if preview playback stutters. 1200 frames at
1928x1208 is roughly 200 MB of intermediate PNGs, cleaned up automatically
unless you turn that off.

If an export fails, the exact argument list is printed to the console one entry
per line, and the whole command is written to last_ffmpeg_command.txt in the
sketch folder — paste that into a terminal to see ffmpeg's own error, or send it
on. Setup → Test reports which ffmpeg build is actually being used.

Note for non-English Windows: Processing formats numbers using the system
locale, so on a Romanian or German machine 20 becomes "20,00" and ffmpeg cannot
parse it as a framerate. Every number that goes into a command line is now
formatted with a dot regardless of locale.

The 3D tab exports the same way: the scene is rendered into an OpenGL buffer at
full video resolution and the HUD is drawn on top of it, one PNG per frame, then
ffmpeg encodes. With Backdrop on, pick the Black background — the scene is
already opaque.

The sketch now opens in P3D. That is what lets the 3D tab render offscreen. If
the sketch will not start at all on a machine with old graphics drivers, change
size(1480, 940, P3D) back to size(1480, 940) in CN7_Overlay.pde — the Stats and
Visualisation tabs work exactly as before, and only the 3D tab is lost.

Two Processing warnings on Windows are harmless and can be ignored:
  "display count needs to be implemented for non-AWT"
  "AWT disabled, displayWidth/displayHeight will be 0"


OTHER CARS
----------
The sketch itself is car-agnostic: it builds the signal list from whatever
columns the CSV has, so any openpilot log works and you simply see fewer signals
on a car that logs less.

Two layers behind it:

  Car-agnostic — everything from carState, carControl, selfdriveState,
  radarState and GPS. Speed, steering angle and rate, driver torque, engagement,
  cruise state, gear, blinkers, blindspots, lead distance and closing speed,
  alerts, position. These work on any car openpilot supports, any fork.

  Car-specific — the analog accelerator %, brake pressure in bar, and the ESP
  yaw/lateral/longitudinal accel. Those are decoded out of raw CAN frames, and
  every manufacturer uses different message IDs and scaling. tools/ ships a
  verified Hyundai/Kia map. On a car from another brand the converter says so and
  gives you the car-agnostic columns only — it does not invent values.

  To add a brand: put its opendbc DBC in tools/dbc/ and add an entry to CAN_MAPS
  at the top of tools/rlog_to_telemetry.py — address → {DBC signal: column name}.

STEERING RATE HAS NO SIGN ON THIS CAR
-------------------------------------
carState.steeringRateDeg never goes negative in a whole segment — it is a
magnitude, straight off SAS11.SAS_Speed, which is unsigned. It says how fast the
wheel is moving, never which way. If you want a signed rate, difference the
steering angle between frames.

ONE DIRECTION CONVENTION
------------------------
Everything directional in the overlay is POSITIVE = RIGHT: steering angle, all
three torque channels, yaw rate, lateral accel, and the DES LAT / ACT LAT rows.

That last pair needs a flip to get there. They are derived from openpilot's
curvature, and openpilot's curvature is positive-LEFT — it runs opposite to this
car's steering angle (r = -0.99 across a whole segment). The converter negates
them so the whole panel reads one way. If you ever compare against raw
`curvature` or `desiredCurvature` columns, those keep openpilot's own sign.

CSVs converted before this change have the old sign — re-convert them.

MADS state comes from sunnypilot's custom log messages. On stock openpilot those
columns are simply absent; everything else is unaffected.
