#!/usr/bin/env python3
"""
rlog_to_telemetry.py — turn a comma.ai / openpilot / sunnypilot rlog segment into a
video-frame-aligned telemetry CSV for dashcam overlays.

    python3 rlog_to_telemetry.py <segment--rlog.zst> [-o outdir]

Writes <route>--<seg>-telemetry.csv (and .json), one row per road-camera frame.
Row N is frame N of that segment's video — alignment comes from the log's own
EncodeIndex messages, so nothing has to be synced by hand.

The capnp schema and the DBC ship alongside this script in schema/ and dbc/, so
the only thing to install is:  pip install pycapnp zstandard cantools

WHAT IS CAR-SPECIFIC AND WHAT ISN'T
  Everything from carState / carControl / selfdriveState / radarState / GPS is
  car-agnostic — it works on any car openpilot supports.
  The analog accelerator %, brake pressure and ESP yaw/accel come from decoding
  raw CAN, which IS car-specific. CAN_MAPS below holds one entry per brand; a car
  whose brand isn't listed simply gets the car-agnostic columns and a note.
  To add a brand: drop its opendbc DBC in dbc/ and add an entry to CAN_MAPS.
"""
import argparse, bisect, collections, csv as _csv, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))


def die(msg, hint=""):
    print("ERROR: " + msg, file=sys.stderr)
    if hint:
        print(hint, file=sys.stderr)
    sys.exit(2)


PIP_NAME = {"capnp": "pycapnp", "zstandard": "zstandard", "cantools": "cantools"}
try:
    import capnp
    import zstandard
except ImportError as e:
    die("MISSING_PACKAGES — Python can't import '%s' (pip name: %s). "
        "Run:  pip install pycapnp zstandard cantools"
        % (e.name, PIP_NAME.get(e.name, e.name)))
try:
    import cantools
except ImportError:
    cantools = None

capnp.remove_import_hook()


def find_schema(sub, marker):
    """schema next to the script wins; env vars and the dev checkout are fallbacks."""
    cands = [os.environ.get("CEREAL_DIR" if sub == "cereal" else "CAR_CAPNP_DIR"),
             os.path.join(HERE, "schema", sub),
             "/tmp/sp/openpilot/cereal" if sub == "cereal" else "/tmp/odbc/opendbc/car"]
    for c in cands:
        if c and os.path.exists(os.path.join(c, marker)):
            return c
    die("can't find %s — expected %s" % (marker, os.path.join(HERE, "schema", sub, marker)))


CEREAL = find_schema("cereal", "log.capnp")
CAR = find_schema("car", "car.capnp")
log_capnp = capnp.load(os.path.join(CEREAL, "log.capnp"), imports=[CEREAL, CAR])

# --------------------------------------------------------------- CAN decoding --
# address -> (message name, {DBC signal: output column})
CAN_MAPS = {
    "hyundai": {
        "dbc": "hyundai_can_generated.dbc",
        "bus": 0,
        "messages": {
            809:  ("EMS12",     {"PV_AV_CAN": "pedalPct", "TPS": "throttlePct", "BRAKE_ACT": "brakeSwitch"}),
            544:  ("ESP12",     {"CYL_PRES": "brakeBar", "LAT_ACCEL": "latAccelCar",
                                 "LONG_ACCEL": "longAccelCar", "YAW_RATE": "yawRateCar"}),
            688:  ("SAS11",     {"SAS_Angle": "sasAngle", "SAS_Speed": "sasSpeed"}),
            1265: ("CLU11",     {"CF_Clu_Vanz": "clusterKph"}),
            902:  ("WHL_SPD11", {"WHL_SPD_FL": "whlFL", "WHL_SPD_FR": "whlFR",
                                 "WHL_SPD_RL": "whlRL", "WHL_SPD_RR": "whlRR"}),
            916:  ("TCS13",     {"BrakeLight": "brakeLightCan", "ACC_REQ": "accReqCan",
                                 "DriverOverride": "driverOverrideCan"}),
            871:  ("LVR12",     {"CF_Lvr_Gear": "gearCan"}),
            1056: ("SCC11",     {"MainMode_ACC": "sccMainMode", "VSetDis": "sccSetSpeed"}),
            1057: ("SCC12",     {"ACCMode": "sccMode", "aReqValue": "sccAReq"}),
        },
    },
}
ALL_CAN_ADDRS = set()
for _m in CAN_MAPS.values():
    ALL_CAN_ADDRS |= set(_m["messages"].keys())


def cf(d, key, default=0.0):
    """cantools returns NamedSignalValue for enum signals; coerce anything to float."""
    v = d.get(key, default)
    try:
        return float(v)
    except (TypeError, ValueError):
        return float(getattr(v, "value", default))


def g(obj, *path, default=None):
    cur = obj
    for p in path:
        try:
            cur = getattr(cur, p)
        except Exception:
            return default
    return cur


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("rlog", help="segment rlog (.zst, .bz2 or raw)")
    ap.add_argument("-o", "--outdir", default=".")
    ap.add_argument("--fps", type=float, default=20.0)
    ap.add_argument("--dbc", default=None, help="override the DBC used for raw-CAN decoding")
    ap.add_argument("--no-can", action="store_true", help="skip raw-CAN decoding entirely")
    ap.add_argument("--camera", default="narrowRoad",
                    choices=["narrowRoad", "wideRoad", "qNarrowRoad", "road", "cabin", "driver"],
                    help="which camera's frame timing to align to")
    args = ap.parse_args()

    if not os.path.exists(args.rlog):
        die("no such file: " + args.rlog)
    os.makedirs(args.outdir, exist_ok=True)

    # ---- decompress if needed -------------------------------------------------
    # connect's files aren't consistently suffixed, so sniff the magic bytes and
    # only fall back to the extension
    with open(args.rlog, "rb") as fh:
        magic = fh.read(4)
    raw = args.rlog
    if magic[:4] == b"\x28\xb5\x2f\xfd":
        print("decompressing (zstd)...", flush=True)
        tmp = os.path.join(args.outdir, ".rlog.tmp")
        with open(raw, "rb") as fi, open(tmp, "wb") as fo:
            zstandard.ZstdDecompressor().copy_stream(fi, fo)
        raw = tmp
    elif magic[:3] == b"BZh":
        import bz2
        print("decompressing (bz2)...", flush=True)
        tmp = os.path.join(args.outdir, ".rlog.tmp")
        with bz2.open(args.rlog, "rb") as fi, open(tmp, "wb") as fo:
            while True:
                b = fi.read(1 << 20)
                if not b:
                    break
                fo.write(b)
        raw = tmp
    elif raw.endswith(".zst"):
        print("decompressing...", flush=True)
        tmp = os.path.join(args.outdir, ".rlog.tmp")
        with open(raw, "rb") as fi, open(tmp, "wb") as fo:
            zstandard.ZstdDecompressor().copy_stream(fi, fo)
        raw = tmp
    elif raw.endswith(".bz2"):
        import bz2
        print("decompressing...", flush=True)
        tmp = os.path.join(args.outdir, ".rlog.tmp")
        with bz2.open(args.rlog, "rb") as fi, open(tmp, "wb") as fo:
            while True:
                b = fi.read(1 << 20)
                if not b:
                    break
                fo.write(b)
        raw = tmp

    base = os.path.basename(args.rlog)
    m = re.search(r"([0-9a-f]{16})[_|]([0-9a-f]{8}--[0-9a-f]+)--(\d+)--rlog", base)
    stem = "%s_%s--%s" % (m.group(1), m.group(2), m.group(3)) if m else \
           re.sub(r"[^A-Za-z0-9_.-]", "_", base).replace("--rlog", "").replace(".zst", "") or "segment"

    enc_key = {"narrowRoad": "narrowRoadEncodeIdx", "wideRoad": "wideRoadEncodeIdx",
               "qNarrowRoad": "qNarrowRoadEncodeIdx", "road": "roadEncodeIdx",
               "cabin": "cabinEncodeIdx", "driver": "driverEncodeIdx"}[args.camera]
    fallback_enc = ["narrowRoadEncodeIdx", "roadEncodeIdx", "wideRoadEncodeIdx", "qNarrowRoadEncodeIdx"]

    series = collections.defaultdict(list)
    scene = []                      # (mono, per-frame 3D geometry from modelV2)
    frames_by_cam = collections.defaultdict(list)
    can_raw = []                    # (mono, address, bytes) for addresses we might decode
    events_log = []
    car_params = None
    n = 0

    print("reading log...", flush=True)
    with open(raw, "rb") as f:
        for evt in log_capnp.Event.read_multiple(f, traversal_limit_in_words=2**32, nesting_limit=256):
            n += 1
            if n % 20000 == 0:
                print("  %d messages" % n, flush=True)
            w = evt.which()
            t = evt.logMonoTime

            if w.endswith("EncodeIdx"):
                e = getattr(evt, w)
                frames_by_cam[w].append((int(e.segmentId), int(e.timestampEof), int(e.frameId)))

            elif w == "can" and not args.no_can:
                for c in evt.can:
                    if c.address in ALL_CAN_ADDRS and c.src == 0:
                        can_raw.append((t, c.address, bytes(c.dat)))

            elif w == "carState":
                cs = evt.carState
                ws = cs.wheelSpeeds
                series["carState"].append((t, dict(
                    vEgo=cs.vEgo, vEgoCluster=cs.vEgoCluster, vEgoRaw=cs.vEgoRaw, aEgo=cs.aEgo,
                    yawRate=cs.yawRate, standstill=cs.standstill,
                    gas=g(cs, "deprecated", "gas", default=0.0), gasPressed=cs.gasPressed,
                    brake=g(cs, "deprecated", "brake", default=0.0), brakePressed=cs.brakePressed,
                    regenBraking=cs.regenBraking, parkingBrake=cs.parkingBrake,
                    steeringAngleDeg=cs.steeringAngleDeg, steeringRateDeg=cs.steeringRateDeg,
                    steeringTorque=cs.steeringTorque, steeringTorqueEps=cs.steeringTorqueEps,
                    steeringPressed=cs.steeringPressed,
                    cruiseEnabled=cs.cruiseState.enabled, cruiseAvailable=cs.cruiseState.available,
                    cruiseSpeed=cs.cruiseState.speed, cruiseSpeedCluster=cs.cruiseState.speedCluster,
                    cruiseStandstill=cs.cruiseState.standstill,
                    vCruise=cs.vCruise, vCruiseCluster=cs.vCruiseCluster,
                    gear=str(cs.gearShifter), leftBlinker=cs.leftBlinker, rightBlinker=cs.rightBlinker,
                    doorOpen=cs.doorOpen, seatbeltUnlatched=cs.seatbeltUnlatched,
                    leftBlindspot=cs.leftBlindspot, rightBlindspot=cs.rightBlindspot,
                    espDisabled=cs.espDisabled, espActive=cs.espActive,
                    stockAeb=cs.stockAeb, stockFcw=cs.stockFcw,
                    fuelGauge=cs.fuelGauge, charging=cs.charging,
                    wsFL=ws.fl, wsFR=ws.fr, wsRL=ws.rl, wsRR=ws.rr,
                )))

            elif w == "carControl":
                cc = evt.carControl
                a = cc.actuators
                series["carControl"].append((t, dict(
                    ccEnabled=cc.enabled, latActive=cc.latActive, longActive=cc.longActive,
                    cmdAccel=a.accel, cmdGas=g(a, "gas", default=0.0), cmdBrake=g(a, "brake", default=0.0),
                    cmdSteeringAngleDeg=g(a, "steeringAngleDeg", default=0.0),
                    cmdCurvature=g(a, "curvature", default=0.0),
                    cmdTorque=g(a, "torque", default=0.0),
                    longControlState=str(g(a, "longControlState", default="")),
                )))

            elif w == "carOutput":
                ao = evt.carOutput.actuatorsOutput
                series["carOutput"].append((t, dict(
                    outAccel=ao.accel, outGas=g(ao, "gas", default=0.0), outBrake=g(ao, "brake", default=0.0),
                    outSteeringAngleDeg=g(ao, "steeringAngleDeg", default=0.0),
                    outTorque=g(ao, "torque", default=0.0),
                )))

            elif w == "selfdriveState":
                s = evt.selfdriveState
                series["selfdriveState"].append((t, dict(
                    enabled=s.enabled, active=s.active, engageable=s.engageable,
                    state=str(s.state), alertText1=s.alertText1, alertText2=s.alertText2,
                    alertStatus=str(s.alertStatus),
                    experimentalMode=s.experimentalMode, personality=str(s.personality),
                )))

            elif w in ("selfdriveStateSP", "customReserved0"):
                sp = getattr(evt, w)
                mads = g(sp, "mads")
                if mads is not None:
                    series["madsState"].append((t, dict(
                        madsState=str(g(mads, "state", default="")),
                        madsEnabled=bool(g(mads, "enabled", default=False)),
                        madsActive=bool(g(mads, "active", default=False)),
                        madsAvailable=bool(g(mads, "available", default=False)),
                    )))

            elif w == "modelV2":
                # everything a 3D scene needs: lane lines, road edges, the
                # predicted path and the model's lead hypotheses, all in car
                # coordinates (x forward, y left, z up), metres
                m2 = evt.modelV2
                lanes, edges = [], []
                for ll in m2.laneLines:
                    lanes.append((list(ll.x), list(ll.y)))
                for re_ in m2.roadEdges:
                    edges.append((list(re_.x), list(re_.y)))
                leads = []
                for ld in m2.leadsV3:
                    leads.append((float(ld.x[0]), float(ld.y[0]), float(ld.v[0]), float(ld.prob)))
                scene.append((t, dict(
                    lanes=lanes, laneProbs=[float(p) for p in m2.laneLineProbs],
                    edges=edges,
                    path=(list(m2.position.x), list(m2.position.y), list(m2.position.z)),
                    leads=leads,
                )))

            elif w == "controlsState":
                c = evt.controlsState
                series["controlsState"].append((t, dict(
                    curvature=g(c, "curvature", default=0.0),
                    desiredCurvature=g(c, "desiredCurvature", default=0.0),
                    lateralControlType=str(c.lateralControlState.which()) if hasattr(c, "lateralControlState") else "",
                )))

            elif w == "radarState":
                r = evt.radarState
                l1, l2 = r.leadOne, r.leadTwo
                series["radarState"].append((t, dict(
                    leadPresent=bool(g(l1, "present", default=False)),
                    leadDRel=g(l1, "dRel", default=0.0), leadVRel=g(l1, "vRel", default=0.0),
                    leadYRel=g(l1, "yRel", default=0.0),
                    leadVLead=g(l1, "vLead", default=0.0), leadAccel=g(l1, "aLeadK", default=0.0),
                    leadProb=g(l1, "modelProb", default=0.0), leadIsRadar=bool(g(l1, "radar", default=False)),
                    lead2Present=bool(g(l2, "present", default=False)), lead2DRel=g(l2, "dRel", default=0.0),
                )))

            elif w == "gpsLocationExternal":
                p = evt.gpsLocationExternal
                series["gps"].append((t, dict(
                    lat=p.latitude, lon=p.longitude, alt=p.altitude,
                    gpsSpeed=p.speed, bearingDeg=p.bearingDeg,
                    gpsAccuracy=g(p, "horizontalAccuracy", default=0.0),
                    satCount=g(p, "satelliteCount", default=0),
                )))

            elif w == "deviceState":
                d = evt.deviceState
                temps = list(g(d, "cpuTempC", default=[0.0]) or [0.0])
                series["deviceState"].append((t, dict(
                    cpuTemp=max(temps) if temps else 0.0,
                    memUsed=g(d, "memoryUsagePercent", default=0),
                    freeSpace=g(d, "freeSpacePercent", default=0.0),
                )))

            elif w == "onroadEvents":
                names = [str(e.name) for e in evt.onroadEvents]
                if names:
                    events_log.append((t, names))

            elif w == "carParams":
                cp = evt.carParams
                car_params = dict(
                    carFingerprint=str(cp.carFingerprint),
                    brand=str(g(cp, "brand", default=g(cp, "carName", default=""))),
                    mass=cp.mass, wheelbase=cp.wheelbase, steerRatio=cp.steerRatio,
                    openpilotLongitudinalControl=cp.openpilotLongitudinalControl,
                    radarUnavailable=g(cp, "radarUnavailable", default=False),
                )

    # ---- pick the camera track ------------------------------------------------
    frames = frames_by_cam.get(enc_key, [])
    if not frames:
        for k in fallback_enc:
            if frames_by_cam.get(k):
                frames = frames_by_cam[k]
                print("note: no %s in this log, aligning to %s instead" % (enc_key, k))
                break
    if not frames:
        die("no camera EncodeIndex messages in this log — can't align to video frames",
            "Found message types: " + ", ".join(sorted(frames_by_cam)) or "(none)")
    frames.sort()

    # ---- decode raw CAN now that we know the brand ----------------------------
    brand = (car_params or {}).get("brand", "").lower()
    can_note = ""
    if args.no_can or not can_raw:
        can_note = "raw-CAN decoding skipped"
    elif cantools is None:
        can_note = "cantools not installed — analog pedals and ESP channels unavailable"
    elif brand not in CAN_MAPS and not args.dbc:
        can_note = ("no CAN map for brand '%s' — openpilot-level signals only. "
                    "Add one to CAN_MAPS in this script to get analog pedals for that car." % (brand or "unknown"))
    else:
        cmap = CAN_MAPS.get(brand, CAN_MAPS["hyundai"])
        dbc_path = args.dbc or os.path.join(HERE, "dbc", cmap["dbc"])
        if not os.path.exists(dbc_path):
            can_note = "DBC not found at %s — openpilot-level signals only" % dbc_path
        else:
            print("decoding raw CAN with %s" % os.path.basename(dbc_path), flush=True)
            db = cantools.database.load_file(dbc_path, strict=False)
            latest = {}
            bad = 0
            for t, addr, data in can_raw:
                entry = cmap["messages"].get(addr)
                if not entry:
                    continue
                try:
                    d = db.decode_message(addr, data)
                except Exception:
                    bad += 1
                    continue
                for sig, col in entry[1].items():
                    if sig in d:
                        latest[col] = cf(d, sig)
                if latest:
                    series["can"].append((t, dict(latest)))
            can_note = "decoded %d CAN frames (%d undecodable)" % (len(series["can"]), bad)

    # ---- resample everything onto the video frames ----------------------------
    idx_of = {k: [t for t, _ in v] for k, v in series.items()}

    def sample(key, mono):
        ts = idx_of.get(key)
        if not ts:
            return {}
        i = bisect.bisect_right(ts, mono) - 1
        return series[key][max(i, 0)][1]

    rows = []
    t_first = frames[0][1]
    for segment_id, t_eof, frame_id in frames:
        row = {"frame": segment_id, "t": round((t_eof - t_first) / 1e9, 4), "frameId": frame_id}
        for key in ("carState", "carControl", "carOutput", "selfdriveState", "madsState",
                    "controlsState", "radarState", "gps", "deviceState", "can"):
            row.update(sample(key, t_eof))

        v = row.get("vEgo", 0.0) or 0.0
        row["speedKph"] = v * 3.6
        row["speedMph"] = v * 2.2369362920544
        row["speedClusterKph"] = (row.get("vEgoCluster", 0.0) or 0.0) * 3.6
        row["setSpeedKph"] = row.get("vCruiseCluster", 0.0) or 0.0
        row["accelG"] = (row["longAccelCar"] if "longAccelCar" in row else (row.get("aEgo", 0.0) or 0.0)) / 9.81
        row["lateralG"] = (row["latAccelCar"] if "latAccelCar" in row
                           else v * (row.get("yawRate", 0.0) or 0.0)) / 9.81
        # openpilot's wanted vs achieved lateral acceleration, from curvature.
        # openpilot's curvature is positive-LEFT while this car's steering angle
        # and all three torque channels are positive-RIGHT (verified against the
        # log: angle vs curvature r=-0.99, angle vs applied torque r=+0.62), so
        # negate to keep one convention everywhere: POSITIVE = RIGHT.
        row["desLatAccel"] = -v * v * (row.get("desiredCurvature", 0.0) or 0.0)
        row["actLatAccel"] = -v * v * (row.get("curvature", 0.0) or 0.0)
        if "pedalPct" in row:
            row["driverGasPctCan"] = row["pedalPct"]
        if "brakeBar" in row:
            row["driverBrakePctCan"] = min(100.0, row["brakeBar"] / 30.0 * 100.0)
        cmd = row.get("cmdAccel", 0.0) or 0.0
        row["opAccelCmd"] = max(cmd, 0.0)
        row["opBrakeCmd"] = max(-cmd, 0.0)
        eng = bool(row.get("enabled"))
        row["engaged"] = eng
        row["whoDrivesLong"] = ("DRIVER-BRAKE" if row.get("brakePressed") else
                                "DRIVER-GAS" if row.get("gasPressed") else
                                "OP-BRAKE" if (eng and cmd < -0.1) else
                                "OP-ACCEL" if (eng and cmd > 0.1) else
                                "OP-HOLD" if eng else "MANUAL")
        row["steerSource"] = ("DRIVER" if row.get("steeringPressed") else
                              "OPENPILOT" if row.get("latActive") else "MANUAL")
        rows.append(row)

    # the first frames can predate the first sample of a slow CAN message, which
    # would leave holes the readouts render as NaN — backfill from the first known
    if rows:
        allkeys = set()
        for r in rows:
            allkeys.update(r.keys())
        for k in allkeys:
            first = None
            for r in rows:
                if k in r:
                    first = r[k]
                    break
            if first is None:
                continue
            for r in rows:
                if k not in r:
                    r[k] = first
                else:
                    break

    ev_by_frame = collections.defaultdict(list)
    ftimes = [f[1] for f in frames]
    for t, names in events_log:
        i = min(max(bisect.bisect_left(ftimes, t), 0), len(frames) - 1)
        for nm in names:
            if nm not in ev_by_frame[frames[i][0]]:
                ev_by_frame[frames[i][0]].append(nm)
    for r in rows:
        r["events"] = ev_by_frame.get(r["frame"], [])

    # ---- write ---------------------------------------------------------------
    cpath = os.path.join(args.outdir, stem + "-telemetry.csv")
    jpath = os.path.join(args.outdir, stem + "-telemetry.json")
    meta = {"segment": stem, "fps": args.fps, "frames": len(rows),
            "duration_s": rows[-1]["t"] if rows else 0, "camera": args.camera,
            "carParams": car_params, "canNote": can_note}

    cols = []
    for r in rows:
        for k in r:
            if k != "events" and k not in cols:
                cols.append(k)
    with open(cpath, "w", newline="", encoding="utf-8") as f:
        wtr = _csv.DictWriter(f, fieldnames=cols + ["events"], extrasaction="ignore")
        wtr.writeheader()
        for r in rows:
            rr = {k: r.get(k, "") for k in cols}
            rr["events"] = "|".join(r["events"])
            wtr.writerow(rr)
    with open(jpath, "w", encoding="utf-8") as f:
        json.dump({"meta": meta, "rows": rows}, f, separators=(",", ":"))

    # ---- 3D scene track ----------------------------------------------------
    scene_note = "no modelV2 in this log"
    if scene:
        import struct
        NP, NL, NE, ND = 33, 4, 2, 3          # points, lanes, edges, leads

        def fit(seq, n):
            seq = list(seq)
            if len(seq) >= n:
                return seq[:n]
            return seq + [seq[-1] if seq else 0.0] * (n - len(seq))

        st_idx = [t for t, _ in scene]
        spath = os.path.join(args.outdir, stem + "-scene.bin")
        with open(spath, "wb") as sf:
            sf.write(b"CN7S")
            sf.write(struct.pack("<6i", 1, len(frames), NP, NL, NE, ND))
            for _, t_eof, _ in frames:
                i = bisect.bisect_right(st_idx, t_eof) - 1
                d = scene[max(i, 0)][1]
                out = []
                for li in range(NL):
                    xs, ys = d["lanes"][li] if li < len(d["lanes"]) else ([], [])
                    out += fit(xs, NP) + fit(ys, NP)
                out += fit(d["laneProbs"], NL)
                for ei in range(NE):
                    xs, ys = d["edges"][ei] if ei < len(d["edges"]) else ([], [])
                    out += fit(xs, NP) + fit(ys, NP)
                px, py, pz = d["path"]
                out += fit(px, NP) + fit(py, NP) + fit(pz, NP)
                for di in range(ND):
                    lx, ly, lv, lp = d["leads"][di] if di < len(d["leads"]) else (0.0, 0.0, 0.0, 0.0)
                    out += [lx, ly, lv, lp]
                sf.write(struct.pack("<%df" % len(out), *out))
        scene_note = "scene track: %d frames, %.1f MB" % (len(frames), os.path.getsize(spath) / 1e6)

    tmp = os.path.join(args.outdir, ".rlog.tmp")
    if os.path.exists(tmp):
        os.remove(tmp)

    print("car: %s (%s)" % ((car_params or {}).get("carFingerprint", "unknown"), brand or "unknown brand"))
    print(can_note)
    print(scene_note)
    print("OK %d frames, %.1fs" % (len(rows), meta["duration_s"]))
    print("CSV " + os.path.abspath(cpath))


if __name__ == "__main__":
    main()
