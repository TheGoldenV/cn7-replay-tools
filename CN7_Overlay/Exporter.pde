/* Export.

   The overlay is rendered as a transparent PNG sequence at full resolution from
   the telemetry alone — no video decoding — so it is frame-exact regardless of
   how the preview behaves. ffmpeg then composites it onto either the footage or
   a flat colour (black / green / blue for keying in an editor) and encodes.     */

boolean exporting = false;
int exportFrame = 0;
PGraphics ovg = null;
String exportDir = "";
final int FRAMES_PER_DRAW = 6;      // keeps the UI responsive while exporting

// ---- export settings, edited in the dialog ----
boolean showExportDialog = false;
int bgMode = 0;                     // 0 video, 1 black, 2 green, 3 blue
String[] BG_NAMES = { "Video", "Black", "Green", "Blue" };
String[] BG_HEX   = { "", "0x000000", "0x00FF00", "0x0000FF" };
String exportDest = null;
boolean deleteFramesAfter = true;

void openExportDialog() {
  if (telem == null || nRows == 0) { toast("Load an rlog first"); return; }
  if (widgets.isEmpty() && mode != 2) { toast("Nothing to draw — pick some signals first"); return; }
  if (exportDest == null) {
    String dir = sketchPath("export");
    new File(dir).mkdirs();
    exportDest = dir + File.separator + segName + "-overlay.mp4";
  }
  if (!ffmpegChecked) { findFfmpeg(); ffmpegChecked = true; }
  showExportDialog = true;
}

void exportDestPicked(File f) {
  if (f == null) return;
  String p = f.getAbsolutePath();
  if (!p.toLowerCase().endsWith(".mp4")) p += ".mp4";
  exportDest = p;
}

void startExport() {
  if (telem == null || nRows == 0) { toast("Load an rlog first"); return; }
  if (widgets.isEmpty() && mode != 2) { toast("Nothing to draw — pick some signals first"); return; }
  if (findFfmpeg() == null) { toast("ffmpeg not found — set it in the export window"); return; }
  if (bgMode == 0 && videoExport == null) { toast("No video loaded — pick a colour background instead"); return; }
  if (videoWidget() != null && videoExport == null) { toast("The inset needs the footage — load the video first"); return; }
  if (exportDest == null) { toast("Choose where to save first"); return; }

  exportDir = sketchPath("export" + File.separator + segName);
  new File(exportDir).mkdirs();

  if (videoReady && mv.width > 1) { videoW = mv.width; videoH = mv.height; }
  // the 3D tab needs an OpenGL buffer; the flat tabs keep Java2D's crisper text
  ovg = createGraphics(videoW, videoH, mode == 2 ? P3D : JAVA2D);
  exportFrame = 0;
  exporting = true;
  showExportDialog = false;
  playing = false;
}

void runExportChunk() {
  int end = min(exportFrame + FRAMES_PER_DRAW, nRows);
  for (int f = exportFrame; f < end; f++) {
    ovg.beginDraw();
    if (mode == 2) renderScene(ovg, f);   // clears itself: opaque, or transparent
    else ovg.clear();                     // fully transparent background
    for (Widget w : widgets) if (w.type.equals(T_VIDEO))
      drawWidget(ovg, w, f, 0, 0, videoW, videoH, false);
    for (Widget w : widgets) if (!w.type.equals(T_VIDEO))
      drawWidget(ovg, w, f, 0, 0, videoW, videoH, false);
    ovg.endDraw();
    ovg.save(exportDir + File.separator + "ov_" + nf(f, 5) + ".png");
  }
  exportFrame = end;

  float pw = min(vw * 0.7, 520), px = vx + (vw - pw) / 2, py = vy + vh / 2 - 22;
  noStroke(); fill(8, 10, 14, 230); rect(px - 20, py - 26, pw + 40, 92, 10);
  fill(INK); textFont(fBold); textSize(15); textAlign(LEFT, TOP);
  text("Rendering overlay frames", px, py - 14);
  fill(PANEL2); rect(px, py + 16, pw, 10, 5);
  fill(ACCENT); rect(px, py + 16, pw * exportFrame / nRows, 10, 5);
  fill(INK2); textFont(fMono); textSize(11);
  text(exportFrame + " / " + nRows, px, py + 34);
  textAlign(LEFT, TOP);

  if (exportFrame >= nRows) {
    exporting = false;
    thread("runFfmpeg");
    busy = true;
    busyMsg = "Compositing with ffmpeg…";
  }
}

/* Processing's nf() follows the system locale — on a Romanian or German Windows
   it renders 20 as "20,00", which ffmpeg cannot parse as a framerate. Command
   lines must always be built with a dot. */
String num(float v) {
  if (v == (int) v) return str((int) v);
  return String.format(java.util.Locale.US, "%.3f", v);
}

int even(float v) { int i = round(v); return (i % 2 == 0) ? i : i + 1; }

/* the raw-video inset is not drawn into the PNGs — they are rendered without
   decoding a single video frame. The PNG carries a transparent hole instead and
   ffmpeg lays the cropped, scaled footage into it underneath. */
String pipFilter(Widget pip) {
  String f = "";
  if (pip.zoom > 1.001 || abs(pip.panX) > 0.001 || abs(pip.panY) > 0.001) {
    f += "crop=w=in_w/" + num(pip.zoom) + ":h=in_h/" + num(pip.zoom)
       + ":x=(in_w-out_w)*0.5+(" + num(pip.panX) + ")*in_w"
       + ":y=(in_h-out_h)*0.5+(" + num(pip.panY) + ")*in_h,";
  }
  f += "scale=" + even(pip.size * videoH * videoAspect) + ":" + even(pip.size * videoH);
  return f;
}

String[] ffmpegCommand(String codec) {
  String pattern = exportDir + File.separator + "ov_%05d.png";
  ArrayList<String> c = new ArrayList<String>();
  c.add(findFfmpeg());

  Widget pip = videoWidget();
  boolean doPip = pip != null && videoExport != null;
  boolean rawStream = videoExport != null &&
    (videoExport.toLowerCase().endsWith(".hevc") || videoExport.toLowerCase().endsWith(".h265"));

  if (bgMode == 0) {
    // raw elementary streams carry no framerate, so state it before the input
    if (rawStream) { c.add("-r"); c.add(num(fps)); }
    c.add("-i"); c.add(videoExport);
  } else {
    c.add("-f"); c.add("lavfi");
    c.add("-i"); c.add("color=c=" + BG_HEX[bgMode] + ":s=" + videoW + "x" + videoH + ":r=" + num(fps));
  }

  c.add("-framerate"); c.add(num(fps));
  c.add("-start_number"); c.add("0");
  c.add("-i"); c.add(pattern);

  int vidIn = 0;
  if (bgMode != 0 && doPip) {                    // the footage, just for the inset
    if (rawStream) { c.add("-r"); c.add(num(fps)); }
    c.add("-i"); c.add(videoExport);
    vidIn = 2;
  }

  String fc = "[0:v][1:v]overlay=0:0:format=auto[v]";
  if (doPip) {
    int ix = round(pip.x * videoW), iy = round(pip.y * videoH);
    if (bgMode == 0) {
      fc = "[0:v]split=2[bg][ps];[ps]" + pipFilter(pip) + "[pip];"
         + "[bg][pip]overlay=" + ix + ":" + iy + "[b];[b][1:v]overlay=0:0:format=auto[v]";
    } else {
      fc = "[" + vidIn + ":v]" + pipFilter(pip) + "[pip];"
         + "[0:v][pip]overlay=" + ix + ":" + iy + "[b];[b][1:v]overlay=0:0:format=auto[v]";
    }
  }
  c.add("-filter_complex"); c.add(fc);
  c.add("-map"); c.add("[v]");
  if (bgMode == 0) { c.add("-map"); c.add("0:a?"); c.add("-c:a"); c.add("copy"); }
  else if (doPip) { c.add("-map"); c.add(vidIn + ":a?"); c.add("-c:a"); c.add("copy"); }
  c.add("-frames:v"); c.add(str(nRows));

  if (codec.equals("h264_nvenc")) {
    c.add("-c:v"); c.add("h264_nvenc"); c.add("-cq"); c.add("20"); c.add("-preset"); c.add("p5");
  } else {
    c.add("-c:v"); c.add("libx264"); c.add("-crf"); c.add("20"); c.add("-preset"); c.add("medium");
  }
  c.add("-pix_fmt"); c.add("yuv420p");
  c.add(exportDest);

  return c.toArray(new String[0]);
}

String ffmpegCommandString(String codec) {
  String[] c = ffmpegCommand(codec);
  String s = "";
  for (String p : c) s += (p.contains(" ") ? "\"" + p + "\"" : p) + " ";
  return s.trim();
}

boolean hasNvenc() {
  String ff = findFfmpeg();
  if (ff == null) return false;
  try {
    ProcessBuilder pb = new ProcessBuilder(ff, "-hide_banner", "-encoders");
    pb.redirectErrorStream(true);
    Process p = pb.start();
    java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(p.getInputStream()));
    String line; boolean found = false;
    while ((line = r.readLine()) != null) if (line.contains("h264_nvenc")) found = true;
    p.waitFor();
    return found;
  } catch (Exception e) {
    return false;
  }
}

void deleteFrameDir() {
  File d = new File(exportDir);
  File[] fs = d.listFiles();
  if (fs != null) for (File f : fs) if (f.getName().startsWith("ov_")) f.delete();
  d.delete();
}

// runs on its own thread so the sketch keeps drawing
void runFfmpeg() {
  String codec = hasNvenc() ? "h264_nvenc" : "libx264";
  println("encoding with " + codec);
  new File(exportDest).delete();          // instead of passing -y
  logCommand(ffmpegCommand(codec));
  int code = runProcess(ffmpegCommand(codec));
  if (code != 0 && codec.equals("h264_nvenc")) {
    println("nvenc failed, retrying with libx264");
    new File(exportDest).delete();
    logCommand(ffmpegCommand("libx264"));
    code = runProcess(ffmpegCommand("libx264"));
  }
  busy = false;
  if (code == 0) {
    if (deleteFramesAfter) deleteFrameDir();
    toast("Done → " + new File(exportDest).getName());
  } else {
    toast(lastProcErr.length() > 0 ? "ffmpeg: " + lastProcErr : "ffmpeg failed — command is in the console");
  }
}

String lastProcErr = "";

/* print the argv exactly as it is handed to Windows, one per line, and keep a
   copy on disk — so a failure can be pasted or re-run by hand */
void logCommand(String[] cmd) {
  println("--- command (" + cmd.length + " args) ---");
  StringBuilder sb = new StringBuilder();
  for (int i = 0; i < cmd.length; i++) {
    println("  [" + i + "] " + cmd[i]);
    sb.append(cmd[i] == null ? "(null)" : (cmd[i].contains(" ") ? "\"" + cmd[i] + "\"" : cmd[i])).append(" ");
  }
  println("--- as one line ---");
  println(sb.toString().trim());
  try {
    java.io.PrintWriter w = createWriter(sketchPath("last_ffmpeg_command.txt"));
    w.println(sb.toString().trim());
    w.flush(); w.close();
  } catch (Exception e) { }
}

int runProcess(String[] cmd) {
  if (cmd[0] == null) { lastProcErr = "no executable path"; println("no executable path"); return -1; }
  lastProcErr = "";
  try {
    ProcessBuilder pb = new ProcessBuilder(cmd);
    pb.redirectErrorStream(true);
    Process p = pb.start();
    java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(p.getInputStream()));
    String line;
    while ((line = r.readLine()) != null) {
      println(line);
      if (line.startsWith("frame=")) busyMsg = "Compositing — " + line.trim();
      // hang on to something explanatory rather than the last progress line
      String lt = line.trim();
      if (lt.length() > 0 && !lt.startsWith("frame=") && !lt.startsWith("[") &&
          (lt.contains("rror") || lt.contains("nvalid") || lt.contains("o such") ||
           lt.contains("not supported") || lt.contains("Unable") || lt.contains("Could not")))
        lastProcErr = lt;
    }
    return p.waitFor();
  } catch (Exception e) {
    lastProcErr = e.getMessage() == null ? e.toString() : e.getMessage();
    println(e);
    return -1;
  }
}

// ------------------------------------------------------------------- dialog --
void drawExportDialog() {
  if (!showExportDialog) return;
  inModal = true;

  noStroke(); fill(6, 8, 12, 190); rect(0, 0, width, height);

  float pw = 520, ph = 330;
  float px = (width - pw) / 2, py = (height - ph) / 2;
  fill(PANEL); rect(px, py, pw, ph, 12);
  noFill(); stroke(LINE); strokeWeight(1); rect(px, py, pw, ph, 12); noStroke();

  fill(INK); textFont(fBold); textSize(20); textAlign(LEFT, TOP);
  text("Export overlay video", px + 24, py + 20);
  fill(INK2); textFont(fMono); textSize(11);
  text(segName + "   " + nRows + " frames   " + videoW + "x" + videoH, px + 24, py + 48);

  // --- background ---
  float y = py + 78;
  fill(INK2); textFont(fReg); textSize(12); text("Composite over", px + 24, y + 7);
  float bx = px + 130;
  for (int i = 0; i < BG_NAMES.length; i++) {
    boolean disabled = (i == 0 && videoExport == null);
    if (button(disabled ? "Video —" : BG_NAMES[i], bx, y, 82, 28, bgMode == i) && !disabled) bgMode = i;
    // colour chip
    if (i > 0) {
      noStroke();
      fill(i == 1 ? color(0) : i == 2 ? color(0, 255, 0) : color(0, 0, 255));
      rect(bx + 66, y + 9, 10, 10, 2);
    }
    bx += 90;
  }
  fill(INK2); textFont(fReg); textSize(11.5);
  text(bgMode == 0 ? "Burned onto the footage, audio copied through."
                   : "Flat " + BG_NAMES[bgMode].toLowerCase() + " background — key it in your editor.",
       px + 130, y + 34);

  // --- destination ---
  y += 66;
  fill(INK2); textFont(fReg); textSize(12); text("Save to", px + 24, y + 7);
  if (button("Choose…", px + 130, y, 92, 28, false))
    selectOutput("Save the overlay video as…", "exportDestPicked");
  fill(INK); textFont(fMono); textSize(10.5);
  String shown = exportDest == null ? "(not set)" : exportDest;
  if (shown.length() > 52) shown = "…" + shown.substring(shown.length() - 51);
  text(shown, px + 232, y + 9);

  // --- ffmpeg ---
  y += 46;
  fill(INK2); textFont(fReg); textSize(12); text("ffmpeg", px + 24, y + 7);
  boolean ok = findFfmpeg() != null;
  if (button(ok ? "Change…" : "Locate ffmpeg.exe…", px + 130, y, ok ? 92 : 140, 28, !ok))
    selectInput("Where is ffmpeg.exe?", "ffmpegPicked");
  fill(ok ? C_OP : C_BRK); textFont(fMono); textSize(10.5);
  String fp = ok ? ffmpegPath : "not found — export needs it";
  if (fp.length() > 46) fp = "…" + fp.substring(fp.length() - 45);
  text(fp, px + (ok ? 232 : 280), y + 9);

  // --- cleanup toggle ---
  y += 44;
  if (button(deleteFramesAfter ? "delete frames after" : "keep frames", px + 130, y, 140, 26, deleteFramesAfter))
    deleteFramesAfter = !deleteFramesAfter;
  fill(INK2); textFont(fReg); textSize(11.5);
  text("~200 MB of PNGs per segment", px + 280, y + 7);

  // --- actions ---
  y = py + ph - 52;
  if (button("Cancel", px + pw - 210, y, 88, 32, false)) showExportDialog = false;
  if (button("Start export", px + pw - 112, y, 92, 32, true)) startExport();

  inModal = false;
}
