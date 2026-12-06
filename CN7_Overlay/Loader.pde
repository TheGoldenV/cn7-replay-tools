/* File loading.

   Telemetry: you pick the rlog you downloaded from connect (…--rlog.zst) and
   this runs tools/rlog_to_telemetry.py on it, then loads the CSV it produces.
   An already-converted CSV can be picked directly too.

   Video: comma's .hevc files are a raw elementary stream with no container and
   no framerate, which GStreamer often refuses. So .hevc/.ts get remuxed into mp4
   first (-c copy, no quality loss, correct 20fps timestamps). If that still
   won't decode in the preview, an H.264 proxy is transcoded for preview only —
   export always composites onto the lossless remux.                            */

boolean busy = false;
String busyMsg = "";
String pendingCsv = null;         // handed back to the main thread
String pendingPreview = null;
String pendingSrc = null;         // the file the user actually picked
String videoExport = null;        // lossless source used by the exporter
int videoLoadedAt = 0;            // for the "did it decode?" timeout
boolean proxyTried = false;
boolean pendingSetup = false;

// ------------------------------------------------------------ file pickers --
void pickTelemetry() {
  selectInput("Segment rlog (…--rlog.zst) or an already-converted telemetry CSV",
              "telemetryPicked");
}
void pickVideo() {
  selectInput("Segment video (fcamera.hevc, ecamera.hevc, qcamera.ts, mp4)", "videoPicked");
}
void pickLayout() {
  selectInput("layout.json", "layoutPicked");
}

void telemetryPicked(File f) {
  if (f == null) return;
  String p = f.getAbsolutePath();
  String low = p.toLowerCase();
  if (low.endsWith(".csv")) { loadTelemetry(p); return; }
  if (low.endsWith(".json")) { toast("That's a JSON — pick the rlog or the -telemetry.csv"); return; }
  if (busy) { toast("Still working on the last one"); return; }
  pendingSrc = p;
  if (findPythonExe() == null) {
    toast("Python not found on PATH — point me at python.exe");
    selectInput("Where is python.exe?", "pythonPickedThenConvert");
    return;
  }
  busy = true;
  busyMsg = "Converting rlog…";
  thread("convertRlogThread");
}

void pythonPickedThenConvert(File f) {
  pythonPicked(f);
  if (pythonPath != null && pendingSrc != null) {
    busy = true;
    busyMsg = "Converting rlog…";
    thread("convertRlogThread");
  }
}

void ffmpegPickedThenRemux(File f) {
  ffmpegPicked(f);
  if (ffmpegPath != null && pendingSrc != null) {
    busy = true;
    busyMsg = "Remuxing " + new File(pendingSrc).getName() + " …";
    thread("remuxThread");
  }
}

void videoPicked(File f) {
  if (f == null) return;
  String p = f.getAbsolutePath();
  String low = p.toLowerCase();
  videoExport = p;
  proxyTried = false;
  if (low.endsWith(".hevc") || low.endsWith(".h265") || low.endsWith(".ts")) {
    if (busy) { toast("Still working on the last one"); return; }
    pendingSrc = p;
    if (findFfmpeg() == null) {
      toast("This needs ffmpeg to repackage — point me at ffmpeg.exe");
      selectInput("Where is ffmpeg.exe?", "ffmpegPickedThenRemux");
      return;
    }
    busy = true;
    busyMsg = "Remuxing " + new File(p).getName() + " …";
    thread("remuxThread");
  } else {
    loadVideo(p);
  }
}

// ------------------------------------------------------------ python bridge --
void convertRlogThread() {
  String py = findPythonExe();
  if (py == null) {
    busy = false;
    toast("Python not found — install Python 3, then: pip install pycapnp zstandard cantools");
    return;
  }
  String script = sketchPath("tools" + File.separator + "rlog_to_telemetry.py");
  if (!new File(script).exists()) {
    busy = false;
    toast("tools/rlog_to_telemetry.py is missing from the sketch folder");
    return;
  }
  String outDir = sketchPath("telemetry");
  new File(outDir).mkdirs();

  String csv = null, lastErr = "";
  try {
    ProcessBuilder pb = new ProcessBuilder(py, script, pendingSrc, "-o", outDir);
    pb.redirectErrorStream(true);
    Process pr = pb.start();
    java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(pr.getInputStream()));
    String line;
    while ((line = r.readLine()) != null) {
      println(line);
      if (line.startsWith("CSV ")) csv = line.substring(4).trim();
      else if (line.startsWith("ERROR")) lastErr = line;
      else if (line.startsWith("  ") || line.startsWith("read") || line.startsWith("decod"))
        busyMsg = "Converting rlog — " + line.trim();
      else if (line.startsWith("car:") || line.startsWith("OK ")) busyMsg = line.trim();
    }
    pr.waitFor();
  } catch (Exception e) {
    println(e);
    lastErr = "couldn't run the converter";
  }
  busy = false;
  if (csv != null) { pendingCsv = csv; return; }
  if (lastErr.contains("MISSING_PACKAGES")) {
    pkgStatus = "missing — click Install";
    pendingSetup = true;                     // opened on the main thread
    toast("The converter needs its Python packages");
  } else {
    toast(lastErr.length() > 0 ? lastErr : "Conversion failed — see the console");
  }
}

// --------------------------------------------------------------- video prep --
String proxyPath(String src, String suffix) {
  String dir = sketchPath("proxy");
  new File(dir).mkdirs();
  String base = new File(src).getName();
  int dot = base.lastIndexOf('.');
  if (dot > 0) base = base.substring(0, dot);
  return dir + File.separator + base + suffix + ".mp4";
}

/* raw .hevc has no container and no framerate: remux into mp4 at 20fps without
   re-encoding, so quality is untouched and seeking works. */
void remuxThread() {
  String src = pendingSrc;
  String out = proxyPath(src, "-remux");
  if (!new File(out).exists()) {
    String ff = findFfmpeg();
    if (ff == null) { busy = false; toast("ffmpeg not found — set it in the export window"); return; }
    new File(out).delete();
    String[] cmd = src.toLowerCase().endsWith(".ts")
      ? new String[]{ ff, "-i", src, "-c", "copy", out }
      : new String[]{ ff, "-r", num(fps), "-i", src, "-c", "copy", out };
    logCommand(cmd);
    busyMsg = "Remuxing to mp4 (no re-encode)…";
    int code = runProcess(cmd);
    if (code != 0) {
      // a straight copy into mp4 can fail on odd streams — re-encoding always works
      println("remux failed, falling back to a transcode");
      busyMsg = "Remux failed — transcoding instead…";
      videoExport = src;
      proxyTried = true;
      transcodeThread();
      return;
    }
  }
  videoExport = out;
  busy = false;
  pendingPreview = out;
}

/* fallback when GStreamer still won't decode HEVC: a preview-only H.264 copy */
void transcodeThread() {
  String src = videoExport != null ? videoExport : pendingSrc;
  String out = proxyPath(src, "-h264");
  busy = true;
  if (!new File(out).exists()) {
    busyMsg = "GStreamer can't decode HEVC here — building an H.264 preview…";
    String ff = findFfmpeg();
    if (ff == null) { busy = false; toast("ffmpeg not found — set it in the export window"); return; }
    String enc = hasNvenc() ? "h264_nvenc" : "libx264";
    new File(out).delete();
    String[] cmd = enc.equals("h264_nvenc")
      ? new String[]{ ff, "-i", src, "-c:v", enc, "-cq", "23", "-preset", "p4",
                      "-pix_fmt", "yuv420p", "-an", out }
      : new String[]{ ff, "-i", src, "-c:v", enc, "-crf", "23", "-preset", "veryfast",
                      "-pix_fmt", "yuv420p", "-an", out };
    logCommand(cmd);
    int code = runProcess(cmd);
    if (code != 0) {
      busy = false;
      toast(lastProcErr.length() > 0 ? "ffmpeg: " + lastProcErr : "Transcode failed — see the console");
      return;
    }
  }
  busy = false;
  pendingPreview = out;
}

/* called every frame from draw() so all sketch state is touched on one thread */
void servicePending() {
  if (pendingSetup) { pendingSetup = false; openSetup(); }
  if (pendingCsv != null) {
    String c = pendingCsv; pendingCsv = null;
    loadTelemetry(c);
  }
  if (pendingPreview != null) {
    String v = pendingPreview; pendingPreview = null;
    proxyTried = true;
    loadVideo(v);
  }
  // did the movie actually produce a frame? if not, fall back to a H.264 proxy
  if (mv != null && !videoReady && !busy && !proxyTried && videoLoadedAt > 0
      && millis() - videoLoadedAt > 3500) {
    proxyTried = true;
    thread("transcodeThread");
  }
}

void drawBusy() {
  if (!busy) return;
  noStroke();
  fill(8, 10, 14, 230);
  float bw = min(vw * 0.8, 560);
  rect(vx + (vw - bw) / 2, vy + vh / 2 - 44, bw, 88, 10);
  fill(INK);
  textFont(fBold); textSize(15); textAlign(CENTER, CENTER);
  text(busyMsg, vx + vw / 2, vy + vh / 2 - 12);
  // indeterminate bar
  float t = (millis() % 1400) / 1400.0;
  float iw = bw * 0.28;
  fill(PANEL2); rect(vx + (vw - bw) / 2 + 24, vy + vh / 2 + 16, bw - 48, 6, 3);
  fill(ACCENT);
  rect(vx + (vw - bw) / 2 + 24 + (bw - 48 - iw) * t, vy + vh / 2 + 16, iw, 6, 3);
  textAlign(LEFT, TOP);
}
