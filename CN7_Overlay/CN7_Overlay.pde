/* ============================================================================
   CN7_Overlay — telemetry overlay editor for comma four dashcam footage
   ----------------------------------------------------------------------------
   Load rlog / CSV : point it at the …--rlog.zst you downloaded from connect —
                     it runs tools/rlog_to_telemetry.py for you
   Load video      : fcamera.hevc / ecamera.hevc / qcamera.ts / mp4, remuxed
                     automatically when the raw stream won't decode
   Left panel      : every signal found in the log, click to put it on the frame
   On frame        : drag to move, corner handle (or mouse wheel) to resize
   Export          : transparent overlay PNGs, composited by ffmpeg

   ONE-TIME SETUP
     Processing → Sketch → Import Library → Manage Libraries → install "Video"
     ffmpeg on PATH, and for rlog conversion:
         pip install pycapnp zstandard cantools
   ============================================================================ */

import processing.video.*;
import java.io.File;

// ---- data ----
Table telem;
int nRows = 0;
float fps = 20;
String segName = "no telemetry loaded";

// ---- video ----
Movie mv = null;
boolean videoReady = false;
float videoAspect = 1928.0 / 1208.0;
int videoW = 1928, videoH = 1208;

// ---- playback ----
int idx = 0;
boolean playing = false;
float clock = 0;
int lastMillis = 0;
// (widgets, selected and the signal list live in Widgets.pde / Signals.pde)

// ---- layout of the app window ----
final int PANEL_W = 300;
final int BOTTOM_H = 118;
float vx, vy, vw, vh;          // the video rectangle inside the window

// ---- fonts ----
PFont fBold, fReg, fMono;

// ---- theme ----
color BG      = color(13, 16, 22);
color PANEL   = color(21, 26, 35);
color PANEL2  = color(27, 33, 44);
color LINE    = color(37, 45, 59);
color INK     = color(231, 236, 245);
color INK2    = color(142, 152, 171);
color ACCENT  = color(255, 166, 41);
color C_OP    = color(52, 224, 161);
color C_DRV   = color(255, 166, 41);
color C_BRK   = color(255, 95, 95);
color C_MADS  = color(90, 200, 255);
color C_IDLE  = color(200, 208, 222);

void settings() {
  // P3D throughout: the 3D tab renders into an offscreen OpenGL buffer, and an
  // offscreen P3D buffer wants an OpenGL main renderer behind it.
  size(1480, 940, P3D);
}

void setup() {
  surface.setTitle("CN7 Overlay Studio");
  surface.setResizable(true);
  frameRate(60);
  fBold = createFont("Arial Bold", 72, true);
  fReg  = createFont("Arial", 48, true);
  fMono = createFont("Monospaced", 24, true);
  buildCatalog();
  applyCamPreset(1);
  loadSettings();
  lastMillis = millis();
  // drop a telemetry CSV next to the sketch and it loads on startup
  for (String dir : new String[]{ "telemetry", "data" }) {
    File auto = new File(sketchPath(dir));
    if (!auto.exists()) continue;
    File[] fs = auto.listFiles();
    if (fs == null) continue;
    boolean got = false;
    for (File f : fs) {
      if (f.getName().endsWith("-telemetry.csv")) { loadTelemetry(f.getAbsolutePath()); got = true; break; }
    }
    if (got) break;
  }
}

void draw() {
  background(BG);
  computeVideoRect();
  advanceClock();

  servicePending();
  drawStage();
  drawWidgets();
  drawSignalPanel();
  drawBottomBar();
  drawInspector();
  if (exporting) runExportChunk();
  drawExportDialog();
  drawSetupDialog();
  drawBusy();
  drawToast();
  clickPending = false;   // a click is live for exactly one frame
}

// ---------------------------------------------------------------- playback --
void advanceClock() {
  int now = millis();
  float dt = (now - lastMillis) / 1000.0;
  lastMillis = now;
  if (!playing || nRows == 0) return;

  if (videoReady) {
    idx = constrain(round(mv.time() * fps), 0, nRows - 1);
    if (mv.time() >= mv.duration() - 0.05) { mv.jump(0); }
  } else {
    clock += dt;
    int f = round(clock * fps);
    if (f >= nRows) { clock = 0; f = 0; }
    idx = constrain(f, 0, nRows - 1);
  }
}

void setFrame(int f) {
  if (nRows == 0) return;
  idx = constrain(f, 0, nRows - 1);
  clock = idx / fps;
  if (videoReady) mv.jump(idx / fps);
}

void togglePlay() {
  playing = !playing;
  if (videoReady) { if (playing) mv.play(); else mv.pause(); }
  clock = idx / fps;
}

// ------------------------------------------------------------------- stage --
void computeVideoRect() {
  float availW = width - PANEL_W - 24;
  float availH = height - BOTTOM_H - 24;
  float a = videoAspect;
  vw = availW; vh = vw / a;
  if (vh > availH) { vh = availH; vw = vh * a; }
  vx = PANEL_W + 12 + (availW - vw) / 2;
  vy = 12 + (availH - vh) / 2;
}

void drawStage() {
  noStroke();
  fill(8, 10, 14);
  rect(vx, vy, vw, vh, 8);
  if (videoReady && mv.width > 1) {
    image(mv, vx, vy, vw, vh);
  } else {
    stroke(255, 12); strokeWeight(1);
    for (float gx = vx; gx < vx + vw; gx += 48) line(gx, vy, gx, vy + vh);
    for (float gy = vy; gy < vy + vh; gy += 48) line(vx, gy, vx + vw, gy);
    noStroke();
    fill(120, 132, 152);
    textFont(fReg); textSize(17); textAlign(CENTER, CENTER);
    text(telem == null ? "Load an rlog to begin  —  Load rlog / CSV"
                       : "No video — layout still works, load footage when ready",
         vx + vw / 2, vy + vh / 2);
  }
  if (mode == 2 && telem != null) image(scenePreview(), vx, vy, vw, vh);

  noFill(); stroke(LINE); strokeWeight(1);
  rect(vx, vy, vw, vh, 8);
  noStroke();
}

void movieEvent(Movie m) {
  m.read();
  videoReady = true;
  keepAspect();
}

// -------------------------------------------------------------- file input --
void loadTelemetry(String path) {
  try {
    Table t = loadTable(path, "csv,header");
    if (t == null || t.getRowCount() == 0) { toast("That CSV looks empty"); return; }
    telem = t;
    nRows = telem.getRowCount();
    filterCatalogToTable();
    File f = new File(path);
    segName = f.getName().replace("-telemetry.csv", "");
    idx = 0; clock = 0;
    loadSceneTrack(path);
    buildOdo();
    // drop widgets whose signal isn't in this file
    for (ArrayList<Widget> list : new ArrayList[]{ widgetsStats, widgetsVis, widgets3D })
      for (int i = list.size() - 1; i >= 0; i--)
        if (!list.get(i).type.equals(T_WHEEL) && !list.get(i).type.equals(T_VIDEO)
            && sigByKey(list.get(i).key) == null) list.remove(i);
    seedDefaults();
    toast(nRows + " frames loaded" + (sceneReady() ? " · " + sceneNote : ""));
  } catch (Exception e) {
    toast("Couldn't read that CSV");
    println(e);
  }
}

void loadVideo(String path) {
  try {
    if (mv != null) { mv.stop(); mv = null; }
    videoReady = false;
    mv = new Movie(this, path);
    mv.play(); mv.pause(); mv.jump(idx / fps);
    videoLoadedAt = millis();
    toast("Opening " + new File(path).getName() + " …");
  } catch (Exception e) {
    toast("Video library couldn't open that file");
    println(e);
  }
}

void layoutPicked(File f){ if (f != null) loadLayout(f.getAbsolutePath()); }

// once a movie reports its size, lock the aspect to it
void keepAspect() {
  if (videoReady && mv.width > 1 && mv.height > 1) {
    videoW = mv.width; videoH = mv.height;
    videoAspect = (float) videoW / videoH;
  }
}

// ------------------------------------------------------------------ layout --
/* give both tabs something sensible the first time a log is loaded */
void seedDefaults() {
  ArrayList<Widget> keep = widgets;
  if (widgetsStats.isEmpty()) { widgets = widgetsStats; defaultLayout(); }
  if (widgetsVis.isEmpty())   { widgets = widgetsVis;   defaultVisLayout(); }
  if (widgets3D.isEmpty())    { widgets = widgets3D;    default3DLayout(); }
  widgets = keep;
  selected = -1;
}

/* the 3D tab only needs a few numbers — the scene says the rest */
void default3DLayout() {
  widgets.clear();
  addVisWidget(T_TILE, "speedKph");
  addVisWidget(T_ROW, "steeringAngleDeg");
  addVisWidget(T_BAR, "pedalPct");
  addVisWidget(T_BAR, "brakeBar");
  addVisWidget(T_CHIP, "whoDrivesLong");
  if (sigByKey("leadDRel") != null) addVisWidget(T_ROW, "leadDRel");
  selected = -1;
}

void defaultVisLayout() {
  widgets.clear();
  addVisWidget(T_WHEEL, "steeringAngleDeg");
  addVisWidget(T_ROW, "desLatAccel");
  addVisWidget(T_ROW, "actLatAccel");
  addVisWidget(T_ROW, "outTorque");
  addVisWidget(T_BAR, "pedalPct");
  addVisWidget(T_BAR, "brakeBar");
  addVisWidget(T_CHIP, "whoDrivesLong");
  addVisWidget(T_TILE, "accelG");
  selected = -1;
}

void defaultLayout() {
  widgets.clear();
  addWidget("speedKph",         0.04, 0.80, 0.105, false);
  addWidget("pedalPct",         0.04, 0.66, 0.046, true);
  addWidget("brakeBar",         0.17, 0.66, 0.046, true);
  addWidget("steeringAngleDeg", 0.31, 0.66, 0.046, true);
  addWidget("whoDrivesLong",    0.04, 0.05, 0.045, false);
  addWidget("madsState",        0.04, 0.13, 0.032, true);
  selected = -1;
}

void saveLayoutAs() {
  if (widgets.isEmpty()) { toast("Nothing to save — pick some signals first"); return; }
  selectOutput("Save this layout as…", "layoutSavePicked");
}

void layoutSavePicked(File f) {
  if (f == null) return;
  String p = f.getAbsolutePath();
  if (!p.toLowerCase().endsWith(".json")) p += ".json";
  writeLayout(p);
  toast("Saved " + new File(p).getName());
}

/* quick-save, bound to the s key */
void saveLayout() {
  String p = sketchPath("layout.json");
  writeLayout(p);
  toast("Quick-saved to layout.json in the sketch folder");
}

void writeLayout(String path) {
  JSONObject root = new JSONObject();
  root.setString("segment", segName);
  root.setFloat("fps", fps);
  root.setInt("mode", mode);
  root.setJSONArray("stats", layoutArray(widgetsStats));
  root.setJSONArray("visualisation", layoutArray(widgetsVis));
  root.setJSONArray("scene3d", layoutArray(widgets3D));
  root.setJSONObject("scene", sceneSettings());
  // one list per tab — see the note on Sig.inv
  String[] invKeys = { "invertedStats", "invertedVisualisation", "invertedScene3d" };
  for (int m = 0; m < 3; m++) {
    JSONArray inv = new JSONArray();
    int ni = 0;
    for (Sig sg : sigs) if (sg.inv[m]) inv.setString(ni++, sg.key);
    root.setJSONArray(invKeys[m], inv);
  }
  saveJSONObject(root, path);
  println("layout written to " + path);
}

JSONArray layoutArray(ArrayList<Widget> list) {
  JSONArray arr = new JSONArray();
  for (int i = 0; i < list.size(); i++) {
    Widget w = list.get(i);
    Sig s = sigByKey(w.key);
    JSONObject o = new JSONObject();
    o.setString("signal", w.key);
    o.setString("type", w.type);
    o.setFloat("lo", w.lo);
    o.setFloat("hi", w.hi);
    if (w.type.equals(T_VIDEO)) {
      o.setFloat("zoom", w.zoom);
      o.setFloat("panX", w.panX);
      o.setFloat("panY", w.panY);
    }
    o.setString("label", s == null ? w.key : s.label);
    o.setString("unit", s == null ? "" : s.unit);
    o.setInt("decimals", s == null ? 0 : s.dec);
    o.setFloat("xPct", w.x * 100);
    o.setFloat("yPct", w.y * 100);
    o.setFloat("sizePctOfHeight", w.size * 100);
    o.setString("color", w.colorMode == 0 ? "auto" : hex(PALETTE[w.colorMode], 6));
    o.setBoolean("showLabel", w.showLabel);
    o.setBoolean("showUnit", w.showUnit);
    o.setBoolean("backing", w.chip);
    arr.setJSONObject(i, o);
  }
  return arr;
}

void loadLayout(String path) {
  try {
    JSONObject root = loadJSONObject(path);
    if (root.hasKey("widgets")) {            // layouts written before the tabs existed
      readLayoutInto(root.getJSONArray("widgets"), widgetsStats);
    } else {
      if (root.hasKey("stats")) readLayoutInto(root.getJSONArray("stats"), widgetsStats);
      if (root.hasKey("visualisation")) readLayoutInto(root.getJSONArray("visualisation"), widgetsVis);
      if (root.hasKey("scene3d")) readLayoutInto(root.getJSONArray("scene3d"), widgets3D);
      if (root.hasKey("scene")) readSceneSettings(root.getJSONObject("scene"));
    }
    for (Sig sg : sigs) for (int m = 0; m < 3; m++) sg.inv[m] = false;
    if (root.hasKey("inverted")) {          // layouts written before tabs had their own
      JSONArray inv = root.getJSONArray("inverted");
      for (int i = 0; i < inv.size(); i++) {
        Sig sg = sigByKey(inv.getString(i));
        if (sg != null) for (int m = 0; m < 3; m++) sg.inv[m] = true;
      }
    }
    String[] invKeys = { "invertedStats", "invertedVisualisation", "invertedScene3d" };
    for (int m = 0; m < 3; m++) {
      if (!root.hasKey(invKeys[m])) continue;
      JSONArray inv = root.getJSONArray(invKeys[m]);
      for (int i = 0; i < inv.size(); i++) {
        Sig sg = sigByKey(inv.getString(i));
        if (sg != null) sg.inv[m] = true;
      }
    }
    setMode(root.getInt("mode", mode));
    toast("Layout loaded");
  } catch (Exception e) {
    toast("Couldn't read that layout");
    println(e);
  }
}

void readLayoutInto(JSONArray arr, ArrayList<Widget> list) {
    list.clear();
    for (int i = 0; i < arr.size(); i++) {
      JSONObject o = arr.getJSONObject(i);
      String key = o.getString("signal");
      String ty = o.getString("type", T_TEXT);
      if (!ty.equals(T_WHEEL) && !ty.equals(T_VIDEO) && sigByKey(key) == null) continue;
      Widget w = new Widget(key,
        o.getFloat("xPct", 5) / 100.0,
        o.getFloat("yPct", 50) / 100.0,
        o.getFloat("sizePctOfHeight", 4.5) / 100.0);
      w.type = ty;
      w.lo = o.getFloat("lo", 0);
      w.hi = o.getFloat("hi", 100);
      w.zoom = o.getFloat("zoom", 1);
      w.panX = o.getFloat("panX", 0);
      w.panY = o.getFloat("panY", 0);
      w.showLabel = o.getBoolean("showLabel", true);
      w.showUnit  = o.getBoolean("showUnit", true);
      w.chip      = o.getBoolean("backing", false);
      String c = o.getString("color", "auto");
      w.colorMode = 0;
      if (!c.equals("auto")) {
        c = c.replace("#", "");
        if (c.equals("var(--op)")) w.colorMode = 2;
        else if (c.equals("var(--driver)")) w.colorMode = 3;
        else if (c.equals("var(--brake)")) w.colorMode = 4;
        else if (c.equals("var(--mads)")) w.colorMode = 5;
        else for (int p = 1; p < PALETTE.length; p++) if (hex(PALETTE[p], 6).equalsIgnoreCase(c)) w.colorMode = p;
      }
      list.add(w);
    }
}

/* the 3D tab's switches travel in the layout file too */
JSONObject sceneSettings() {
  JSONObject o = new JSONObject();
  o.setBoolean("ground", showGround);
  o.setBoolean("laneLines", showLanes);
  o.setBoolean("roadEdges", showEdges);
  o.setBoolean("modelPath", showPath);
  o.setBoolean("desiredArc", showArcDes);
  o.setBoolean("wheelArc", showArcAct);
  o.setBoolean("leadCars", showLeads);
  o.setBoolean("leadTags", showTags);
  o.setBoolean("backdrop", showSky);
  o.setBoolean("mirrored", sceneFlip);
  o.setInt("cameraPreset", camPreset);
  o.setFloat("yaw", camYaw);
  o.setFloat("pitch", camPitch);
  o.setFloat("distance", camDist);
  o.setFloat("lookAhead", camAhead);
  o.setFloat("eyeHeight", camLift);
  return o;
}

void readSceneSettings(JSONObject o) {
  showGround = o.getBoolean("ground", showGround);
  showLanes  = o.getBoolean("laneLines", showLanes);
  showEdges  = o.getBoolean("roadEdges", showEdges);
  showPath   = o.getBoolean("modelPath", showPath);
  showArcDes = o.getBoolean("desiredArc", showArcDes);
  showArcAct = o.getBoolean("wheelArc", showArcAct);
  showLeads  = o.getBoolean("leadCars", showLeads);
  showTags   = o.getBoolean("leadTags", showTags);
  showSky    = o.getBoolean("backdrop", showSky);
  sceneFlip  = o.getBoolean("mirrored", sceneFlip);
  camPreset  = o.getInt("cameraPreset", camPreset);
  camYaw     = o.getFloat("yaw", camYaw);
  camPitch   = o.getFloat("pitch", camPitch);
  camDist    = o.getFloat("distance", camDist);
  camAhead   = o.getFloat("lookAhead", camAhead);
  camLift    = o.getFloat("eyeHeight", camLift);
}

// ------------------------------------------------------------------- toast --
String toastMsg = "";
int toastAt = 0;
void toast(String m) { toastMsg = m; toastAt = millis(); }
void drawToast() {
  int age = millis() - toastAt;
  if (toastMsg.equals("") || age > 3200) return;
  textFont(fReg); textSize(13); textAlign(LEFT, CENTER);
  float tw = textWidth(toastMsg) + 26;
  float tx = width / 2 - tw / 2, ty = height - BOTTOM_H - 46;
  noStroke(); fill(INK); rect(tx, ty, tw, 32, 8);
  fill(BG); text(toastMsg, tx + 13, ty + 16);
}

// ---------------------------------------------------------------- keyboard --
void keyPressed() {
  if (anyModal()) { if (key == ESC) { key = 0; showExportDialog = false; showSetupDialog = false; } return; }
  if (key == ' ') togglePlay();
  else if (key == ',') { playing = false; setFrame(idx - 1); }
  else if (key == '.') { playing = false; setFrame(idx + 1); }
  else if (key == 's' || key == 'S') saveLayout();
  else if (key == 'e' || key == 'E') openExportDialog();
  else if (selected >= 0) {
    Widget w = widgets.get(selected);
    float step = 0.004;
    if (keyCode == LEFT)  w.x -= step;
    if (keyCode == RIGHT) w.x += step;
    if (keyCode == UP)    w.y -= step;
    if (keyCode == DOWN)  w.y += step;
    if (key == '+' || key == '=') w.size *= 1.08;
    if (key == '-' || key == '_') w.size /= 1.08;
    if (key == DELETE || key == BACKSPACE) { widgets.remove(selected); selected = -1; }
  }
}
