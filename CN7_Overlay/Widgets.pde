/* The things drawn over the frame.

   Three independent layouts: STATS (plain text readouts), VISUALISATION
   (instrument-style graphics) and 3D (readouts over the rebuilt scene). Only the
   active one draws and exports.

   Positions are 0..1 relative to the video rectangle and sizes are a fraction of
   the video height, so a layout designed in this window renders identically at
   full resolution on export.                                                   */

ArrayList<Widget> widgetsStats = new ArrayList<Widget>();
ArrayList<Widget> widgetsVis   = new ArrayList<Widget>();
ArrayList<Widget> widgets3D    = new ArrayList<Widget>();
ArrayList<Widget> widgets = widgetsStats;      // whichever tab is active
int mode = 0;                                  // 0 = stats, 1 = visualisation, 2 = 3D
int selected = -1;

// widget types
final String T_TEXT = "text", T_ROW = "row", T_BAR = "bar",
             T_TILE = "tile", T_CHIP = "chip", T_WHEEL = "wheel",
             T_VIDEO = "video";

// drag state
int dragMode = 0;              // 0 none, 1 move, 2 resize, 3 orbit, 4 pan the inset
float dragOffX, dragOffY, dragStartSize, dragStartY;
float panStartX, panStartY, panStartPX, panStartPY;

class Widget {
  String key, type = T_TEXT;
  float x, y, size;
  float lo = 0, hi = 100;      // bar range
  int colorMode = 0;           // 0 = auto (by state), else index into PALETTE
  boolean showLabel = true, showUnit = true, chip = false;
  float zoom = 1;              // video inset: 1 = whole frame, 2 = half of it
  float panX = 0, panY = 0;    // video inset: where the crop sits, -0.5 … 0.5
  float bx, by, bw, bh;        // recomputed while previewing, for hit testing

  Widget(String key, float x, float y, float size) {
    this.key = key; this.x = x; this.y = y; this.size = size;
  }
}

void setMode(int m) {
  mode = m;
  widgets = (m == 0) ? widgetsStats : (m == 1) ? widgetsVis : widgets3D;
  selected = -1;
  listScroll = 0;
}

// ------------------------------------------------------------- table access --
boolean hasCol(String col) {
  if (telem == null) return false;
  for (String c : telem.getColumnTitles()) if (c.equals(col)) return true;
  return false;
}
float numAt(String col, int row) {
  if (telem == null || row < 0 || row >= nRows) return 0;
  try {
    float v = telem.getFloat(row, col);
    if (Float.isNaN(v)) return 0;
    Sig s = sigByKey(col);              // the wheel and bars read columns directly,
    if (inverted(s)) v = -v;            // so the inversion has to apply here too
    return v;
  } catch (Exception e) { return 0; }
}
boolean boolAt(String col, int row) {
  if (telem == null || row < 0 || row >= nRows) return false;
  try {
    String v = telem.getString(row, col);
    return v != null && (v.equals("True") || v.equals("true") || v.equals("1"));
  } catch (Exception e) { return false; }
}

// ------------------------------------------------------------------- adding --
void addWidget(String key, float x, float y, float size, boolean showLabel) {
  if (sigByKey(key) == null) return;
  Widget w = new Widget(key, x, y, size);
  w.showLabel = showLabel;
  widgets.add(w);
  selected = widgets.size() - 1;
}

/* visualisation widgets land in a column down the right edge and stack, then
   step left when they run out of room. Still draggable afterwards. */
void addVisWidget(String type, String key) {
  Widget w = new Widget(key, 0.70, 0.05, 0.030);
  w.type = type;
  if (type.equals(T_WHEEL)) { w.size = 0.20; w.x = 0.735; w.y = 0.05; }
  if (type.equals(T_VIDEO)) { w.size = 0.32; w.x = 0.030; w.y = 0.635; }
  if (type.equals(T_TILE))  w.size = 0.034;
  if (type.equals(T_BAR))   w.size = 0.026;
  if (type.equals(T_CHIP))  w.size = 0.028;

  Sig s = sigByKey(key);
  if (type.equals(T_BAR) && s != null) {
    if (s.key.equals("brakeBar")) { w.lo = 0; w.hi = 30; }
    else if (s.unit.equals("%")) { w.lo = 0; w.hi = 100; }
    else if (s.unit.equals("km/h")) { w.lo = 0; w.hi = 160; }
    else if (s.unit.equals("g")) { w.lo = -1; w.hi = 1; }
    else { w.lo = -1; w.hi = 1; }
  }

  // find the lowest occupied spot in the right column and go under it
  float colX = 0.70, yy = 0.05;
  for (Widget o : widgets) {
    if (abs(o.x - colX) < 0.14) yy = max(yy, o.y + visHeightOf(o) + 0.018);
  }
  if (yy > 0.88) { colX -= 0.245; yy = 0.05; }
  if (!type.equals(T_WHEEL) && !type.equals(T_VIDEO)) { w.x = colX; w.y = yy; }
  widgets.add(w);
  selected = widgets.size() - 1;
}

/* one column width for everything in the right-hand stack, so the readouts line
   up as a panel instead of each box hugging its own text */
float colW(float ow) { return ow * 0.235; }

float visHeightOf(Widget w) {
  if (w.type.equals(T_VIDEO)) return w.size;
  if (w.type.equals(T_WHEEL)) return w.size * 1.92;   // ring + caption underneath
  if (w.type.equals(T_TILE))  return w.size * 2.30;
  if (w.type.equals(T_BAR))   return w.size * 2.15;
  if (w.type.equals(T_CHIP))  return w.size * 2.00;
  return w.size * 1.60;
}

boolean hasWidget(String key) {
  for (Widget w : widgets) if (w.key.equals(key)) return true;
  return false;
}

void toggleWidget(String key) {
  for (int i = widgets.size() - 1; i >= 0; i--) {
    if (widgets.get(i).key.equals(key)) {
      widgets.remove(i);
      if (selected >= widgets.size()) selected = -1;
      return;
    }
  }
  if (mode >= 1) { addVisWidget(visAddType, key); return; }
  int n = widgets.size();
  addWidget(key, 0.04 + (n % 3) * 0.22, 0.72 - floor(n / 3) * 0.11, 0.046, true);
}

// ------------------------------------------------------------------ drawing --
void drawWidget(PGraphics g, Widget w, int row, float ox, float oy, float ow, float oh, boolean decorate) {
  if (w.type.equals(T_VIDEO)) { drawVideoInset(g, w, row, ox, oy, ow, oh, decorate); return; }
  if (w.type.equals(T_WHEEL)) { drawWheel(g, w, row, ox, oy, ow, oh, decorate); return; }
  if (w.type.equals(T_BAR))   { drawBar(g, w, row, ox, oy, ow, oh, decorate); return; }
  if (w.type.equals(T_ROW))   { drawRow(g, w, row, ox, oy, ow, oh, decorate); return; }
  if (w.type.equals(T_TILE))  { drawTile(g, w, row, ox, oy, ow, oh, decorate); return; }
  if (w.type.equals(T_CHIP))  { drawChip(g, w, row, ox, oy, ow, oh, decorate); return; }
  drawText(g, w, row, ox, oy, ow, oh, decorate);
}

void bounds(Widget w, boolean decorate, float px, float py, float bw, float bh) {
  if (!decorate) return;      // the export pass must not touch preview bounds
  w.bx = px; w.by = py; w.bw = bw; w.bh = bh;
}

int wcol(Widget w, Sig s, int row) {
  return (w.colorMode == 0) ? (s == null ? INK : colorOf(s, row)) : PALETTE[w.colorMode];
}

/* plain readout — the Stats tab */
void drawText(PGraphics g, Widget w, int row, float ox, float oy, float ow, float oh, boolean decorate) {
  Sig s = sigByKey(w.key);
  if (s == null) return;
  float ts = w.size * oh;
  float px = ox + w.x * ow, py = oy + w.y * oh;
  int c = wcol(w, s, row);

  String val = valueOf(s, row);
  if (w.showUnit && s.unit.length() > 0 && s.kind == NUM) val += " " + s.unit;

  g.textAlign(LEFT, TOP);
  float labelH = 0, labelW = 0;
  String lab = s.label.toUpperCase();
  if (w.showLabel) {
    g.textFont(fReg); g.textSize(ts * 0.34);
    labelW = g.textWidth(lab); labelH = ts * 0.34 * 1.42;
  }
  g.textFont(fBold); g.textSize(ts);
  float valW = g.textWidth(val), valH = ts * 1.16;
  bounds(w, decorate, px, py, max(valW, labelW), labelH + valH);

  if (w.chip) {
    g.noStroke(); g.fill(8, 10, 14, 165);
    g.rect(px - ts * 0.18, py - ts * 0.10, max(valW, labelW) + ts * 0.36, labelH + valH + ts * 0.18, ts * 0.12);
  }
  if (w.showLabel) {
    g.textFont(fReg); g.textSize(ts * 0.34);
    if (!w.chip) { g.fill(0, 150); g.text(lab, px + ts * 0.03, py + ts * 0.03); }
    g.fill(red(c), green(c), blue(c), 195);
    g.text(lab, px, py);
  }
  g.textFont(fBold); g.textSize(ts);
  if (!w.chip) { g.fill(0, 165); g.text(val, px + ts * 0.035, py + labelH + ts * 0.035); }
  g.fill(c);
  g.text(val, px, py + labelH);
}

/* label left, signed value right — the DES LAT / ACT LAT / ACTUAL block */
void drawRow(PGraphics g, Widget w, int row, float ox, float oy, float ow, float oh, boolean decorate) {
  Sig s = sigByKey(w.key);
  if (s == null) return;
  float ts = w.size * oh;
  float px = ox + w.x * ow, py = oy + w.y * oh;
  float bw = max(ts * 6.0, colW(ow)), bh = ts * 1.45;
  bounds(w, decorate, px, py, bw, bh);
  int c = wcol(w, s, row);

  g.noStroke(); g.fill(8, 10, 14, 150);
  g.rect(px, py, bw, bh, ts * 0.22);

  g.textAlign(LEFT, CENTER);
  g.textFont(fReg); g.textSize(ts * 0.72);
  g.fill(INK2);
  g.text(s.label.toUpperCase(), px + ts * 0.45, py + bh / 2);

  String val = valueOf(s, row);
  if (s.kind == NUM) {
    float v = numAt(s.key, row);
    if (s.signed && v >= 0) val = "+" + val;
    if (w.showUnit && s.unit.length() > 0) val += " " + s.unit;
  }
  g.textAlign(RIGHT, CENTER);
  g.textFont(fMono); g.textSize(ts * 0.88);
  g.fill(c);
  g.text(val, px + bw - ts * 0.45, py + bh / 2);
  g.textAlign(LEFT, TOP);
}

/* horizontal gauge — throttle / brake */
void drawBar(PGraphics g, Widget w, int row, float ox, float oy, float ow, float oh, boolean decorate) {
  Sig s = sigByKey(w.key);
  if (s == null) return;
  float ts = w.size * oh;
  float px = ox + w.x * ow, py = oy + w.y * oh;
  float bw = max(ts * 6.0, colW(ow)), bh = ts * 2.0;
  bounds(w, decorate, px, py, bw, bh);
  int c = wcol(w, s, row);

  g.noStroke(); g.fill(8, 10, 14, 150);
  g.rect(px, py, bw, bh, ts * 0.22);

  float v = numAt(s.key, row);
  float frac = constrain((v - w.lo) / max(0.0001, (w.hi - w.lo)), 0, 1);

  g.textAlign(LEFT, TOP);
  g.textFont(fReg); g.textSize(ts * 0.62);
  g.fill(INK2);
  g.text(s.label.toUpperCase(), px + ts * 0.45, py + ts * 0.30);

  g.textAlign(RIGHT, TOP);
  g.textFont(fMono); g.textSize(ts * 0.72);
  g.fill(c);
  g.text(valueOf(s, row) + (s.unit.length() > 0 ? " " + s.unit : ""), px + bw - ts * 0.45, py + ts * 0.26);

  float tx = px + ts * 0.45, tyy = py + bh - ts * 0.72, tw = bw - ts * 0.9, th = ts * 0.34;
  g.noStroke();
  g.fill(255, 38);
  g.rect(tx, tyy, tw, th, th / 2);
  g.fill(c);
  g.rect(tx, tyy, max(th, tw * frac), th, th / 2);
  g.textAlign(LEFT, TOP);
}

/* compact stat tile — A EGO / CMD / OUT */
void drawTile(PGraphics g, Widget w, int row, float ox, float oy, float ow, float oh, boolean decorate) {
  Sig s = sigByKey(w.key);
  if (s == null) return;
  float ts = w.size * oh;
  float px = ox + w.x * ow, py = oy + w.y * oh;
  float bw = max(ts * 3.0, colW(ow) * 0.47), bh = ts * 2.1;
  bounds(w, decorate, px, py, bw, bh);
  int c = wcol(w, s, row);

  g.noStroke(); g.fill(8, 10, 14, 150);
  g.rect(px, py, bw, bh, ts * 0.2);

  g.textAlign(CENTER, TOP);
  g.textFont(fReg); g.textSize(ts * 0.45);
  g.fill(INK2);
  g.text(s.label.toUpperCase(), px + bw / 2, py + ts * 0.26);

  String val = valueOf(s, row);
  if (s.kind == NUM && s.signed && numAt(s.key, row) >= 0) val = "+" + val;
  g.textFont(fMono); g.textSize(ts * 0.92);
  g.fill(c);
  g.text(val, px + bw / 2, py + ts * 0.86);
  g.textAlign(LEFT, TOP);
}

/* state pill — HANDS ON WHEEL, ENGAGED, MADS */
void drawChip(PGraphics g, Widget w, int row, float ox, float oy, float ow, float oh, boolean decorate) {
  Sig s = sigByKey(w.key);
  if (s == null) return;
  float ts = w.size * oh;
  float px = ox + w.x * ow, py = oy + w.y * oh;
  int c = wcol(w, s, row);

  String val = valueOf(s, row);
  g.textFont(fBold); g.textSize(ts);
  float tw = g.textWidth(val);
  float bw = tw + ts * 1.1, bh = ts * 1.75;
  bounds(w, decorate, px, py, bw, bh);

  g.noStroke();
  g.fill(red(c), green(c), blue(c), 38);
  g.rect(px, py, bw, bh, bh / 2);
  g.stroke(red(c), green(c), blue(c), 170); g.strokeWeight(max(1, ts * 0.06)); g.noFill();
  g.rect(px, py, bw, bh, bh / 2);
  g.noStroke();

  g.textAlign(CENTER, CENTER);
  g.fill(c);
  g.text(val, px + bw / 2, py + bh / 2 - ts * 0.06);
  g.textAlign(LEFT, TOP);
}

/* steering wheel with three torque arcs around it */
void drawWheel(PGraphics g, Widget w, int row, float ox, float oy, float ow, float oh, boolean decorate) {
  float d = w.size * oh;                 // wheel diameter
  float R = d / 2;
  float outer = R * 1.42;                // outermost arc radius
  float px = ox + w.x * ow, py = oy + w.y * oh;
  float cx = px + outer, cy = py + outer;
  bounds(w, decorate, px, py, outer * 2, outer * 2.32);

  float angle = hasCol("steeringAngleDeg") ? numAt("steeringAngleDeg", row) : 0;
  boolean lat = boolAt("latActive", row) || boolAt("madsActive", row);
  boolean hands = boolAt("steeringPressed", row);
  int wheelCol = hands ? C_DRV : (lat ? C_MADS : C_IDLE);

  // ---- torque arcs: target, applied, driver ----
  float tgt = hasCol("cmdTorque") ? numAt("cmdTorque", row) : 0;          // -1..1
  float app = hasCol("outTorque") ? numAt("outTorque", row) : 0;          // -1..1
  // 412 was the largest driver torque in a full segment, so /400 means a full
  // arc is genuinely maximum effort. Hands off, this channel still reads ~50
  // units of road feedback, so fade it right down unless you're actually holding
  float drv = hasCol("steeringTorque") ? numAt("steeringTorque", row) / 400.0 : 0;

  drawArc(g, cx, cy, R * 2.84, tgt, C_MADS, R * 0.085, 235);
  drawArc(g, cx, cy, R * 2.56, app, C_OP,   R * 0.085, 235);
  drawArc(g, cx, cy, R * 2.28, drv, C_DRV,  R * 0.085, hands ? 235 : 70);

  // which way is which — positive is RIGHT on this car, and the arcs sweep that way
  g.textAlign(CENTER, CENTER);
  g.textFont(fReg); g.textSize(R * 0.26);
  g.fill(255, 90);
  g.text("L", cx - R * 1.62, cy - R * 1.16);
  g.text("R", cx + R * 1.62, cy - R * 1.16);

  // ---- the wheel itself ----
  g.pushMatrix();
  g.translate(cx, cy);
  g.rotate(radians(angle));
  g.noFill();
  g.stroke(red(wheelCol), green(wheelCol), blue(wheelCol), 240);
  g.strokeWeight(R * 0.155);
  g.ellipse(0, 0, R * 1.85, R * 1.85);
  g.strokeWeight(R * 0.145);
  g.line(-R * 0.80, -R * 0.06, R * 0.80, -R * 0.06);   // cross spoke
  g.line(0, -R * 0.06, 0, R * 0.80);                   // lower spoke
  g.noStroke();
  g.fill(red(wheelCol), green(wheelCol), blue(wheelCol), 240);
  g.ellipse(0, -R * 0.06, R * 0.42, R * 0.42);         // hub
  g.popMatrix();

  // ---- caption under the wheel ----
  g.textAlign(CENTER, TOP);
  g.textFont(fReg); g.textSize(R * 0.30);
  g.fill(INK2);
  g.text(hands ? "HANDS ON" : (lat ? "OPENPILOT" : "MANUAL"), cx, cy + outer + R * 0.06);
  g.textFont(fMono); g.textSize(R * 0.40);
  g.fill(wheelCol);
  g.text(nf(angle, 0, 1) + "°", cx, cy + outer + R * 0.44);
  g.textAlign(LEFT, TOP);
}

/* one torque arc: grows clockwise from 12 o'clock for positive, anticlockwise
   for negative, over a faint full-circle track */
void drawArc(PGraphics g, float cx, float cy, float d, float frac, int c, float weight, int alpha) {
  frac = constrain(frac, -1, 1);
  g.noFill();
  g.strokeWeight(weight);
  g.stroke(255, 26);
  g.ellipse(cx, cy, d, d);
  if (abs(frac) < 0.004) return;
  // 12 o'clock is zero; positive sweeps clockwise, which on this car is right
  float a0 = -HALF_PI;
  float a1 = a0 + frac * TWO_PI * 0.42;
  g.stroke(red(c), green(c), blue(c), alpha);
  if (a1 > a0) g.arc(cx, cy, d, d, a0, a1);
  else         g.arc(cx, cy, d, d, a1, a0);
  g.noStroke();
}

// ---------------------------------------------------------------- preview UI --
void drawWidgets() {
  if (telem == null) return;
  // the video inset is laid down first, so readouts sit on top of it rather
  // than disappearing under it
  for (int pass = 0; pass < 2; pass++)
  for (int i = 0; i < widgets.size(); i++) {
    Widget w = widgets.get(i);
    if (w.type.equals(T_VIDEO) != (pass == 0)) continue;
    drawWidget(g, w, idx, vx, vy, vw, vh, true);
    if (i == selected) {
      noFill(); stroke(ACCENT); strokeWeight(1.5);
      rect(w.bx - 5, w.by - 4, w.bw + 10, w.bh + 8, 5);
      noStroke(); fill(ACCENT);
      rect(w.bx + w.bw + 2, w.by + w.bh + 2, 11, 11, 3);
    }
  }
  noStroke();
}

int widgetAt(float mx, float my) {
  for (int i = widgets.size() - 1; i >= 0; i--) {
    Widget w = widgets.get(i);
    if (mx >= w.bx - 6 && mx <= w.bx + w.bw + 8 && my >= w.by - 6 && my <= w.by + w.bh + 8) return i;
  }
  return -1;
}

boolean overHandle(Widget w, float mx, float my) {
  return mx >= w.bx + w.bw && mx <= w.bx + w.bw + 15 &&
         my >= w.by + w.bh && my <= w.by + w.bh + 15;
}


/* The raw camera, floating over the 3D scene.

   Raw means raw: this is the footage as shot, with none of the Stats or
   Visualisation readouts on it — those belong to their own tabs and are not
   carried in here. Drag it, pull the corner handle to scale it, shift-wheel or
   the inspector to zoom into the picture, shift-drag to slide the crop around.

   In the preview it shows the live movie frame. In the export it cannot: the
   overlay PNGs are rendered from the telemetry alone, with no video decoded. So
   the inset punches a genuinely transparent hole in the PNG and ffmpeg lays the
   scaled, cropped footage into it underneath — frame-exact, and free.         */
void drawVideoInset(PGraphics g, Widget w, int row, float ox, float oy, float ow, float oh, boolean decorate) {
  float ih = w.size * oh;
  float iw = ih * videoAspect;
  float px = ox + w.x * ow, py = oy + w.y * oh;
  bounds(w, decorate, px, py, iw, ih);

  boolean live = videoReady && mv != null && mv.width > 1;
  if (decorate) {
    g.noStroke(); g.fill(6, 8, 12, 235);
    g.rect(px, py, iw, ih, ih * 0.02);
    if (live) {
      float zw = mv.width / w.zoom, zh = mv.height / w.zoom;
      float sx = constrain((mv.width - zw) * 0.5 + w.panX * mv.width, 0, mv.width - zw);
      float sy = constrain((mv.height - zh) * 0.5 + w.panY * mv.height, 0, mv.height - zh);
      g.image(mv, px, py, iw, ih,
              (int) sx, (int) sy, (int) (sx + zw), (int) (sy + zh));
    } else {
      g.fill(120, 132, 152);
      g.textFont(fReg); g.textSize(max(10, ih * 0.075)); g.textAlign(CENTER, CENTER);
      g.text(telem == null ? "video inset" : "Load video to fill this", px + iw / 2, py + ih / 2);
      g.textAlign(LEFT, TOP);
    }
  } else if (videoExport != null) {
    // export: leave a hole for ffmpeg rather than a black box
    g.blendMode(REPLACE);
    g.noStroke(); g.fill(0, 0, 0, 0);
    g.rect(px, py, iw, ih);
    g.blendMode(BLEND);
  }

  g.noFill();
  g.stroke(255, 58); g.strokeWeight(max(1, ih * 0.006));
  g.rect(px, py, iw, ih, ih * 0.02);
  g.noStroke();
}

/* the inset in the active tab, if there is one */
Widget videoWidget() {
  for (Widget w : widgets) if (w.type.equals(T_VIDEO)) return w;
  return null;
}
