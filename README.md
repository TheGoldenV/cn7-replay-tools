# CN7 Replay Tools: comma four telemetry and radar, on top of the video

Tools I built to see what my comma four and my 2021 Hyundai Elantra (CN7, EU) are actually doing,
frame by frame, over the dashcam footage. Two projects live here:

1. **CN7 Overlay Studio** burns a telemetry overlay onto comma footage: who is driving (openpilot or
   my right foot), pedals, brake pressure, steering torque, g-forces, lead distance.
2. **CN7 Radar Replay** draws the car's own front radar tracks onto the video. That radar list isn't
   decoded anywhere else (see the [opendbc PR](https://github.com/sunnypilot/opendbc/pull/541)).

## Wall

| | |
|---|---|
| ![Telemetry overlay](docs/overlay.gif) | ![Radar tracks on video](docs/radar-tracks.gif) |
| **Overlay**: openpilot is accelerating (green path, `OP-ACCEL`). Bars show the real pedal and brake pressure decoded from raw CAN. | **Radar**: every box is a track from the CN7 front radar on bus 1, with class, ID and distance. Top-down view on the right. |
| ![Overlay still](docs/overlay-still.jpg) | ![Truck classified by the radar](docs/radar-truck.jpg) |
| Full-resolution frame from the wide road camera (1344×760). | The radar classifies object #32 as a **truck** at 12.7 m. The camera agrees. |
| ![3D boxes](docs/radar-3d-boxes.jpg) | |
| Radar tracks drawn as 3D boxes using openpilot's own camera calibration from the log. | |

## CN7 Overlay Studio

A [Processing 4](https://processing.org/) sketch in [`CN7_Overlay/`](CN7_Overlay/). Load an rlog from
comma connect, load the matching video, click the signals you want, drag them where you want them and
export an MP4. The full manual is [`CN7_Overlay/README.txt`](CN7_Overlay/README.txt).

How it works:

- [`tools/rlog_to_telemetry.py`](CN7_Overlay/tools/rlog_to_telemetry.py) parses the rlog (zstd capnp,
  with **sunnypilot's** schema, because sunnypilot uses custom slots that upstream reads as
  `customReserved*`) and decodes the raw CAN with opendbc's Hyundai DBC. It writes a CSV with
  138 channels, one row per video frame. Frames line up exactly through `roadEncodeIdx.segmentId`, so
  there's no manual syncing and no drift.
- The analog pedals aren't in `carState` on this port (only `gasPressed`/`brakePressed` are), so they
  come from raw CAN: accelerator `EMS12.PV_AV_CAN`, brake pressure `ESP12.CYL_PRES`, accelerations and
  yaw rate from `ESP12`. Cross-check: the accelerator reads exactly 0.00 % on every frame where
  `gasPressed` is false.
- "Who is driving" comes from `selfdriveStateSP.mads` (steering) and from `carControl` with the pedal
  channels (longitudinal): `OP-ACCEL`, `OP-BRAKE`, `DRIVER-GAS`, `DRIVER-BRAKE` and so on.
- Three overlay styles: plain stats, instruments (a steering wheel with torque arcs for openpilot,
  the EPS and the driver), and a 3D rebuild of the scene from the model's lane lines and path.

Setup: Processing 4 with the Video library, ffmpeg, and Python with `pip install -r
CN7_Overlay/tools/requirements.txt`. The sketch's SETUP button checks all three. An example layout is in
[`layouts/`](layouts/).

## CN7 Radar Replay

[`radar-viewer/index.html`](radar-viewer/index.html) is a single page that loads two small libraries (fzstd, mux.js) from a CDN. Open it in a browser,
drop in one or more `rlog`/`rlog.zst` segments and a clip, and it shows:

- the radar's 10 track slots (bus 1, 0x238–0x255) in a top-down view and projected onto the video,
  coloured by class (car, truck, pedestrian), with object ID, speed and heading;
- the camera's own lead for comparison;
- distance over time, synced to the clip.

Everything is parsed in the browser: zstd, Cap'n Proto (a small hand-written reader) and MPEG-TS. The
page ships with one sample segment, so it works with no files. The projection uses the calibration in
the log (`liveCalibration`) and the comma four's camera intrinsics.

The decode itself (signal layout, scaling and how each signal was validated) is in sunnypilot/opendbc
[PR #541](https://github.com/sunnypilot/opendbc/pull/541).

## Notes

- Built and tested on one car: 2021 Hyundai Elantra CN7 (EU) with a comma four on sunnypilot
  `release-mici`. Other Hyundai/Kia CAN cars should mostly work for the overlay. The radar decode is CN7-specific.
- The capnp schemas come from sunnypilot/openpilot and the DBC from opendbc. Both are MIT licensed.
  The instrument style is inspired by op-replay-clipper's telemetry sidebar.
- No GPS data is included in this repo.

MIT licensed.
